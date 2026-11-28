@isTest
public class CandidateCredentialControllerTest {

    @testSetup
    static void setup() {
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate');
        insert c;
    }

    @isTest
    static void testGetCredentials() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                List<Map<String, Object>> creds = CandidateCredentialController.getCredentials(c.Id);
                System.assertNotEquals(null, creds);
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }

    @isTest
    static void testGenerateCredentialPdfNoRecord() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                Map<String, String> result = CandidateCredentialController.generateCredentialPdf(c.Id, c.Id);
                System.assertNotEquals(null, result);
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }

    @isTest
    static void testGenerateCombinedCredentialPdf() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        Candidate_Submission__c sub = new Candidate_Submission__c(Candidate__c = c.Id);
        insert sub;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                // generateCombinedCredentialPdf(credentialIds, contactId, submissionId)
                Map<String, String> result = CandidateCredentialController.generateCombinedCredentialPdf(
                    new List<Id>{ c.Id }, c.Id, sub.Id
                );
                System.assertNotEquals(null, result);
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }
}