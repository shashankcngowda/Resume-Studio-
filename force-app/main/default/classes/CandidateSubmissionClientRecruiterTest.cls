@isTest
public class CandidateSubmissionClientRecruiterTest {

    @testSetup
    static void setup() {
        Account acc = new Account(Name = 'Client Recruiter Test Account');
        insert acc;

        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate', AccountId = acc.Id);
        insert c;

        Candidate_Submission__c sub = new Candidate_Submission__c(
            Candidate__c = c.Id,
            Account__c = acc.Id,
            Approval_Status__c = 'Draft'
        );
        insert sub;
    }

    // Account stands in for the Job Applicant object; Account.OwnerId stands in for the Client Recruiter (User) lookup
    private static void mockJobApplicantAsAccount(String clientRecruiterField, String recruiterField) {
        Resume_Studio_Object_Config__mdt settings = new Resume_Studio_Object_Config__mdt();
        settings.Job_Applicant_Object_API_Name__c = 'Account';
        settings.Job_App_Client_Recruiter_Field__c = clientRecruiterField;
        settings.Job_App_Recruiter_Field__c = recruiterField;
        ResumeStudioConfig.mockSettings = settings;
    }

    @isTest
    static void testConfigGettersUseConfiguredFields() {
        mockJobApplicantAsAccount('OwnerId', 'OwnerId');
        Test.startTest();
        System.assertEquals('OwnerId', ResumeStudioConfig.getJobApplicantClientRecruiterField());
        System.assertEquals('OwnerId', ResumeStudioConfig.getJobApplicantRecruiterField());
        Test.stopTest();
    }

    @isTest
    static void testConfigGettersFallbackWhenBlank() {
        mockJobApplicantAsAccount(null, null);
        Test.startTest();
        // Account has no Client_Recruiter__c / Recruiter__c, so defaults apply
        System.assertEquals('Client_Recruiter__c', ResumeStudioConfig.getJobApplicantClientRecruiterField());
        System.assertEquals(null, ResumeStudioConfig.getJobApplicantRecruiterField());
        Test.stopTest();
    }

    @isTest
    static void testSendEmailUpdatesStatusToClientRecruiter() {
        Candidate_Submission__c sub = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];

        User rspUser = RspTestUsers.rspUser();
        Test.startTest();
        Map<String, Object> res;
        System.runAs(rspUser) {
            res = CandidateSubmissionReviewController.sendEmailAndUpdateStatus(
                sub.Id, CandidateSubmissionReviewController.STATUS_CLIENT_RECRUITER, 'Comments',
                'recruiter@example.com', '', '', 'Test Subject', '<p>Test Body</p>'
            );
        }
        Test.stopTest();

        System.assertEquals(true, res.get('success'));
        Candidate_Submission__c updated = [SELECT Approval_Status__c FROM Candidate_Submission__c WHERE Id = :sub.Id WITH SYSTEM_MODE];
        System.assertEquals('Submitted to Client Recruiter', updated.Approval_Status__c);
        System.assertEquals(0, [SELECT COUNT() FROM Task WHERE Subject LIKE 'Candidate Submitted:%' WITH SYSTEM_MODE],
            'No Client Recruiter follow-up Task is created');
        System.assertEquals(1, [SELECT COUNT() FROM EmailMessage WHERE RelatedToId = :sub.Id WITH SYSTEM_MODE],
            'The email is recorded on the submission before it is sent');
    }
}
