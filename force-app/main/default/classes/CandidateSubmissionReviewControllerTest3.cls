@isTest
public class CandidateSubmissionReviewControllerTest3 {

    @testSetup
    static void setup() {
        Account acc = new Account(Name = 'Review Coverage Account');
        insert acc;

        Contact cand = new Contact(FirstName = 'Jane', LastName = 'Candidate', AccountId = acc.Id, Email = 'jane.candidate@example.com');
        Contact hm = new Contact(FirstName = 'Hank', LastName = 'Manager', AccountId = acc.Id, Email = 'hank.manager@example.com');
        insert new List<Contact>{ cand, hm };

        Candidate_Submission__c sub = new Candidate_Submission__c(
            Candidate__c = cand.Id,
            Account__c = acc.Id,
            Approval_Status__c = 'Draft'
        );

        // Job Applicant is org-specific (not part of the package), so it is created dynamically when available
        String subJaField = getSubmissionJobApplicantField();
        if (subJaField != null) {
            String jaObjName = ResumeStudioConfig.getJobApplicantObjectName();
            SObject ja = ResumeStudioConfig.getGlobalDescribeCached().get(jaObjName).newSObject();
            putIfExists(ja, jaObjName, 'Candidate__c', cand.Id);
            putIfExists(ja, jaObjName, ResumeStudioConfig.getJobApplicantAccountLookup(), acc.Id);
            putIfExists(ja, jaObjName, ResumeStudioConfig.getJobApplicantAccountManagerField(), UserInfo.getUserId());
            putIfExists(ja, jaObjName, ResumeStudioConfig.getJobApplicantHiringManagerField(), hm.Id);
            insert ja;
            sub.put(subJaField, ja.Id);
        }
        insert sub;

        ContentVersion cv = new ContentVersion(
            Title = 'Resume',
            PathOnClient = 'resume.pdf',
            VersionData = Blob.valueOf('pdf'),
            IsMajorVersion = true
        );
        insert cv;
        Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE].ContentDocumentId;
        insert new ContentDocumentLink(LinkedEntityId = sub.Id, ContentDocumentId = docId, ShareType = 'V');

        insert new Attachment(Name = 'Merged.pdf', Body = Blob.valueOf('merged'), ParentId = sub.Id, ContentType = 'application/pdf');
    }

    // Submission -> Job Applicant lookup, or null when the Job Applicant object/field is not in this org
    private static String getSubmissionJobApplicantField() {
        String jaObjName = ResumeStudioConfig.getJobApplicantObjectName();
        if (!ResumeStudioConfig.isObjectAvailable(jaObjName)) return null;
        return ResumeStudioConfig.getSafeField(
            Candidate_Submission__c.SObjectType.getDescribe().getName(),
            ResumeStudioConfig.getJobApplicantLookupName()
        );
    }

    private static void putIfExists(SObject record, String objName, String fieldName, Object value) {
        String safeField = String.isNotBlank(fieldName) ? ResumeStudioConfig.getSafeField(objName, fieldName) : null;
        if (safeField != null) record.put(safeField, value);
    }

    private static Candidate_Submission__c getSub() {
        return [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];
    }

    private static Id getJobApplicantId(Id submissionId) {
        String subJaField = getSubmissionJobApplicantField();
        if (subJaField == null) return null;
        SObject sub = Database.queryWithBinds('SELECT ' + String.escapeSingleQuotes(subJaField) + ' FROM Candidate_Submission__c WHERE Id = :submissionId LIMIT 1',
            new Map<String, Object>{ 'submissionId' => submissionId }, AccessLevel.USER_MODE)[0];
        return (Id) sub.get(subJaField);
    }

    @isTest
    static void testReviewButtonConfigs() {
        System.runAs(RspTestUsers.rspUser()) {
            Map<String, Boolean> configs = CandidateSubmissionReviewController.getReviewButtonConfigs();
            System.assert(configs.containsKey('Submit_to_AM'));
        }
    }

    @isTest
    static void testEmailDefaultsAccountManagerFromJobApplicant() {
        Id subId = getSub().Id;
        Id jaId = getJobApplicantId(subId);
        System.runAs(RspTestUsers.rspUser()) {
            Map<String, Object> defaults = CandidateSubmissionReviewController.getEmailDefaults(subId, 'Submitted to Account manager');
            List<Map<String, String>> toList = (List<Map<String, String>>) defaults.get('to');
            if (jaId == null) return;
            System.assertEquals(1, toList.size(), 'Account Manager from Job Applicant should be pre-filled');
            System.assertEquals(UserInfo.getUserEmail(), toList[0].get('email'));
        }
    }

    @isTest
    static void testEmailDefaultsHiringManager() {
        Id subId = getSub().Id;
        Id jaId = getJobApplicantId(subId);
        System.runAs(RspTestUsers.rspUser()) {
            Map<String, Object> defaults = CandidateSubmissionReviewController.getEmailDefaults(subId, 'Approved');
            List<Map<String, String>> toList = (List<Map<String, String>>) defaults.get('to');
            if (jaId == null) return;
            System.assertEquals(1, toList.size(), 'Hiring Manager should be pre-filled');
            System.assertEquals('hank.manager@example.com', toList[0].get('email'));
        }
    }

    @isTest
    static void testEmailDefaultsNullRecord() {
        System.runAs(RspTestUsers.rspUser()) {
            System.assertEquals(0, CandidateSubmissionReviewController.getEmailDefaults(null, 'Approved').size());
        }
    }

    @isTest
    static void testTemplateFoldersAndRender() {
        Id subId = getSub().Id;
        User rsp = RspTestUsers.rspUser();
        System.runAs(rsp) {
            // Template lives in the reviewer's own personal folder so they can list and render it
            EmailTemplate tmpl = new EmailTemplate(
                Name = 'RSP Review Coverage Template',
                DeveloperName = 'RSP_Review_Coverage_Template_' + String.valueOf(Crypto.getRandomInteger()).replace('-', ''),
                TemplateType = 'text',
                FolderId = rsp.Id,
                IsActive = true,
                Subject = 'Submission {{{Candidate_Submission__c.Name}}}',
                Body = 'Hi {{{Recipient.FirstName}}}, candidate {{{Candidate_Submission__c.Candidate__r.Name}}} - {{{Candidate_Submission__c.Approval_Status__c}}}'
            );
            insert tmpl;

            Test.startTest();
            System.assertNotEquals(null, CandidateSubmissionReviewController.getEmailTemplateFolders());
            List<EmailTemplate> inFolder = CandidateSubmissionReviewController.getEmailTemplatesByFolder(rsp.Id);
            System.assertEquals(1, inFolder.size(), 'The active template in the folder should be returned');
            System.assertEquals(tmpl.Id, inFolder[0].Id);
            System.assertEquals(null, CandidateSubmissionReviewController.getDefaultTemplateForAction(subId, 'Approved'));
            Map<String, String> rendered = CandidateSubmissionReviewController.renderEmailTemplate(subId, tmpl.Id);
            Test.stopTest();

            System.assertNotEquals(null, rendered.get('subject'));
            System.assert(rendered.get('body').contains('Jane'), 'Candidate name should be merged into body');
        }
    }

    @isTest
    static void testSearchContacts() {
        System.runAs(RspTestUsers.rspUser()) {
            System.assertEquals(0, CandidateSubmissionReviewController.searchContacts('a').size());
            System.assertNotEquals(0, CandidateSubmissionReviewController.searchContacts(UserInfo.getLastName()).size(),
                'The running user should find themselves by last name');
        }
    }

    @isTest
    static void testEmailAttachmentsFromUiStateIndividual() {
        Candidate_Submission__c sub = getSub();
        Id docId = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :sub.Id WITH USER_MODE LIMIT 1].ContentDocumentId;
        Id attId = [SELECT Id FROM Attachment WHERE ParentId = :sub.Id WITH USER_MODE LIMIT 1].Id;

        System.runAs(RspTestUsers.rspUser()) {
            List<Map<String, String>> atts = CandidateSubmissionReviewController.getEmailAttachments(
                sub.Id, false, null, new List<String>{ String.valueOf(docId), String.valueOf(attId) }
            );
            System.assertEquals(2, atts.size());
        }
    }

    @isTest
    static void testEmailAttachmentsFromUiStateMerged() {
        Candidate_Submission__c sub = getSub();
        Id attId = [SELECT Id FROM Attachment WHERE ParentId = :sub.Id WITH USER_MODE LIMIT 1].Id;

        System.runAs(RspTestUsers.rspUser()) {
            List<Map<String, String>> atts = CandidateSubmissionReviewController.getEmailAttachments(sub.Id, true, String.valueOf(attId), null);
            System.assertEquals(1, atts.size());
            System.assertEquals('Merged.pdf', atts[0].get('name'));
        }
    }

    @isTest
    static void testEmailAttachmentsFromSavedJson() {
        Candidate_Submission__c sub = getSub();
        Id docId = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :sub.Id WITH USER_MODE LIMIT 1].ContentDocumentId;
        Id attId = [SELECT Id FROM Attachment WHERE ParentId = :sub.Id WITH USER_MODE LIMIT 1].Id;

        System.runAs(RspTestUsers.rspUser()) {
            sub.Document_Selection_JSON__c = JSON.serialize(new Map<String, Object>{
                'isCombineEnabled' => false,
                'finalIndividualDocIds' => new List<String>{ String.valueOf(docId), String.valueOf(attId) }
            });
            update sub;
            System.assertEquals(2, CandidateSubmissionReviewController.getEmailAttachments(sub.Id, null, null, null).size());

            sub.Document_Selection_JSON__c = JSON.serialize(new Map<String, Object>{
                'isCombineEnabled' => true,
                'finalMergedAttachmentId' => String.valueOf(attId)
            });
            update sub;
            System.assertEquals(1, CandidateSubmissionReviewController.getEmailAttachments(sub.Id, null, null, null).size());
        }
    }

    @isTest
    static void testSendEmailWithAttachmentsAndCopies() {
        Candidate_Submission__c sub = getSub();
        User rsp = RspTestUsers.rspUser();
        Map<String, Object> res;

        System.runAs(rsp) {
            Test.startTest();
            res = CandidateSubmissionReviewController.sendEmailAndUpdateStatus(
                sub.Id, 'Approved', 'Looks good',
                rsp.Email + '; client@example.com', 'cc@example.com', 'bcc@example.com',
                'Subject', '<p>Body</p>'
            );
            Test.stopTest();
        }

        System.assertEquals(true, res.get('success'));
        System.assertEquals('Approved', [SELECT Approval_Status__c FROM Candidate_Submission__c WHERE Id = :sub.Id WITH SYSTEM_MODE].Approval_Status__c);
        EmailMessage logged = [SELECT Id FROM EmailMessage WHERE RelatedToId = :sub.Id WITH USER_MODE LIMIT 1];
        System.assertEquals(0, [SELECT COUNT() FROM Attachment WHERE ParentId = :logged.Id WITH USER_MODE], 'No classic attachments are written on the logged email');
        System.assertEquals(2, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :logged.Id WITH USER_MODE],
            'The file and the classic attachment (logged as a File) should both be linked to the logged email');
        System.assert([SELECT COUNT() FROM EmailMessageRelation WHERE EmailMessageId = :logged.Id AND RelationId = :rsp.Id WITH USER_MODE] > 0,
            'Internal recipients should be related to the logged email');
    }

    @isTest
    static void testStageStatusFromSelectedTemplateAndSavedState() {
        Candidate_Submission__c sub = getSub();
        Candidate_Submission__c tmpl = new Candidate_Submission__c(
            Stage_Config_JSON__c = '[{"stageKey":"Resume","isActive":true,"isRequired":true,"stageIndex":1},'
                + '{"stageKey":"References","isActive":true,"isRequired":false,"stageIndex":2},'
                + '{"stageKey":"Credentials","isActive":true,"isRequired":false,"stageIndex":3},'
                + '{"stageKey":"Review","isActive":true,"isRequired":false,"stageIndex":4}]'
        );
        insert tmpl;

        sub.Document_Selection_JSON__c = JSON.serialize(new Map<String, Object>{
            'selectedTemplateId' => String.valueOf(tmpl.Id),
            'documents' => new Map<String, Object>{ 'Resume' => '069000000000000AAA' },
            'stageStatus' => new Map<String, Object>{ 'References__c' => 'Completed', 'Credentials__c' => true }
        });
        update sub;

        List<Map<String, Object>> stages;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            stages = CandidateSubmissionReviewController.getSubmissionStageStatus(sub.Id);
            Test.stopTest();
        }

        System.assertNotEquals(null, stages);
        for (Map<String, Object> s : stages) {
            System.assertEquals(true, s.get('completed'), 'Stage ' + s.get('stageKey') + ' should be completed');
        }
    }

    @isTest
    static void testInitialDataFromJobApplicant() {
        Id jaId = getJobApplicantId(getSub().Id);
        if (jaId == null) return; // Job Applicant object not available in this org

        CandidateSubmissionController.InitData fromJa;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            fromJa = CandidateSubmissionController.getInitialDataWithJobApplicant(jaId, null, null);
            Test.stopTest();
        }

        System.assertEquals(jaId, fromJa.jobApplicantId);
        System.assertEquals(UserInfo.getUserEmail(), fromJa.jobApplicantAccountManagerEmail);
        System.assertEquals('hank.manager@example.com', fromJa.jobApplicantHiringManagerEmail);
    }

    @isTest
    static void testInitialDataClientRecruiterSameFieldAsAccountManager() {
        Id jaId = getJobApplicantId(getSub().Id);
        if (jaId == null) return; // Job Applicant object not available in this org

        String amField = ResumeStudioConfig.getJobApplicantAccountManagerField();
        Resume_Studio_Object_Config__mdt settings = ResumeStudioConfig.getSettings().clone();
        settings.Job_App_Client_Recruiter_Field__c = amField;
        ResumeStudioConfig.mockSettings = settings;

        CandidateSubmissionController.InitData data;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            data = CandidateSubmissionController.getInitialDataWithJobApplicant(jaId, null, null);
            Test.stopTest();
        }

        System.assertEquals(UserInfo.getUserEmail(), data.jobApplicantAccountManagerEmail);
        System.assertEquals(UserInfo.getUserEmail(), data.jobApplicantClientRecruiterEmail,
            'Client Recruiter should resolve from the shared Account Manager field without a duplicate-field query error');
    }

    @isTest
    static void testInitialDataFromContactWithJobApplicant() {
        Candidate_Submission__c sub = getSub();
        Id candId = [SELECT Candidate__c FROM Candidate_Submission__c WHERE Id = :sub.Id WITH SYSTEM_MODE].Candidate__c;
        Id jaId = getJobApplicantId(sub.Id);

        CandidateSubmissionController.InitData fromContact;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            fromContact = CandidateSubmissionController.getInitialDataWithJobApplicant(candId, 'Contact', jaId);
            Test.stopTest();
        }

        System.assertEquals(candId, fromContact.candidateId);
        System.assertEquals(jaId, fromContact.jobApplicantId);
    }

    @isTest
    static void testSubmissionContextAndStagesWithJobApplicant() {
        Candidate_Submission__c sub = getSub();
        System.runAs(RspTestUsers.rspUser()) {
            Map<String, String> ctx = CandidateSubmissionReviewController.getSubmissionContext(sub.Id);
            System.assertEquals('Jane Candidate', ctx.get('candidateName'));
            System.assertEquals('Review Coverage Account', ctx.get('accountName'));
            System.assertNotEquals(null, CandidateSubmissionReviewController.getSubmissionStageStatus(sub.Id));
        }
    }
}
