/**
 * RspLayoutControllerTest3
 * Behavioural tests for RspLayoutController branches not exercised by
 * RspLayoutControllerTest / RspLayoutControllerTest2: the Resume_Data__c JSON
 * storage mode (merge, malformed JSON, photo attachments), the standard Contact
 * save path (truncation, dynamic field JSON), error handling for unknown records,
 * and the handling of external history / job applicant objects that are not
 * installed in the org.
 */
@isTest
private class RspLayoutControllerTest3 {

    @testSetup
    static void setup() {
        insert new Contact(FirstName = 'Ada', LastName = 'Lovelace', Email = 'ada@example.com',
                           Phone = '111-1111', Title = 'Analyst', Description = 'Original summary');
    }

    private static Contact getContact() {
        return [SELECT Id, FirstName, LastName, Email, Phone, Title, Description FROM Contact WITH USER_MODE LIMIT 1];
    }

    /** Calls updateCandidateData with only the commonly edited arguments populated. */
    private static void save(Id contactId, String firstName, String lastName, String email, String phone,
                             String summary, String title, String aiSummary, String dynamicJson) {
        RspLayoutController.updateCandidateData(
            contactId, firstName, lastName, email, phone, null, summary, null, null, null,
            null, null, null, null, null, null, null, null, null, null,
            null, title, null, aiSummary, dynamicJson
        );
    }

    private static Id deletedContactId() {
        Contact gone = new Contact(LastName = 'Deleted');
        insert gone;
        Id goneId = gone.Id;
        delete gone;
        return goneId;
    }

    private static Map<String, Object> contactJsonOf(Id contactId) {
        Resume_Data__c rd = [SELECT Contact_JSON__c FROM Resume_Data__c WHERE Contact__c = :contactId WITH USER_MODE];
        return (Map<String, Object>) JSON.deserializeUntyped(rd.Contact_JSON__c);
    }

    // ---------------------------------------------------------------------
    // updateCandidateData - standard Contact path
    // ---------------------------------------------------------------------

    @isTest
    static void updateCandidateData_writesContactAndTruncatesOverlongValues() {
        Contact c = getContact();
        RspLayoutController.forceStoreParsedJson = false;
        String longFirst = 'B'.repeat(55);

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            save(c.Id, longFirst, 'Byron', '', '222-2222', 'New summary', 'Engineer', null, null);
            Test.stopTest();

            Contact after = getContact();
            Integer maxLen = Contact.FirstName.getDescribe().getLength();
            Assert.areEqual('B'.repeat(maxLen), after.FirstName, 'First name longer than the field must be truncated to its length');
            Assert.areEqual('Byron', after.LastName);
            Assert.isNull(after.Email, 'An empty string from the UI clears the email');
            Assert.areEqual('222-2222', after.Phone);
            Assert.areEqual('Engineer', after.Title);
            Assert.areEqual('New summary', after.Description);
            Assert.areEqual(0, [SELECT COUNT() FROM Resume_Data__c WITH USER_MODE], 'Standard mode must not create Resume_Data__c');
        }
    }

    @isTest
    static void updateCandidateData_blankNamesAndNullFieldsAreNotOverwritten() {
        Contact c = getContact();
        RspLayoutController.forceStoreParsedJson = false;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            save(c.Id, '', '  ', null, null, null, null, null, '{"unmappedUiKey":"ignored"}');
            Test.stopTest();

            Contact after = getContact();
            Assert.areEqual('Ada', after.FirstName, 'Blank first name must not overwrite');
            Assert.areEqual('Lovelace', after.LastName, 'Blank last name must not overwrite');
            Assert.areEqual('ada@example.com', after.Email, 'Null email means the field was not on the UI');
            Assert.areEqual('Analyst', after.Title);
            Assert.areEqual('Original summary', after.Description);
        }
    }

    @isTest
    static void updateCandidateData_malformedDynamicJsonStillSavesContact() {
        Contact c = getContact();
        RspLayoutController.forceStoreParsedJson = false;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            save(c.Id, 'Grace', 'Hopper', null, null, null, 'Admiral', null, '{not valid json');
            Test.stopTest();

            Contact after = getContact();
            Assert.areEqual('Grace', after.FirstName);
            Assert.areEqual('Hopper', after.LastName);
            Assert.areEqual('Admiral', after.Title);
        }
    }

    @isTest
    static void updateCandidateData_unknownContactThrowsAuraHandledException() {
        Id goneId = deletedContactId();
        RspLayoutController.forceStoreParsedJson = false;
        Boolean threw = false;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                save(goneId, 'X', 'Y', null, null, null, null, null, null);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            Assert.isTrue(threw, 'Updating a deleted contact must surface an AuraHandledException');
        }
    }

    // ---------------------------------------------------------------------
    // updateCandidateData - Resume_Data__c JSON storage mode
    // ---------------------------------------------------------------------

    @isTest
    static void updateCandidateData_jsonModeMergesIntoExistingResumeData() {
        Contact c = getContact();
        insert new Resume_Data__c(Contact__c = c.Id,
            Contact_JSON__c = JSON.serialize(new Map<String, Object>{ 'firstName' => 'Old', 'keepMe' => 'yes' }));
        RspLayoutController.forceStoreParsedJson = true;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            save(c.Id, 'New', 'Name', 'new@example.com', null, 'JSON summary', 'Lead', 'AI text', '{"customKey":"customVal"}');
            Test.stopTest();

            List<Resume_Data__c> rows = [SELECT Contact_JSON__c, Candidate_AI_Summary__c FROM Resume_Data__c WHERE Contact__c = :c.Id WITH USER_MODE];
            Assert.areEqual(1, rows.size(), 'Existing Resume_Data__c must be updated, not duplicated');
            Assert.areEqual('AI text', rows[0].Candidate_AI_Summary__c, 'AI summary is also written to its dedicated field');
            Map<String, Object> stored = (Map<String, Object>) JSON.deserializeUntyped(rows[0].Contact_JSON__c);
            Assert.areEqual('New', stored.get('firstName'));
            Assert.areEqual('Name', stored.get('lastName'));
            Assert.areEqual('new@example.com', stored.get('email'));
            Assert.areEqual('JSON summary', stored.get('summary'));
            Assert.areEqual('Lead', stored.get('title'));
            Assert.areEqual('yes', stored.get('keepMe'), 'Keys not sent by the UI are preserved');
            Assert.areEqual('customVal', stored.get('customKey'), 'Dynamic field JSON is merged in');
            Assert.isFalse(stored.containsKey('phone'), 'Null arguments are not written');

            Assert.areEqual('Ada', getContact().FirstName, 'JSON mode must not touch the Contact record');
        }
    }

    @isTest
    static void updateCandidateData_jsonModeRecoversFromMalformedStoredAndDynamicJson() {
        Contact c = getContact();
        insert new Resume_Data__c(Contact__c = c.Id, Contact_JSON__c = 'this is not json');
        RspLayoutController.forceStoreParsedJson = true;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            save(c.Id, 'Fresh', null, null, null, null, null, null, '{broken');
            Test.stopTest();

            Map<String, Object> stored = contactJsonOf(c.Id);
            Assert.areEqual(1, stored.size(), 'Corrupt stored JSON is replaced and bad dynamic JSON ignored');
            Assert.areEqual('Fresh', stored.get('firstName'));
        }
    }

    // ---------------------------------------------------------------------
    // getCandidateData
    // ---------------------------------------------------------------------

    @isTest
    static void getCandidateData_jsonModeOverlaysStoredValuesAndAiSummary() {
        Contact c = getContact();
        insert new Resume_Data__c(Contact__c = c.Id, Candidate_AI_Summary__c = 'Dedicated AI summary',
            Contact_JSON__c = JSON.serialize(new Map<String, Object>{
                'firstName' => 'Stored', 'skills' => 'Apex; LWC', 'candidateAiSummary' => 'From blob' }));
        RspLayoutController.forceStoreParsedJson = true;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, Object> data = RspLayoutController.getCandidateData(c.Id);
            Test.stopTest();

            Assert.areEqual(c.Id, data.get('Id'));
            Assert.areEqual('Stored', data.get('firstName'), 'Stored JSON overrides the Contact field');
            Assert.areEqual('Lovelace', data.get('lastName'), 'Contact value is kept when not in JSON');
            Assert.areEqual('Apex; LWC', data.get('skills'));
            Assert.areEqual('Dedicated AI summary', data.get('candidateAiSummary'), 'Dedicated field wins over the JSON blob');
        }
    }

    @isTest
    static void getCandidateData_jsonModeIgnoresNonObjectJson() {
        Contact c = getContact();
        insert new Resume_Data__c(Contact__c = c.Id, Contact_JSON__c = '[1, 2, 3]');
        RspLayoutController.forceStoreParsedJson = true;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, Object> data = RspLayoutController.getCandidateData(c.Id);
            Test.stopTest();

            Assert.areEqual('Ada', data.get('firstName'), 'Falls back to Contact fields when the JSON is not an object');
            Assert.areEqual('ada@example.com', data.get('email'));
            Assert.areEqual('Original summary', data.get('summary'));
            Assert.areEqual('', data.get('skills'), 'Unmapped fields default to empty string');
            Assert.isNull(data.get('desiredPay'), 'Unmapped numeric fields default to null');
        }
    }

    @isTest
    static void getCandidateData_unknownContactThrowsAuraHandledException() {
        Id goneId = deletedContactId();
        RspLayoutController.forceStoreParsedJson = false;
        Boolean threw = false;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                RspLayoutController.getCandidateData(goneId);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            Assert.isTrue(threw, 'Loading a deleted contact must surface an AuraHandledException');
        }
    }

    @isTest
    static void getCandidateData_returnsLastResumeTemplateWhenReadable() {
        String fieldName = Schema.SObjectType.Contact.fields.Last_Resume_Template__c.getName();
        Contact c = getContact();
        c.put(fieldName, 'tmpl7');
        update c;
        User u = userWithLastTemplateAccess(fieldName);
        RspLayoutController.forceStoreParsedJson = false;

        Map<String, Object> data;
        System.runAs(u) {
            Test.startTest();
            data = RspLayoutController.getCandidateData(c.Id);
            Test.stopTest();
        }

        Assert.areEqual('tmpl7', data.get('lastResumeTemplateId'));
        Assert.areEqual('Ada', data.get('firstName'));
    }

    private static User userWithLastTemplateAccess(String fieldName) {
        User u = new User(
            Alias = 'rsplt3', Email = 'rsp.lt3@example.com', EmailEncodingKey = 'UTF-8',
            LastName = 'RspLayoutT3', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            ProfileId = UserInfo.getProfileId(), TimeZoneSidKey = 'America/Los_Angeles',
            Username = 'rsp.lt3.' + Datetime.now().getTime() + '@example.com'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            PermissionSet ps = new PermissionSet(Name = 'RspLayoutT3_LastTemplate', Label = 'RspLayoutT3 LastTemplate');
            insert ps;
            insert new FieldPermissions(ParentId = ps.Id, SobjectType = 'Contact',
                Field = 'Contact.' + fieldName, PermissionsRead = true, PermissionsEdit = true);
            insert new List<PermissionSetAssignment>{
                new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id),
                new PermissionSetAssignment(AssigneeId = u.Id,
                    PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'RSP_User' WITH USER_MODE LIMIT 1].Id)
            };
        }
        return u;
    }

    // ---------------------------------------------------------------------
    // getRelatedHistories
    // ---------------------------------------------------------------------

    @isTest
    static void getRelatedHistories_jsonModeConvertsValuesToStrings() {
        Contact c = getContact();
        insert new Resume_Data__c(Contact__c = c.Id,
            Employment_JSON__c = '[{"positionTitle":"Dev","organizationName":"Acme","years":3,"city":null}]',
            Education_JSON__c  = '[{"school":"MIT","gpa":3.9}]');
        RspLayoutController.forceStoreParsedJson = true;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, Object> res = RspLayoutController.getRelatedHistories(c.Id);
            Test.stopTest();

            List<Map<String, String>> emp = (List<Map<String, String>>) res.get('employmentEntries');
            List<Map<String, String>> edu = (List<Map<String, String>>) res.get('educationEntries');
            Assert.areEqual(1, emp.size());
            Assert.areEqual('Dev', emp[0].get('positionTitle'));
            Assert.areEqual('3', emp[0].get('years'), 'Numbers are converted to strings');
            Assert.isTrue(emp[0].containsKey('city'));
            Assert.isNull(emp[0].get('city'), 'JSON nulls stay null');
            Assert.areEqual(1, edu.size());
            Assert.areEqual('3.9', edu[0].get('gpa'));
            Assert.areEqual('', res.get('photoUrl'), 'No rsp attachment means no photo');
        }
    }

    @isTest
    static void getRelatedHistories_jsonModeMalformedJsonYieldsEmptyListsAndPhoto() {
        Contact c = getContact();
        insert new Resume_Data__c(Contact__c = c.Id, Employment_JSON__c = '{not a list', Education_JSON__c = 'garbage');
        Blob img = Blob.valueOf('fake-png-bytes');
        insert new Attachment(ParentId = c.Id, Name = 'rspPhoto.png', ContentType = 'image/png', Body = img);
        RspLayoutController.forceStoreParsedJson = true;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, Object> res = RspLayoutController.getRelatedHistories(c.Id);
            Test.stopTest();

            Assert.isTrue(((List<Map<String, String>>) res.get('employmentEntries')).isEmpty());
            Assert.isTrue(((List<Map<String, String>>) res.get('educationEntries')).isEmpty());
            Assert.areEqual('data:image/png;base64,' + EncodingUtil.base64Encode(img), res.get('photoUrl'));
        }
    }

    @isTest
    static void getRelatedHistories_standardModeUsesRspAttachmentWithDefaultContentType() {
        Contact c = getContact();
        Blob img = Blob.valueOf('jpeg-bytes');
        insert new List<Attachment>{
            new Attachment(ParentId = c.Id, Name = 'rsp_profile', Body = img),
            new Attachment(ParentId = c.Id, Name = 'resume.pdf', ContentType = 'application/pdf', Body = Blob.valueOf('pdf'))
        };
        RspLayoutController.forceStoreParsedJson = false;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, Object> res = RspLayoutController.getRelatedHistories(c.Id);
            Test.stopTest();

            String photo = (String) res.get('photoUrl');
            Assert.isTrue(photo.startsWith('data:'), 'Photo is returned as a data URL: ' + photo.left(40));
            Assert.isTrue(photo.endsWith(';base64,' + EncodingUtil.base64Encode(img)), 'Only the rsp-prefixed attachment is used');
            Attachment stored = [SELECT ContentType FROM Attachment WHERE Name = 'rsp_profile' WITH USER_MODE];
            String expectedType = String.isBlank(stored.ContentType) ? 'image/jpeg' : stored.ContentType;
            Assert.areEqual('data:' + expectedType + ';base64,' + EncodingUtil.base64Encode(img), photo);
            // Employment / education objects are not installed in this org, so the lists are empty.
            Assert.isTrue(((List<Map<String, String>>) res.get('employmentEntries')).isEmpty());
            Assert.isTrue(((List<Map<String, String>>) res.get('educationEntries')).isEmpty());
        }
    }

    // ---------------------------------------------------------------------
    // upsertRelatedHistories
    // ---------------------------------------------------------------------

    @isTest
    static void upsertRelatedHistories_jsonModeUpdatesExistingRowAndStoresEmptyArraysForNull() {
        Contact c = getContact();
        insert new Resume_Data__c(Contact__c = c.Id, Employment_JSON__c = '[{"positionTitle":"Old"}]');
        RspLayoutController.forceStoreParsedJson = true;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            RspLayoutController.upsertRelatedHistories(c.Id, null, null);
            Test.stopTest();

            List<Resume_Data__c> rows = [SELECT Employment_JSON__c, Education_JSON__c FROM Resume_Data__c WHERE Contact__c = :c.Id WITH USER_MODE];
            Assert.areEqual(1, rows.size(), 'The existing row is reused');
            Assert.areEqual('[]', rows[0].Employment_JSON__c);
            Assert.areEqual('[]', rows[0].Education_JSON__c);
        }
    }

    @isTest
    static void upsertRelatedHistories_jsonModeRoundTripsThroughGetRelatedHistories() {
        Contact c = getContact();
        RspLayoutController.forceStoreParsedJson = true;
        List<Map<String, String>> emp = new List<Map<String, String>>{
            new Map<String, String>{ 'positionTitle' => 'Architect', 'organizationName' => 'Globex', 'startDate' => '2020-01-01' }
        };
        List<Map<String, String>> edu = new List<Map<String, String>>{
            new Map<String, String>{ 'school' => 'Caltech', 'degree' => 'PhD' },
            new Map<String, String>{ 'school' => 'UCLA', 'degree' => 'BSc' }
        };

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            RspLayoutController.upsertRelatedHistories(c.Id, emp, edu);
            Map<String, Object> res = RspLayoutController.getRelatedHistories(c.Id);
            Test.stopTest();

            List<Map<String, String>> empOut = (List<Map<String, String>>) res.get('employmentEntries');
            List<Map<String, String>> eduOut = (List<Map<String, String>>) res.get('educationEntries');
            Assert.areEqual(1, empOut.size());
            Assert.areEqual('Globex', empOut[0].get('organizationName'));
            Assert.areEqual(2, eduOut.size());
            Assert.areEqual('Caltech', eduOut[0].get('school'), 'Order is preserved');
            Assert.areEqual('UCLA', eduOut[1].get('school'));
        }
    }

    @isTest
    static void upsertRelatedHistories_jsonModeInvalidParentThrowsAuraHandledException() {
        Account notAContact = new Account(Name = 'Not a contact');
        insert notAContact;
        RspLayoutController.forceStoreParsedJson = true;
        Boolean threw = false;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                RspLayoutController.upsertRelatedHistories(notAContact.Id, new List<Map<String, String>>(), null);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            Assert.isTrue(threw, 'Saving histories against a non-Contact id must fail with AuraHandledException');
            Assert.areEqual(0, [SELECT COUNT() FROM Resume_Data__c WITH USER_MODE]);
        }
    }

    @isTest
    static void upsertRelatedHistories_standardModeIsNoOpWhenHistoryObjectsAreAbsent() {
        Id goneId = deletedContactId();
        RspLayoutController.forceStoreParsedJson = false;
        List<Map<String, String>> emp = new List<Map<String, String>>{
            new Map<String, String>{ 'positionTitle' => 'Dev' }
        };

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            RspLayoutController.upsertRelatedHistories(goneId, emp, null);
            Test.stopTest();

            // No employment/education objects are configured in the packaging org, so nothing is written
            // anywhere (and the missing candidate name lookup is tolerated).
            Assert.areEqual(0, [SELECT COUNT() FROM Resume_Data__c WITH USER_MODE]);
        }
    }

    // ---------------------------------------------------------------------
    // Configuration helpers
    // ---------------------------------------------------------------------

    @isTest
    static void getMapping_fallsBackToStandardContactFields() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            RSP_Field_Mapping__mdt m = RspLayoutController.getMapping();
            Test.stopTest();

            Assert.isNotNull(m);
            Assert.isNotNull(m.Candidate_Object__c, 'A candidate object is always resolved');
            if ([SELECT COUNT() FROM RSP_Field_Mapping__mdt WHERE DeveloperName = 'Default' WITH USER_MODE] == 0) {
                Assert.areEqual('Contact', m.Candidate_Object__c);
                Assert.areEqual('FirstName', m.FirstName_Field__c);
                Assert.areEqual('Description', m.Summary_Field__c);
                Assert.isNull(m.Employment_Object__c, 'Fallback mapping never references external objects');
                Assert.isNull(m.Education_Object__c);
            }
        }
    }

    @isTest
    static void getStudioFieldDefinitions_returnsUsableDefinitions() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            List<Map<String, Object>> defs = RspLayoutController.getStudioFieldDefinitions();
            Test.stopTest();

            Assert.isFalse(defs.isEmpty(), 'There is always at least the default field set');
            Set<String> keys = new Set<String>();
            for (Map<String, Object> d : defs) {
                Assert.isNotNull(d.get('key'));
                Assert.isNotNull(d.get('type'));
                Assert.isNotNull(d.get('section'));
                keys.add((String) d.get('key'));
            }
            if ([SELECT COUNT() FROM RSP_Resume_Field__mdt WITH USER_MODE] == 0) {
                Assert.areEqual(20, defs.size());
                Assert.isTrue(keys.containsAll(new Set<String>{ 'firstName', 'lastName', 'email', 'summary', 'skills' }));
            }
        }
    }

    @isTest
    static void getContactIdFromJobApplicant_missingObjectThrowsAuraHandledException() {
        Contact c = getContact();
        Boolean threw = false;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                // Job_Applicant__c is not part of the package; the dynamic query must fail gracefully.
                RspLayoutController.getContactIdFromJobApplicant(c.Id);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            Assert.isTrue(threw, 'An unresolvable job applicant must surface an AuraHandledException');
        }
    }
}
