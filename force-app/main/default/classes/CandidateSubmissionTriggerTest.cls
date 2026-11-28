@isTest
private class CandidateSubmissionTriggerTest {

    @isTest
    static void testInsertAndUpdateThroughTrigger() {
        Contact c = new Contact(FirstName = 'Alan', LastName = 'Turing');
        insert c;

        List<Candidate_Submission__c> subs = new List<Candidate_Submission__c>();
        for (Integer i = 0; i < 50; i++) {
            subs.add(new Candidate_Submission__c(Candidate__c = c.Id));
        }

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            insert subs;
            // Non-template submissions keep their name on update (only templates are renamed)
            for (Candidate_Submission__c s : subs) {
                s.Template_Name__c = 'Ignored';
            }
            update subs;
            Test.stopTest();
        }

        for (Candidate_Submission__c s : [SELECT Name FROM Candidate_Submission__c WHERE Id IN :subs WITH USER_MODE]) {
            System.assertEquals('Alan Turing - Submission', s.Name);
        }
    }
}
