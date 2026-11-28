@isTest
public class AccountSubmissionTemplateControllerTest2 {

    @testSetup
    static void setup() {
        Account acc = new Account(Name = 'Test Account');
        insert acc;
    }

    @isTest
    static void testSaveAccountTemplate() {
        Account acc = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];

        String jsonStages = '[{"stageKey":"Resume","isRequired":true,"requireUpload":true,"sequence":1}]';

        AccountSubmissionTemplateController.AccountTemplateResult res;
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            AccountSubmissionTemplateController.saveAccountTemplate(acc.Id, jsonStages, 'Custom Template', 'Permanent', 'Separate');
            res = AccountSubmissionTemplateController.getAccountTemplate(acc.Id);
            AccountSubmissionTemplateController.deleteAccountTemplate(acc.Id, 'Permanent');
        }
        Test.stopTest();

        System.assertNotEquals(null, res);
    }
}
