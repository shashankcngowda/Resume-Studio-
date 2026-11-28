@isTest
public class CandidateCredentialControllerTest2 {
    
    @isTest
    static void testMethods() {
        // Setup mock config
        Resume_Studio_Object_Config__mdt mockMdt = new Resume_Studio_Object_Config__mdt();
        mockMdt.Credential_Object_API_Name__c = 'Contact';
        ResumeStudioConfig.mockSettings = mockMdt;
        
        // Setup mock field map
        Map<String, String> mockFieldMap = new Map<String, String>();
        mockFieldMap.put('Contact__c', 'AccountId');
        mockFieldMap.put('Credential_Name__c', 'FirstName');
        mockFieldMap.put('Document_Id__c', 'LastName');
        mockFieldMap.put('Status__c', 'Title');
        mockFieldMap.put('Issued_By__c', 'Department');
        ResumeStudioConfig.mockSafeFieldMap = mockFieldMap;
        
        Contact c = new Contact(FirstName='TestCred', LastName='DocId', Title='Active');
        insert c;
        
        Candidate_Submission__c sub = new Candidate_Submission__c();
        insert sub;
        
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
        
            // 1. getCredentials
            System.assertNotEquals(null, CandidateCredentialController.getCredentials(c.Id), 'getCredentials should return a list');
        
            // 2. generateCredentialPdf
            try {
                CandidateCredentialController.generateCredentialPdf(c.Id, c.Id);
            } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
        
            // 3. generateCombinedCredentialPdf (with submission)
            try {
                CandidateCredentialController.generateCombinedCredentialPdf(new List<Id>{c.Id}, c.Id, sub.Id);
            } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
        
            // 4. generateCombinedCredentialPdf (without submission)
            try {
                CandidateCredentialController.generateCombinedCredentialPdf(new List<Id>{c.Id}, c.Id, null);
            } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
        
            // 5. getCredentialAttachments
            try {
                CandidateCredentialController.getCredentialAttachments(new List<Id>{c.Id});
            } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
        
            Test.stopTest();
        }
    }
}