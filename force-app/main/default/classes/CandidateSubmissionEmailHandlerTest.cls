@isTest
public class CandidateSubmissionEmailHandlerTest {
    @testSetup
    static void setup() {
        Contact am = new Contact(FirstName = 'Test', LastName = 'AccountManager', Email = 'am@example.com');
        insert am;
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate', Email = 'test@example.com');
        insert c;
        Account acc = new Account(Name = 'Test Account');
        insert acc;
        Candidate_Submission__c sub = new Candidate_Submission__c(
            Candidate__c = c.Id,
            Account_Manager__c = am.Id,
            Account__c = acc.Id
        );
        insert sub;

        ContentVersion cv = new ContentVersion(
            Title = 'Test Doc',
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
    }

    @isTest
    static void testSendEmailWithSubmissions() {
        List<Candidate_Submission__c> subs = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            CandidateSubmissionEmailHandler.sendEmail(subs);
            System.assertEquals(1, Limits.getEmailInvocations(), 'One notification batch should be sent to the Account Manager');
            Test.stopTest();
        }
    }

    @isTest
    static void testNoEmailWithoutAccountManager() {
        Candidate_Submission__c sub = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];
        sub.Account_Manager__c = null;
        update sub;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            CandidateSubmissionEmailHandler.sendEmail(new List<Candidate_Submission__c>{ sub });
            System.assertEquals(0, Limits.getEmailInvocations(), 'No Account Manager email means nothing is sent');
            Test.stopTest();
        }
    }

    @isTest
    static void testSendEmailEmpty() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            CandidateSubmissionEmailHandler.sendEmail(new List<Candidate_Submission__c>());
            System.assertEquals(0, Limits.getEmailInvocations());
            Test.stopTest();
        }
    }
}
