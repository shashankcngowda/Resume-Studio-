@isTest
public class CandidateSubmissionReviewControllerTest {

    @testSetup
    static void setup() {
        Account acc = new Account(Name = 'Test Account');
        insert acc;

        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate', AccountId = acc.Id);
        insert c;

        Candidate_Submission__c sub = new Candidate_Submission__c(
            Candidate__c = c.Id,
            Account__c = acc.Id
        );
        insert sub;

        ContentVersion cv = new ContentVersion(
            Title = 'Test Document',
            PathOnClient = 'test.pdf',
            VersionData = Blob.valueOf('Test Content'),
            IsMajorVersion = true
        );
        insert cv;

        Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE].ContentDocumentId;
        ContentDocumentLink cdl = new ContentDocumentLink(
            LinkedEntityId = sub.Id,
            ContentDocumentId = docId,
            ShareType = 'V'
        );
        insert cdl;

        Attachment att = new Attachment(
            Name = 'Test Attachment.pdf',
            Body = Blob.valueOf('Test Att'),
            ParentId = sub.Id
        );
        insert att;
    }

    @isTest
    static void testGetSubmissionContext() {
        Candidate_Submission__c sub = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, String> ctx = CandidateSubmissionReviewController.getSubmissionContext(sub.Id);
            Test.stopTest();
            System.assertNotEquals(null, ctx);
            System.assertEquals('Test Candidate', ctx.get('candidateName'));
            System.assertEquals('Test Account', ctx.get('accountName'));
        }
    }

    @isTest
    static void testGetSubmissionStageStatus() {
        Candidate_Submission__c sub = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];

        sub.Stage_Config_JSON__c = '[{"stageKey": "Resume", "isActive": true, "isRequired": true, "stageIndex": 1}]';
        update sub;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            List<Map<String, Object>> stages = CandidateSubmissionReviewController.getSubmissionStageStatus(sub.Id);
            Test.stopTest();
            System.assertNotEquals(null, stages);
            for (Map<String, Object> s : stages) {
                System.assertNotEquals('Review', s.get('stageKey'), 'Review stage must never be listed');
            }
        }
    }

    @isTest
    static void testGetSubmissionDocuments() {
        Candidate_Submission__c sub = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            List<Map<String, String>> docs = CandidateSubmissionReviewController.getSubmissionDocuments(sub.Id);
            Test.stopTest();
            System.assertEquals(1, docs.size(), 'Should find the attached document');
            System.assertEquals('Test Document', docs[0].get('title'));
        }
    }

    @isTest
    static void testUpdateSubmissionStatus() {
        Candidate_Submission__c sub = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            CandidateSubmissionReviewController.updateSubmissionStatus(sub.Id, 'Approved', 'Test comments');
            Test.stopTest();
        }
        Candidate_Submission__c updated = [SELECT Approval_Status__c, Reviewer_Comments__c FROM Candidate_Submission__c WHERE Id = :sub.Id WITH SYSTEM_MODE];
        System.assertEquals('Approved', updated.Approval_Status__c);
        System.assertEquals('Test comments', updated.Reviewer_Comments__c);
    }

    @isTest
    static void testGetEmailDefaults() {
        Candidate_Submission__c sub = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];
        Account acc = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        Contact am = new Contact(FirstName = 'Alice', LastName = 'Manager', Email = 'alice.manager@example.com', AccountId = acc.Id);
        insert am;
        sub.Account_Manager__c = am.Id;
        update sub;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, Object> defaults = CandidateSubmissionReviewController.getEmailDefaults(sub.Id, 'Submit to AM');
            Test.stopTest();
            List<Map<String, String>> toList = (List<Map<String, String>>) defaults.get('to');
            System.assertEquals(1, toList.size(), 'Account Manager should be pre-filled');
            System.assertEquals('alice.manager@example.com', toList[0].get('email'));
            System.assertEquals(0, ((List<Map<String, String>>) defaults.get('cc')).size());
        }
    }

    @isTest
    static void testSendEmailAndUpdateStatus() {
        Candidate_Submission__c sub = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];
        Map<String, Object> res;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            res = CandidateSubmissionReviewController.sendEmailAndUpdateStatus(
                sub.Id, 'Submitted to Account manager', 'Test comments', 'test@example.com', '', '', 'Test Subject', 'Test Body'
            );
            Test.stopTest();
        }
        System.assertEquals(true, res.get('success'));
        System.assertEquals('Submitted to Account manager', [SELECT Approval_Status__c FROM Candidate_Submission__c WHERE Id = :sub.Id WITH SYSTEM_MODE].Approval_Status__c);
        EmailMessage logged = [SELECT Subject, Status FROM EmailMessage WHERE RelatedToId = :sub.Id WITH USER_MODE LIMIT 1];
        System.assertEquals('Test Subject', logged.Subject);
        System.assertEquals('3', logged.Status, 'Sent email should be logged with status Sent');
    }

    @isTest
    static void testGetSubmissionContextNull() {
        Boolean thrown = false;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                CandidateSubmissionReviewController.getSubmissionContext(null);
            } catch (AuraHandledException e) {
                thrown = true;
            }
            Test.stopTest();
        }
        System.assert(thrown, 'A null submission Id must be rejected');
    }
}
