@isTest
public class ResumeStudioConfigTest2 {
    
    @isTest
    static void testAllMethods() {
        System.runAs(RspTestUsers.rspUser()) {
            // We cannot insert custom metadata in Apex, so we test the default fallback behavior
            // which returns empty or default strings.
        
            // 1. Settings
            Resume_Studio_Object_Config__mdt settings = ResumeStudioConfig.getSettings();
            System.assertNotEquals(null, settings);
        
            // 2. Object names
            ResumeStudioConfig.getJobObjectName();
            ResumeStudioConfig.getJobApplicantObjectName();
            ResumeStudioConfig.getJobApplicantLookupName();
            ResumeStudioConfig.getJobApplicantAccountManagerField();
            ResumeStudioConfig.getDepartmentObjectName();
            ResumeStudioConfig.getCandidateReferenceObjectName();
            ResumeStudioConfig.getCredentialObjectName();
        
            // 3. Object available
            ResumeStudioConfig.isObjectAvailable('Account');
            ResumeStudioConfig.isObjectAvailable('InvalidObjectXYZ');
        
            // 4. Safe fields mapping
            List<String> fields = new List<String>{'Name', 'Id', 'InvalidField'};
            ResumeStudioConfig.getSafeFields('Account', fields);
            ResumeStudioConfig.getSafeField('Account', 'Name');
            ResumeStudioConfig.getSafeField('InvalidObjectXYZ', 'Name');
        
            // Test namespace fallback internally
            ResumeStudioConfig.getSafeFields('Account', new List<String>{'avtrrt__Name', 'RSPB__Name'});
        
            // 5. Account lookup
            ResumeStudioConfig.getJobAccountLookup();
        
            // Let's also mock the settings just to hit the mocked branches
            Resume_Studio_Object_Config__mdt mockSettings = new Resume_Studio_Object_Config__mdt();
            mockSettings.Job_Object_API_Name__c = 'Contact';
            mockSettings.Job_Account_Lookup_API_Name__c = 'AccountId';
            ResumeStudioConfig.mockSettings = mockSettings;
        
            ResumeStudioConfig.getJobObjectName();
            ResumeStudioConfig.getJobAccountLookup();
        
            Map<String, String> mockMap = new Map<String, String>{'Name' => 'FirstName'};
            ResumeStudioConfig.mockSafeFieldMap = mockMap;
            ResumeStudioConfig.getSafeField('Contact', 'Name');
        }
    }
}