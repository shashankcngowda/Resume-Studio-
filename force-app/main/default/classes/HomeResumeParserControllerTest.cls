@isTest
private class HomeResumeParserControllerTest {

    // Mapping / Job form-field metadata is configured per org (not packaged), so every test runs against
    // a fixed in-memory set. History uses the standard Task object (WhoId -> Contact) so the tests work in
    // any org, including the packaging org where Employment__c / Education__c do not exist.
    static {
        HomeResumeParserController.testMappings = buildTestMappings();
    }

    private static final String HISTORY_JSON = JSON.serialize(new Map<String, Object>{
        'FirstName' => 'Jane',
        'LastName'  => 'Doe',
        'workExperience' => new List<Object>{
            new Map<String, Object>{ 'title' => 'Developer', 'company' => 'Acme', 'startDate' => '01/01/2020' },
            new Map<String, Object>{ 'title' => 'Senior Developer', 'company' => 'Globex', 'startDate' => '01/01/2022',
                                     'responsibilities' => new List<Object>{ 'Led team', '- Built APIs' } },
            new Map<String, Object>{ 'title' => 'Intern', 'company' => 'Initech', 'startDate' => '06/01/2019',
                                     'responsibilities' => 'Line one\nLine two' }
        }
    });

    // ─── Test helpers ───────────────────────────────────────────────────────

    private static Resume_Parser_Mapping__mdt mapping(String label, String obj, String field, String node,
                                                      Boolean always, Boolean ifEmpty, String arrayKey, String lookup) {
        Resume_Parser_Mapping__mdt m = new Resume_Parser_Mapping__mdt(
            Target_Object__c = obj, Field_API_Name__c = field, JSON_Node_Path__c = node,
            Always_Update__c = always, Update_if_Empty__c = ifEmpty,
            JSON_Array_Key__c = arrayKey, Parent_Lookup_Field__c = lookup
        );
        // Label is read-only on custom metadata, so set it through JSON
        Map<String, Object> raw = (Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(m));
        raw.put('Label', label);
        raw.put('MasterLabel', label);
        return (Resume_Parser_Mapping__mdt) JSON.deserialize(JSON.serialize(raw), Resume_Parser_Mapping__mdt.class);
    }

    private static List<Resume_Parser_Mapping__mdt> buildTestMappings() {
        return new List<Resume_Parser_Mapping__mdt>{
            mapping('Contact - First Name',  'Contact', 'FirstName',     'FirstName',          true,  false, null, null),
            mapping('Contact - Last Name',   'Contact', 'LastName',      'LastName',           true,  false, null, null),
            mapping('Contact - Email',       'Contact', 'Email',         'Email',              true,  false, null, null),
            mapping('Contact - Phone',       'Contact', 'Phone',         'Phone',              false, true,  null, null),
            mapping('Contact - Title',       'Contact', 'Title',         'Title',              false, true,  null, null),
            mapping('Contact - Lead Source', 'Contact', 'LeadSource',    'LeadSource',         true,  false, null, null),
            mapping('Contact - Reports To',  'Contact', 'ReportsToId',   'ReportsTo',          true,  false, null, null),
            mapping('Contact - Skills',      'Contact', 'Description',   'Skills',             true,  false, null, null),
            mapping('Contact - Address',     'Contact', 'Department',    'Address',            false, false, null, null),
            mapping('Contact - Assistant',   'Contact', 'AssistantName', 'personal.assistant', true,  false, null, null),
            mapping('Contact - Latitude',    'Contact', 'MailingLatitude', 'Latitude',         true,  false, null, null),
            mapping('Employment - Job Title',        'Task', 'Subject',         'title',            true, false, 'workExperience', 'WhoId'),
            mapping('Employment - Employer',         'Task', 'CallDisposition', 'company',          true, false, 'workExperience', 'WhoId'),
            mapping('Employment - Start Date',       'Task', 'CallObject',      'startDate',        true, false, 'workExperience', 'WhoId'),
            mapping('Employment - Responsibilities', 'Task', 'Description',     'responsibilities', true, false, 'workExperience', 'WhoId')
        };
    }

    // Job Applicant config: Case.ParentId acts as the "Job" lookup, Case.ContactId / AccountId are found dynamically
    private static void useCaseAsJobApplicant() {
        HomeResumeParserController.testJobFormFields = new List<Resume_Parser_Form_Field__mdt>{
            new Resume_Parser_Form_Field__mdt(Target_Object__c = 'Case', Target_Field__c = 'ParentId')
        };
    }

    /** A plain-text resume the standard parser reads into personalInfo + 2 workExperience entries. */
    private static String resumeText(String first, String last, String email) {
        return String.join(new List<String>{
            first.toUpperCase() + ' ' + last.toUpperCase() + ', RN',
            'Dallas, TX 75201 | (214) 555-0147 | ' + email,
            '',
            'EXPERIENCE',
            'Registered Nurse - ICU          Jan 2020 - Present',
            'Baylor University Medical Center, Dallas, TX',
            '- Managed care for critically ill patients',
            'Charge Nurse   06/2016 - 12/2019',
            'Parkland Hospital   Dallas, TX',
            '- Supervised 10 staff nurses',
            '',
            'SKILLS',
            'Epic, Cerner, IV Therapy'
        }, '\n');
    }

    /** Mappings that match the standard parser's JSON structure. */
    private static void useParserMappings() {
        HomeResumeParserController.testMappings = new List<Resume_Parser_Mapping__mdt>{
            mapping('Contact - First Name', 'Contact', 'FirstName', 'personalInfo.firstName', true,  false, null, null),
            mapping('Contact - Last Name',  'Contact', 'LastName',  'personalInfo.lastName',  true,  false, null, null),
            mapping('Contact - Email',      'Contact', 'Email',     'personalInfo.email',     true,  false, null, null),
            mapping('Contact - Phone',      'Contact', 'Phone',     'personalInfo.phone',     false, true,  null, null),
            mapping('Contact - Title',      'Contact', 'Title',     'currentJobTitle',        false, true,  null, null),
            mapping('Employment - Job Title', 'Task', 'Subject',         'title',     true, false, 'workExperience', 'WhoId'),
            mapping('Employment - Employer',  'Task', 'CallDisposition', 'company',   true, false, 'workExperience', 'WhoId'),
            mapping('Employment - Start',     'Task', 'CallObject',      'startDate', true, false, 'workExperience', 'WhoId')
        };
    }

    private static List<Task> insertExistingHistory(Id contactId) {
        List<Task> tasks = new List<Task>{
            new Task(WhoId = contactId, Subject = 'Developer', CallDisposition = 'Acme',    CallObject = '01/01/2020'),
            new Task(WhoId = contactId, Subject = 'Intern',    CallDisposition = 'Initech', CallObject = '06/01/2019'),
            new Task(WhoId = contactId, Subject = 'Analyst',   CallDisposition = 'Hooli',   CallObject = '01/01/2018')
        };
        insert tasks;
        return tasks;
    }

    private static Map<String, Integer> taskCountByCompany(Id contactId) {
        Map<String, Integer> counts = new Map<String, Integer>();
        for (Task t : [SELECT CallDisposition FROM Task WHERE WhoId = :contactId WITH USER_MODE]) {
            Integer c = counts.containsKey(t.CallDisposition) ? counts.get(t.CallDisposition) : 0;
            counts.put(t.CallDisposition, c + 1);
        }
        return counts;
    }

    private static Map<String, Object> findHistory(Map<String, Object> preview, String objectName) {
        for (Object o : (List<Object>) preview.get('history')) {
            Map<String, Object> h = (Map<String, Object>) o;
            if (h.get('objectName') == objectName) return h;
        }
        return null;
    }

    @testSetup
    static void setupTestData() {
        insert new Resume_Parser_Settings__c(
            Enable_Deduplication__c = true,
            Duplicate_Match_Fields__c = 'Email OR Phone',
            Duplicate_Table_Columns__c = 'Email,Phone',
            Default_Batch_Action__c = 'Update'
        );
        insert new Resume_parse_edu_emp_settings__c(
            Disable_Employment_Records__c = false,
            Disable_Education_Records__c = false
        );
    }

    // ─── parseAndCreateContact ──────────────────────────────────────────────

    @isTest
    static void testParseAndCreateContact_Success() {
        System.runAs(RspTestUsers.rspUser()) {
            useParserMappings();
            useCaseAsJobApplicant();
            Account acc = new Account(Name = 'Test Account');
            insert acc;
            Case jobCase = new Case(Subject = 'Job');
            insert jobCase;
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(Status__c = 'Queued');
            insert log;

            Test.startTest();
            Map<String, Object> result = HomeResumeParserController.parseAndCreateContact(
                EncodingUtil.base64Encode(Blob.valueOf('resume file')), 'text/plain', 'resume.txt',
                resumeText('John', 'Parsed', 'john.parsed.unique@example.com'),
                log.Id, acc.Id, '{"Title":"Default Title"}', jobCase.Id
            );
            Test.stopTest();

            Id contactId = (Id) result.get('contactId');
            System.assertNotEquals(null, contactId, 'Contact should be created');
            System.assertEquals(HomeResumeParserController.PARSER_LABEL, result.get('keyUsed'));
            Contact c = [SELECT FirstName, LastName, Email, Title, AccountId FROM Contact WHERE Id = :contactId WITH USER_MODE];
            System.assertEquals('John', c.FirstName);
            System.assertEquals('Parsed', c.LastName);
            System.assertEquals('john.parsed.unique@example.com', c.Email);
            System.assertEquals('Default Title', c.Title, 'Default field values should be applied');
            System.assertEquals(acc.Id, c.AccountId);
            System.assertEquals(2, [SELECT COUNT() FROM Task WHERE WhoId = :contactId WITH USER_MODE], 'History records should be created');
            System.assertEquals(1, [SELECT COUNT() FROM Case WHERE ContactId = :contactId AND ParentId = :jobCase.Id WITH USER_MODE], 'Job applicant should be created');
        }
    }

    @isTest
    static void testParseAndCreateContact_NoTextFails() {
        System.runAs(RspTestUsers.rspUser()) {
            useParserMappings();
            Test.startTest();
            try {
                HomeResumeParserController.parseAndCreateContact(
                    EncodingUtil.base64Encode(Blob.valueOf('%PDF-1.4 binary')), 'application/pdf', 'scan.pdf', '', null, null, null);
                System.assert(false, 'Expected AuraHandledException');
            } catch (AuraHandledException e) {
                System.assertEquals(RuleBasedResumeParser.NO_TEXT_MESSAGE, e.getMessage());
            }
            Test.stopTest();
        }
    }

    @isTest
    static void testParseAndCreateContact_Duplicate() {
        System.runAs(RspTestUsers.rspUser()) {
            useParserMappings();
            insert new Contact(FirstName = 'John', LastName = 'Doe', Email = 'john.dup.unique@example.com');

            Test.startTest();
            Map<String, Object> result = HomeResumeParserController.parseAndCreateContact(
                EncodingUtil.base64Encode(Blob.valueOf('resume file')), 'text/plain', 'resume.txt',
                resumeText('John', 'Doe', 'john.dup.unique@example.com'), null, null, null
            );
            Test.stopTest();

            System.assertEquals('DUPLICATE_FOUND', result.get('status'));
            System.assertNotEquals(null, result.get('logId'), 'logId should be present for duplicate scenario');
        }
    }

    @isTest
    static void testParseAndCreateContact_DuplicateExistingLog() {
        System.runAs(RspTestUsers.rspUser()) {
            useParserMappings();
            insert new Contact(FirstName = 'John', LastName = 'Doe', Email = 'john.dup2.unique@example.com');
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(Status__c = 'Queued');
            insert log;

            Test.startTest();
            Map<String, Object> result = HomeResumeParserController.parseAndCreateContact(
                null, 'text/plain', 'resume.txt', resumeText('John', 'Doe', 'john.dup2.unique@example.com'), log.Id, null, null
            );
            Test.stopTest();

            System.assertEquals(log.Id, result.get('logId'));
            System.assertEquals('Processing', [SELECT Status__c FROM Resume_Parser_Log__c WHERE Id = :log.Id WITH USER_MODE].Status__c);
        }
    }

    // ─── Parse history: recent logs + instant retry ─────────────────────────

    @isTest
    static void testRecentLogsAndRetry() {
        System.runAs(RspTestUsers.rspUser()) {
            useParserMappings();
            Resume_Parser_Log__c failed = new Resume_Parser_Log__c(
                Status__c = 'Failed', File_Name__c = 'resume.txt', Mime_Type__c = 'text/plain',
                Extracted_Text__c = resumeText('Retry', 'Person', 'retry.person@example.com'));
            Resume_Parser_Log__c broken = new Resume_Parser_Log__c(
                Status__c = 'Failed', File_Name__c = 'scan.pdf', Mime_Type__c = 'application/pdf');
            insert new List<Resume_Parser_Log__c>{ failed, broken };

            Test.startTest();
            System.assertEquals(2, HomeResumeParserController.getRecentLogs().size());
            Map<String, Object> res = HomeResumeParserController.retrySingleInstantParse(failed.Id);
            Boolean threw = false;
            try {
                HomeResumeParserController.retrySingleInstantParse(broken.Id);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            System.assertNotEquals(null, res.get('contactId'));
            System.assertEquals('Completed', [SELECT Status__c FROM Resume_Parser_Log__c WHERE Id = :failed.Id WITH USER_MODE].Status__c);
            System.assert(threw, 'A log without readable text should fail');
            System.assertEquals('Failed', [SELECT Status__c FROM Resume_Parser_Log__c WHERE Id = :broken.Id WITH USER_MODE].Status__c);
        }
    }

    // ─── Duplicate resolution + Review Changes (old vs new) ─────────────────

    @isTest
    static void testResolveDuplicate_Update() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact existingContact = new Contact(FirstName = 'Jane', LastName = 'Doe', Email = 'jane.doe@example.com');
            insert existingContact;
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(Status__c = 'Processing');
            insert log;

            Test.startTest();
            Map<String, Object> result = HomeResumeParserController.resolveDuplicate(
                'Update', '{"attributes":{"type":"Contact"},"FirstName":"Janet","LastName":"Doe","Title":"Engineer"}',
                existingContact.Id, HISTORY_JSON, 'resume.pdf', 'application/pdf', null, log.Id, 'YQ==', null
            );
            Test.stopTest();

            System.assertEquals('SUCCESS', result.get('status'));
            Contact c = [SELECT FirstName, Title FROM Contact WHERE Id = :existingContact.Id WITH USER_MODE];
            System.assertEquals('Janet', c.FirstName, 'Always Update field should change');
            System.assertEquals('Engineer', c.Title, 'Update if Empty field should be filled');
        }
    }

    @isTest
    static void testResolveDuplicate_Skip() {
        System.runAs(RspTestUsers.rspUser()) {
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(Status__c = 'Processing');
            insert log;

            Test.startTest();
            Map<String, Object> result = HomeResumeParserController.resolveDuplicate('Skip', null, null, null, null, null, null, log.Id, null, null);
            Test.stopTest();

            System.assertEquals('SKIPPED', result.get('status'));
        }
    }

    @isTest
    static void testResolveDuplicate_AllowWithJobAndLogFile() {
        System.runAs(RspTestUsers.rspUser()) {
            useCaseAsJobApplicant();
            Case jobCase = new Case(Subject = 'Job');
            insert jobCase;
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(Status__c = 'Processing');
            insert log;
            ContentVersion cv = new ContentVersion(Title = 'resume', PathOnClient = 'resume.pdf', VersionData = Blob.valueOf('pdf'), FirstPublishLocationId = log.Id);
            insert cv;

            Test.startTest();
            Map<String, Object> result = HomeResumeParserController.resolveDuplicate(
                'Allow', '{"FirstName":"New","LastName":"Person","Email":"new.person@example.com"}', null,
                '{"FirstName":"New"}', 'resume.pdf', 'application/pdf', null, log.Id, null, jobCase.Id
            );
            Test.stopTest();

            Id contactId = (Id) result.get('contactId');
            System.assertNotEquals(null, contactId);
            System.assertEquals(1, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :contactId WITH USER_MODE], 'Log file should be linked to the new contact');
            System.assertEquals(1, [SELECT COUNT() FROM Case WHERE ContactId = :contactId WITH USER_MODE], 'Job applicant should be created');
        }
    }

    @isTest
    static void testGetDuplicateUpdatePreview_Fields() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact existingContact = new Contact(FirstName = 'Jane', LastName = 'Doe', Email = 'jane.doe@example.com', Title = 'Lead');
            insert existingContact;

            Test.startTest();
            Map<String, Object> preview = HomeResumeParserController.getDuplicateUpdatePreview(
                '{"attributes":{"type":"Contact"},"FirstName":"Janet","LastName":"Doe","Email":"janet.doe@example.com","Title":"Lead"}',
                existingContact.Id, null);
            Test.stopTest();

            System.assertEquals(existingContact.Id, preview.get('contactId'));
            Map<String, Map<String, Object>> byField = new Map<String, Map<String, Object>>();
            for (Object o : (List<Object>) preview.get('fields')) {
                Map<String, Object> row = (Map<String, Object>) o;
                byField.put((String) row.get('fieldApi'), row);
            }
            System.assertEquals('jane.doe@example.com', byField.get('Email').get('oldValue'), 'Old value comes from the candidate');
            System.assertEquals('janet.doe@example.com', byField.get('Email').get('newValue'), 'New value comes from the resume');
            System.assertEquals(true, byField.get('Email').get('isChanged'));
            System.assertEquals(false, byField.get('Title').get('isChanged'));
            System.assertEquals('Update if Empty', byField.get('Title').get('rule'));
            System.assertEquals(0, ((List<Object>) preview.get('history')).size(), 'No history without parsed JSON');
        }
    }

    @isTest
    static void testGetDuplicateUpdatePreview_NumberCompare() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact existingContact = new Contact(LastName = 'Doe', MailingLatitude = 25, MailingLongitude = 80);
            insert existingContact;

            Test.startTest();
            Map<String, Object> same = HomeResumeParserController.getDuplicateUpdatePreview('{"LastName":"Doe","MailingLatitude":25.0}', existingContact.Id, null);
            Map<String, Object> diff = HomeResumeParserController.getDuplicateUpdatePreview('{"LastName":"Doe","MailingLatitude":26.5}', existingContact.Id, null);
            Test.stopTest();

            System.assertEquals(false, findField(same, 'MailingLatitude').get('isChanged'), '25 and 25.0 are the same number');
            System.assertEquals(true, findField(diff, 'MailingLatitude').get('isChanged'));
        }
    }

    private static Map<String, Object> findField(Map<String, Object> preview, String fieldApi) {
        for (Object o : (List<Object>) preview.get('fields')) {
            Map<String, Object> row = (Map<String, Object>) o;
            if (row.get('fieldApi') == fieldApi) return row;
        }
        return null;
    }

    @isTest
    static void testGetDuplicateUpdatePreview_History() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact existingContact = new Contact(FirstName = 'Jane', LastName = 'Doe');
            insert existingContact;
            insertExistingHistory(existingContact.Id);

            Test.startTest();
            Map<String, Object> preview = HomeResumeParserController.getDuplicateUpdatePreview(
                '{"FirstName":"Jane","LastName":"Doe"}', existingContact.Id, HISTORY_JSON);
            Test.stopTest();

            Map<String, Object> h = findHistory(preview, 'Task');
            System.assertNotEquals(null, h, 'Task history section should be returned');
            System.assertEquals(true, h.get('isChanged'));
            Map<String, String> oldStatus = new Map<String, String>();
            for (Object r : (List<Object>) h.get('oldRecords')) {
                Map<String, Object> rec = (Map<String, Object>) r;
                oldStatus.put((String) rec.get('summary'), (String) rec.get('status'));
            }
            Map<String, String> newStatus = new Map<String, String>();
            for (Object r : (List<Object>) h.get('newRecords')) {
                Map<String, Object> rec = (Map<String, Object>) r;
                newStatus.put((String) rec.get('summary'), (String) rec.get('status'));
            }
            System.assertEquals(3, oldStatus.size());
            System.assertEquals(3, newStatus.size());
            System.assertEquals('Same',    newStatus.get('Developer · Acme · 01/01/2020 – ?'));
            System.assertEquals('New',     newStatus.get('Senior Developer · Globex · 01/01/2022 – ?'));
            System.assertEquals('Changed', newStatus.get('Intern · Initech · 06/01/2019 – ?'));
            System.assertEquals('Removed', oldStatus.get('Analyst · Hooli · 01/01/2018 – ?'));
        }
    }

    @isTest
    static void testResolveDuplicateWithRules_SavesChangeLog() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact existingContact = new Contact(FirstName = 'Jane', LastName = 'Doe', Email = 'jane.doe@example.com');
            insert existingContact;
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(Status__c = 'Processing');
            insert log;
            String parsed = '{"FirstName":"Janet","LastName":"Doe","Email":"janet.doe@example.com"}';

            Test.startTest();
            Map<String, Object> result = HomeResumeParserController.resolveDuplicateWithRules(
                'Update', parsed, existingContact.Id, parsed, 'resume.pdf', 'application/pdf', null, log.Id, 'YQ==', null,
                '{"FirstName":"Always Update","Email":"Skip"}');
            Test.stopTest();

            System.assertEquals('SUCCESS', result.get('status'));
            System.assertEquals(true, result.get('hasFieldChanges'));
            Contact after = [SELECT FirstName, Email FROM Contact WHERE Id = :existingContact.Id WITH USER_MODE];
            System.assertEquals('Janet', after.FirstName);
            System.assertEquals('jane.doe@example.com', after.Email, 'Email rule was Skip so it must stay unchanged');

            String changesJson = HomeResumeParserController.getLogFieldChanges(log.Id);
            System.assert(changesJson.contains(existingContact.Id), 'Change log should reference the updated candidate');
            System.assert(changesJson.contains('Janet'), 'Changed field should be in the change log');
            System.assert(!changesJson.contains('janet.doe@example.com'), 'Skipped field must not appear in the change log');
        }
    }

    @isTest
    static void testResolveDuplicateWithRules_ReplaceHistory() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact existingContact = new Contact(FirstName = 'Jane', LastName = 'Doe');
            insert existingContact;
            insertExistingHistory(existingContact.Id);
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(Status__c = 'Processing');
            insert log;

            Test.startTest();
            HomeResumeParserController.resolveDuplicateWithRules(
                'Update', '{"FirstName":"Jane","LastName":"Doe"}', existingContact.Id, HISTORY_JSON,
                'resume.pdf', 'application/pdf', null, log.Id, 'YQ==', null, '{"object:Task":"Replace"}');
            Test.stopTest();

            Map<String, Integer> counts = taskCountByCompany(existingContact.Id);
            System.assertEquals(3, counts.values().size(), 'Replace should swap in the resume history');
            System.assert(!counts.containsKey('Hooli'), 'Entries not in the resume are removed');
            System.assert(counts.containsKey('Globex'));
            String changesJson = HomeResumeParserController.getLogFieldChanges(log.Id);
            System.assert(changesJson.contains('historyChanges') && changesJson.contains('Hooli') && changesJson.contains('Globex'),
                'Old and new history should be recorded in the change log');
        }
    }

    @isTest
    static void testResolveDuplicateWithRules_KeepExistingHistory() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact existingContact = new Contact(FirstName = 'Jane', LastName = 'Doe');
            insert existingContact;
            insertExistingHistory(existingContact.Id);
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(Status__c = 'Processing');
            insert log;

            Test.startTest();
            HomeResumeParserController.resolveDuplicateWithRules(
                'Update', '{"FirstName":"Jane","LastName":"Doe"}', existingContact.Id, HISTORY_JSON,
                'resume.pdf', 'application/pdf', null, log.Id, 'YQ==', null, '{"object:Task":"Keep existing"}');
            Test.stopTest();

            Map<String, Integer> counts = taskCountByCompany(existingContact.Id);
            System.assertEquals(new Set<String>{ 'Acme', 'Initech', 'Hooli' }, counts.keySet(), 'Keep existing must not touch history');
        }
    }

    @isTest
    static void testResolveDuplicateWithRules_AddNewOnlyHistory() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact existingContact = new Contact(FirstName = 'Jane', LastName = 'Doe');
            insert existingContact;
            insertExistingHistory(existingContact.Id);
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(Status__c = 'Processing');
            insert log;

            Test.startTest();
            HomeResumeParserController.resolveDuplicateWithRules(
                'Update', '{"FirstName":"Jane","LastName":"Doe"}', existingContact.Id, HISTORY_JSON,
                'resume.pdf', 'application/pdf', null, log.Id, 'YQ==', null, '{"object:Task":"Add new only"}');
            Test.stopTest();

            Map<String, Integer> counts = taskCountByCompany(existingContact.Id);
            System.assertEquals(1, counts.get('Acme'), 'Existing matching entry must not be duplicated');
            System.assertEquals(1, counts.get('Initech'), 'Existing entry with the same match key is kept, not re-added');
            System.assertEquals(1, counts.get('Hooli'), 'Existing entry not in the resume must be kept');
            System.assertEquals(1, counts.get('Globex'), 'New resume entry must be added');
            String changesJson = HomeResumeParserController.getLogFieldChanges(log.Id);
            System.assert(changesJson.contains('Add new only') && changesJson.contains('Globex'), 'Added entries should be in the change log');
        }
    }

    @isTest
    static void testResolveDuplicateWithRules_AppendsToExistingLog() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact c1 = new Contact(FirstName = 'Jane', LastName = 'One');
            Contact c2 = new Contact(FirstName = 'Jane', LastName = 'Two');
            insert new List<Contact>{ c1, c2 };
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(Status__c = 'Processing', Field_Changes_JSON__c = 'not valid json');
            insert log;
            String parsed = '{"FirstName":"Janet"}';

            Test.startTest();
            HomeResumeParserController.resolveDuplicateWithRules('Update', parsed, c1.Id, parsed, 'r.pdf', 'application/pdf', null, log.Id, null, null, null);
            HomeResumeParserController.resolveDuplicateWithRules('Update', parsed, c2.Id, parsed, 'r.pdf', 'application/pdf', null, log.Id, null, null, null);
            Test.stopTest();

            List<Object> entries = (List<Object>) JSON.deserializeUntyped(HomeResumeParserController.getLogFieldChanges(log.Id));
            System.assertEquals(2, entries.size(), 'Each updated candidate should get its own change-log entry');
        }
    }

    @isTest
    static void testGetLogFieldChanges_Null() {
        System.runAs(RspTestUsers.rspUser()) {
            System.assertEquals(null, HomeResumeParserController.getLogFieldChanges(null));
        }
    }

    // ─── Contact quick action ───────────────────────────────────────────────

    @isTest
    static void testParseResumeForContact() {
        System.runAs(RspTestUsers.rspUser()) {
            useParserMappings();
            Contact c = new Contact(LastName = 'Test', Title = 'Existing');
            insert c;

            Test.startTest();
            Map<String, Object> result = HomeResumeParserController.parseResumeForContact(
                null, 'text/plain', 'resume.txt', resumeText('Parsed', 'Name', 'parsed.name@example.com'), c.Id);
            Test.stopTest();

            System.assertEquals('SUCCESS', result.get('status'));
            Map<String, String> reasons = new Map<String, String>();
            for (Object o : (List<Object>) result.get('mappedFields')) {
                Map<String, String> f = (Map<String, String>) o;
                reasons.put(f.get('fieldApi'), f.get('reason'));
            }
            System.assertEquals('Always Update', reasons.get('FirstName'));
            System.assertEquals('Update if Empty', reasons.get('Phone'));
            System.assertEquals('Skip', reasons.get('Title'), 'Update if Empty with an existing value is skipped');
        }
    }

    private static String quickActionWrapper(Map<String, Object> payload) {
        return JSON.serialize(new Map<String, Object>{
            'parsedJsonStr' => JSON.serialize(payload), 'keyUsed' => HomeResumeParserController.PARSER_LABEL
        });
    }

    @isTest
    static void testApplyContactUpdates_WithRulesAndExistingFile() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact c = new Contact(LastName = 'Test', Email = 'keep@example.com');
            insert c;
            insertExistingHistory(c.Id);
            ContentVersion cv = new ContentVersion(Title = 'resume', PathOnClient = 'resume.pdf', VersionData = Blob.valueOf('pdf'));
            insert cv;
            Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE].ContentDocumentId;

            Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(HISTORY_JSON);
            payload.put('Email', 'changed@example.com');
            payload.put('Title', 'Engineer');
            payload.put('Phone', '555');

            Test.startTest();
            String result = HomeResumeParserController.applyContactUpdates(
                c.Id, quickActionWrapper(payload), null, 'resume.pdf', 'application/pdf',
                '{"Email":"Skip","Title":"Update if Empty","FirstName":"Always Update"}', docId);
            Test.stopTest();

            System.assertEquals('SUCCESS', result);
            Contact after = [SELECT FirstName, Email, Title, Phone FROM Contact WHERE Id = :c.Id WITH USER_MODE];
            System.assertEquals('Jane', after.FirstName);
            System.assertEquals('keep@example.com', after.Email, 'Skipped field must not change');
            System.assertEquals('Engineer', after.Title);
            System.assertEquals('555', after.Phone, 'No rule given -> falls back to the mapping (Update if Empty)');
            System.assertEquals(3, [SELECT COUNT() FROM Task WHERE WhoId = :c.Id WITH USER_MODE]);
        }
    }

    @isTest
    static void testApplyContactUpdates_NewFileAndError() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact c = new Contact(LastName = 'Test');
            insert c;

            Test.startTest();
            String result = HomeResumeParserController.applyContactUpdates(
                c.Id, quickActionWrapper(new Map<String, Object>{ 'FirstName' => 'Updated' }), 'YQ==', 'resume.pdf', 'application/pdf', null, null);
            Boolean failed = false;
            try {
                HomeResumeParserController.applyContactUpdates(c.Id, 'not json', null, null, null, null, null);
            } catch (AuraHandledException e) {
                failed = true;
            }
            Test.stopTest();

            System.assertEquals('SUCCESS', result);
            System.assertEquals('Updated', [SELECT FirstName FROM Contact WHERE Id = :c.Id WITH USER_MODE].FirstName);
            System.assert(failed, 'Invalid payload should raise an error');
        }
    }

    // ─── Misc helpers / settings ────────────────────────────────────────────

    @isTest
    static void testGetParsingStats() {
        System.runAs(RspTestUsers.rspUser()) {
            insert new List<Resume_Parser_Log__c>{
                new Resume_Parser_Log__c(Status__c = 'Completed'),
                new Resume_Parser_Log__c(Status__c = 'Failed'),
                new Resume_Parser_Log__c(Status__c = 'Processing'),
                new Resume_Parser_Log__c(Status__c = 'Queued')
            };

            Test.startTest();
            Map<String, Object> summary = HomeResumeParserController.getParsingStats();
            Test.stopTest();

            System.assertEquals(true, summary.get('success'));
            System.assertEquals(1, summary.get('totalSuccess'));
            System.assertEquals(1, summary.get('totalFailed'));
            System.assertEquals(1, summary.get('currentlyProcessing'));
            System.assertEquals(1, summary.get('currentlyQueued'));
            System.assertEquals(50, summary.get('successRate'));
        }
    }

    @isTest
    static void testJobConfigHelpers() {
        System.runAs(RspTestUsers.rspUser()) {
            useCaseAsJobApplicant();
            insert new Case(Subject = 'Recent Job');

            Test.startTest();
            String jobObject = HomeResumeParserController.getJobObjectApiName();
            List<Map<String, String>> jobs = HomeResumeParserController.getRecentJobs();
            HomeResumeParserController.testJobFormFields = new List<Resume_Parser_Form_Field__mdt>();
            String fallback = HomeResumeParserController.getJobObjectApiName();
            List<Map<String, String>> noJobs = HomeResumeParserController.getRecentJobs();
            Test.stopTest();

            System.assertEquals('Case', jobObject, 'Job object is resolved from the lookup field');
            System.assertNotEquals(null, jobs);
            System.assertEquals('Job__c', fallback, 'Falls back to Job__c without config');
            System.assertEquals(0, noJobs.size());
        }
    }

    @isTest
    static void testFileHelpers() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact c = new Contact(LastName = 'Files');
            insert c;
            Map<String, String> expected = new Map<String, String>{
                'pdf' => 'application/pdf', 'doc' => 'application/msword',
                'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
                'png' => 'image/png', 'jpg' => 'image/jpeg', 'txt' => 'text/plain', 'csv' => 'application/octet-stream'
            };
            Map<String, Id> cvByExt = new Map<String, Id>();
            List<ContentVersion> cvs = new List<ContentVersion>();
            for (String ext : expected.keySet()) {
                cvs.add(new ContentVersion(Title = 'resume', PathOnClient = 'resume.' + ext, VersionData = Blob.valueOf('x'), FirstPublishLocationId = c.Id));
            }
            insert cvs;
            for (ContentVersion cv : [SELECT ContentDocumentId, FileExtension FROM ContentVersion WHERE Id IN :cvs WITH USER_MODE]) {
                cvByExt.put(cv.FileExtension, cv.ContentDocumentId);
            }

            Test.startTest();
            for (String ext : expected.keySet()) {
                Map<String, String> data = HomeResumeParserController.getExistingFileData(cvByExt.get(ext));
                System.assertEquals(expected.get(ext), data.get('mimeType'), 'Mime type for .' + ext);
                System.assertEquals('resume.' + ext, data.get('fileName'));
            }
            List<Map<String, String>> files = HomeResumeParserController.getContactFiles(c.Id);
            Test.stopTest();

            System.assert(files.size() >= 2, 'PDF / Word / image files should be listed');
        }
    }

    @isTest
    static void testFieldAndPicklistMetadata() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, String> labels = HomeResumeParserController.getContactFieldLabels(new List<String>{ 'Email', 'Not_A_Field__c' });
            Map<String, String> empty = HomeResumeParserController.getContactFieldLabels(null);
            Map<String, Object> picklists = HomeResumeParserController.getMultiSelectPicklistMetadata(new List<String>{ 'LeadSource', 'Not_A_Field__c' });
            Test.stopTest();

            System.assertEquals('Not_A_Field__c', labels.get('Not_A_Field__c'), 'Unknown fields fall back to the API name');
            System.assertNotEquals(null, labels.get('Email'));
            System.assert(empty.isEmpty());
            System.assert(picklists.containsKey('LeadSource'));
        }
    }

    @isTest
    static void testSettingsAndOptions() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            System.assertNotEquals(null, HomeResumeParserController.getFormFields());
            System.assertNotEquals(null, HomeResumeParserController.getParserSettings());
            System.assertNotEquals(null, HomeResumeParserController.getNamespacePrefix());
            Test.stopTest();
        }
    }

    @isTest
    static void testGetLiveDuplicateContacts() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact c = new Contact(LastName = 'Test');
            insert c;

            Test.startTest();
            List<Contact> dupes = HomeResumeParserController.getLiveDuplicateContacts(new List<Id>{ c.Id });
            List<Contact> none = HomeResumeParserController.getLiveDuplicateContacts(new List<Id>());
            Test.stopTest();

            System.assertEquals(1, dupes.size());
            System.assertEquals(0, none.size());
        }
    }

    @isTest
    static void testCheckDuplicates_GroupedLogic() {
        System.runAs(RspTestUsers.rspUser()) {
            Resume_Parser_Settings__c s = Resume_Parser_Settings__c.getOrgDefaults();
            s.Duplicate_Match_Fields__c = '(Email AND LastName) OR (Phone AND FirstName)';
            update s;
            insert new Contact(FirstName = 'Ann', LastName = 'Lee', Email = 'ann.lee@example.com', Phone = '111');

            Test.startTest();
            Map<Contact, List<Contact>> byEmail = HomeResumeParserController.checkDuplicates(new List<Contact>{
                new Contact(FirstName = 'Other', LastName = 'Lee', Email = 'ann.lee@example.com') });
            Map<Contact, List<Contact>> noMatch = HomeResumeParserController.checkDuplicates(new List<Contact>{
                new Contact(FirstName = 'Other', LastName = 'Smith', Email = 'ann.lee@example.com', Phone = '111') });
            Test.stopTest();

            System.assertEquals(1, byEmail.values()[0].size(), 'Email + LastName group should match');
            System.assert(noMatch.isEmpty(), 'Neither group fully matches');
        }
    }

    @isTest
    static void testDeduplicateContacts() {
        System.runAs(RspTestUsers.rspUser()) {
            insert new List<Contact>{
                new Contact(FirstName = 'Test', LastName = 'Dupe1', Email = 'testdupe@example.com'),
                new Contact(FirstName = 'Test', LastName = 'Dupe2', Email = 'testdupe@example.com')
            };

            Test.startTest();
            HomeResumeParserController.deduplicateContacts(new List<Contact>{
                new Contact(FirstName = 'Test', LastName = 'Dupe3', Email = 'testdupe@example.com') });
            Test.stopTest();

            System.assertEquals(2, [SELECT COUNT() FROM Contact WHERE Email = 'testdupe@example.com' WITH USER_MODE]);
        }
    }

    @isTest
    static void findsContactNamedInBlockedDuplicateError() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact existing = new Contact(FirstName = 'Nanditha', LastName = 'K', Email = 'nk@example.com');
            insert existing;
            List<Contact> found = HomeResumeParserController.findBlockingDuplicateIn(new List<String>{
                'Some other error',
                '10001: Candidate \'firstname = Nanditha\' and lastname = \'K\' already exists. You can\'t insert this candidate. ' +
                'Existing candidate Id is ' + existing.Id
            });
            Assert.areEqual(1, found.size());
            Assert.areEqual(existing.Id, found[0].Id);
            Assert.areEqual('nk@example.com', found[0].Email);
            Assert.isTrue(HomeResumeParserController.findBlockingDuplicateIn(new List<String>{ 'REQUIRED_FIELD_MISSING' }).isEmpty());
        }
    }

    @isTest
    static void matchesNumbersToRangePicklists() {
        System.runAs(RspTestUsers.rspUser()) {
            List<Schema.PicklistEntry> entries = (List<Schema.PicklistEntry>) JSON.deserialize(
                '[{"active":true,"defaultValue":false,"label":"Less than 1 Year","value":"LT1"},' +
                '{"active":true,"defaultValue":false,"label":"01-03 Years","value":"01-03 Years"},' +
                '{"active":true,"defaultValue":false,"label":"04-06 Years","value":"04-06 Years"},' +
                '{"active":false,"defaultValue":false,"label":"07-09 Years","value":"OLD"},' +
                '{"active":true,"defaultValue":false,"label":"10+ Years","value":"10+ Years"}]',
                List<Schema.PicklistEntry>.class);
            Assert.areEqual('10+ Years', HomeResumeParserController.matchRangePicklist('10', entries));
            Assert.areEqual('10+ Years', HomeResumeParserController.matchRangePicklist('25', entries));
            Assert.areEqual('04-06 Years', HomeResumeParserController.matchRangePicklist('5', entries));
            Assert.areEqual('01-03 Years', HomeResumeParserController.matchRangePicklist('3.5', entries));
            Assert.areEqual('LT1', HomeResumeParserController.matchRangePicklist('0', entries));
            Assert.isNull(HomeResumeParserController.matchRangePicklist('8', entries), 'inactive values are skipped');
            Assert.isNull(HomeResumeParserController.matchRangePicklist('ten', entries));
        }
    }

    @isTest
    static void buildContactSkipsEmptySkillGroupsAndAddsDerivedKeys() {
        System.runAs(RspTestUsers.rspUser()) {
            List<Resume_Parser_Mapping__mdt> mappings = new List<Resume_Parser_Mapping__mdt>{
                new Resume_Parser_Mapping__mdt(JSON_Node_Path__c = 'skills', Field_API_Name__c = 'Description', Target_Object__c = 'Contact'),
                new Resume_Parser_Mapping__mdt(JSON_Node_Path__c = 'previousEmployers', Field_API_Name__c = 'Department', Target_Object__c = 'Contact'),
                new Resume_Parser_Mapping__mdt(JSON_Node_Path__c = 'personalInfo.lastName', Field_API_Name__c = 'LastName', Target_Object__c = 'Contact')
            };
            String longName = 'Employer With A Very Long Name Number ';
            Map<String, Object> data = (Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(new Map<String, Object>{
                'personalInfo' => new Map<String, Object>{ 'lastName' => 'Carter' },
                'skills' => new Map<String, Object>{
                    'technical' => new List<Object>{ 'Critical Care', 'Telemetry' },
                    'soft' => new List<Object>(), 'tools' => new List<Object>(), 'languages' => new List<Object>{ '' }
                },
                'workExperience' => new List<Object>{
                    new Map<String, Object>{ 'company' => longName + '1', 'isCurrent' => false },
                    new Map<String, Object>{ 'company' => longName + '2', 'isCurrent' => false },
                    new Map<String, Object>{ 'company' => longName + '3', 'isCurrent' => false }
                }
            }));
            Contact c = HomeResumeParserController.buildContact(data, JSON.serialize(data), 'r.pdf', 'application/pdf', 'Rule-Based (no AI)', mappings);
            Assert.areEqual('Technical: Critical Care, Telemetry', c.Description, 'empty groups are not written');
            Integer deptLength = Contact.Department.getDescribe().getLength();
            Assert.isTrue(c.Department.length() <= deptLength, 'text longer than the field is cut to fit');
            Assert.isTrue(c.Department.startsWith(longName + '1'), c.Department);
        }
    }
}
