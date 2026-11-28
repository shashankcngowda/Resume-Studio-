@isTest
public class SubmissionTemplateControllerTest {
    @isTest
    static void testGetAllStageConfigs() {
        List<SubmissionTemplateController.ConfigWrapper> configs;
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            configs = SubmissionTemplateController.getAllStageConfigs();
        }
        Test.stopTest();
        System.assertNotEquals(null, configs);
    }

    @isTest
    static void testGetSubmissionTemplate() {
        Account a = new Account(Name = 'Test Account');
        insert a;
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            SubmissionTemplateController.JobTemplateResult result = SubmissionTemplateController.getSubmissionTemplate(a.Id);
            System.assertNotEquals(null, result);
        }
        Test.stopTest();
    }

    @isTest
    static void testSaveSubmissionTemplate() {
        Account a = new Account(Name = 'Test Account');
        insert a;
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            SubmissionTemplateController.saveSubmissionTemplate(a.Id, '[]', 'Test Template', 'Separate');
        }
        Test.stopTest();
        List<Candidate_Submission__c> saved = [
            SELECT Template_Name__c, Default_Attachment_Mode__c FROM Candidate_Submission__c
            WHERE RecordType.DeveloperName = 'Submission_Template' WITH SYSTEM_MODE
        ];
        System.assertEquals(1, saved.size(), 'A submission template should have been saved');
        System.assertEquals('Test Template', saved[0].Template_Name__c);
    }
}
