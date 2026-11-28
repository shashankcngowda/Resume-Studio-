@isTest
public class CandidateSubmissionReviewControllerTest2 {

    @testSetup
    static void setup() {
        Account acc = new Account(Name = 'Test Account');
        insert acc;
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate', Email = 'test@example.com', AccountId = acc.Id);
        insert c;
        Candidate_Submission__c sub = new Candidate_Submission__c(Candidate__c = c.Id, Approval_Status__c = 'Draft');
        insert sub;
    }

    private static Candidate_Submission__c getSub() {
        return [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];
    }

    @isTest
    static void testPendingAmApprovalLogsDraftEmail() {
        Id subId = getSub().Id;
        Map<String, Object> res;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            res = CandidateSubmissionReviewController.sendEmailAndUpdateStatus(
                subId, 'Pending AM Approval', 'Notes', 'am@example.com', 'cc@example.com', 'bcc@example.com', 'Subject', '<p>Body</p>'
            );
            Test.stopTest();
            // Draft emails are only visible to their creator, so verify inside runAs
            EmailMessage draft = [SELECT Status, ToAddress, CcAddress, TextBody FROM EmailMessage WHERE RelatedToId = :subId WITH USER_MODE LIMIT 1];
            System.assertEquals('5', draft.Status, 'Pending AM Approval keeps the email as a draft');
            System.assertEquals('am@example.com', draft.ToAddress);
            System.assertEquals('cc@example.com', draft.CcAddress);
            System.assertEquals('Body', draft.TextBody);
        }
        System.assertEquals(true, res.get('success'));
        Candidate_Submission__c updated = [SELECT Approval_Status__c, Reviewer_Comments__c FROM Candidate_Submission__c WHERE Id = :subId WITH SYSTEM_MODE];
        System.assertEquals('Pending AM Approval', updated.Approval_Status__c);
        System.assertEquals('Notes', updated.Reviewer_Comments__c);
    }

    @isTest
    static void testNoRecipientsOnlyUpdatesStatus() {
        Id subId = getSub().Id;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, Object> res = CandidateSubmissionReviewController.sendEmailAndUpdateStatus(
                subId, CandidateSubmissionReviewController.STATUS_CLIENT_RECRUITER, 'Sent to client', '', '', '', 'Subject', 'Body'
            );
            Test.stopTest();
            System.assertEquals(true, res.get('success'));
        }
        System.assertEquals(0, [SELECT COUNT() FROM EmailMessage WHERE RelatedToId = :subId WITH USER_MODE], 'No recipients means nothing is logged');
        System.assertEquals(CandidateSubmissionReviewController.STATUS_CLIENT_RECRUITER,
            [SELECT Approval_Status__c FROM Candidate_Submission__c WHERE Id = :subId WITH SYSTEM_MODE].Approval_Status__c);
    }

    @isTest
    static void testEmailDefaultsWithoutJobApplicant() {
        Id subId = getSub().Id;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, Object> approved = CandidateSubmissionReviewController.getEmailDefaults(subId, 'Approved');
            Map<String, Object> toAm = CandidateSubmissionReviewController.getEmailDefaults(subId, 'Submitted to Account manager');
            Test.stopTest();
            // No Account Manager on the submission and no Job Applicant object in this org
            System.assertEquals(0, ((List<Map<String, String>>) approved.get('to')).size());
            System.assertEquals(0, ((List<Map<String, String>>) toAm.get('to')).size());
            System.assert(approved.containsKey('bcc'));
        }
    }

    @isTest
    static void testNullInputs() {
        Boolean thrown = false;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            System.assertEquals(0, CandidateSubmissionReviewController.getSubmissionDocuments(null).size());
            try {
                CandidateSubmissionReviewController.getSubmissionStageStatus(null);
            } catch (AuraHandledException e) {
                thrown = true;
            }
            Test.stopTest();
        }
        System.assert(thrown, 'A null submission Id must be rejected');
    }

    @isTest
    static void testSearchUsersByName() {
        User rsp = RspTestUsers.rspUser();
        System.runAs(rsp) {
            Test.startTest();
            List<Map<String, String>> found = CandidateSubmissionReviewController.searchContacts('Rsp TestUser');
            Test.stopTest();
            Boolean containsSelf = false;
            for (Map<String, String> row : found) {
                if (row.get('Id') == String.valueOf(rsp.Id)) containsSelf = true;
            }
            System.assert(containsSelf, 'Active users should be found by name');
        }
    }
}
