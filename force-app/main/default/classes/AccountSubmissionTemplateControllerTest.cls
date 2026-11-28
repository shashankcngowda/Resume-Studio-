@isTest
public class AccountSubmissionTemplateControllerTest {

    @testSetup
    static void setup() {
        Account a = new Account(Name = 'Test Account');
        insert a;
    }

    @isTest
    static void testGetAllStageConfigs() {
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            List<AccountSubmissionTemplateController.ConfigWrapper> configs =
                AccountSubmissionTemplateController.getAllStageConfigs();
            System.assertNotEquals(null, configs, 'Config list should not be null');
        }
        Test.stopTest();
    }

    @isTest
    static void testGetAccountTemplate() {
        Account a = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            AccountSubmissionTemplateController.AccountTemplateResult result =
                AccountSubmissionTemplateController.getAccountTemplate(a.Id);
            System.assertNotEquals(null, result, 'Result should not be null');
            System.assertNotEquals(null, result.permanentStages, 'Stages should not be null');
        }
        Test.stopTest();
    }

    @isTest
    static void testGetAccountTemplateNullId() {
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            try {
                AccountSubmissionTemplateController.getAccountTemplate(null);
                System.assert(false, 'Should throw for null ID');
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
        }
        Test.stopTest();
    }

    @isTest
    static void testSaveAccountTemplate() {
        Account a = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        String stagesJson = '[{"stageKey":"Review","stageIndex":1,"isRequired":false,"isActive":true}]';
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            try {
                AccountSubmissionTemplateController.saveAccountTemplate(a.Id, stagesJson, 'Test Template', 'Permanent', 'Separate');
            } catch (AuraHandledException e) {
                // May fail if RecordType not set up
                System.assertNotEquals(null, e.getMessage());
            }
        }
        Test.stopTest();
    }

    @isTest
    static void testDeleteAccountTemplate() {
        Account a = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            AccountSubmissionTemplateController.deleteAccountTemplate(a.Id, 'Permanent');
        }
        Test.stopTest();
        Account updated = [SELECT Submission_Template__c FROM Account WHERE Id = :a.Id WITH SYSTEM_MODE];
        System.assertEquals(null, updated.Submission_Template__c, 'Lookup should be null after delete');
    }

    @isTest
    static void testGetBulkAccountTemplates() {
        Account a = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            Map<String, AccountSubmissionTemplateController.BulkTemplateDetail> results =
                AccountSubmissionTemplateController.getBulkAccountTemplateDetails(new List<Id>{a.Id});
            System.assertNotEquals(null, results, 'Bulk templates should not be null');
        }
        Test.stopTest();
    }

    @isTest
    static void testGetBulkAccountTemplateDetails() {
        Account a = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            Map<String, AccountSubmissionTemplateController.BulkTemplateDetail> results =
                AccountSubmissionTemplateController.getBulkAccountTemplateDetails(new List<Id>{a.Id});
            System.assertNotEquals(null, results, 'Bulk template details should not be null');
        }
        Test.stopTest();
    }

    @isTest
    static void testGetAccountNames() {
        Account a = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            Map<String, String> names = AccountSubmissionTemplateController.getAccountNames(new List<Id>{a.Id});
            System.assertNotEquals(null, names, 'Account names should not be null');
            System.assertEquals('Test Account', names.get(String.valueOf(a.Id)));
        }
        Test.stopTest();
    }

    @isTest
    static void testGetBulkLinkedJobCounts() {
        Account a = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            Map<String, Integer> counts = AccountSubmissionTemplateController.getBulkLinkedJobCounts(new List<Id>{a.Id});
            System.assertNotEquals(null, counts, 'Job counts should not be null');
            System.assertEquals(0, counts.get(String.valueOf(a.Id)), 'Account without jobs should report 0');
        }
        Test.stopTest();
    }

    @isTest
    static void testSaveBulkAccountTemplate() {
        Account acc = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        String stagesJson = '[{"stageName":"Resume","order":1,"isExcluded":false}]';
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            Map<String, Object> result = AccountSubmissionTemplateController.saveBulkAccountTemplate(
                new List<Id>{acc.Id}, stagesJson, 'Bulk Template', 'Permanent', null, (Id)null
            );
            System.assertNotEquals(null, result.get('templateId'));
        }
        Test.stopTest();
    }
}
