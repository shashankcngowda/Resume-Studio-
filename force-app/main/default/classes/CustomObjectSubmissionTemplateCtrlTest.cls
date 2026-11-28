@isTest
public class CustomObjectSubmissionTemplateCtrlTest {

    @testSetup
    static void setup() {
        Account a = new Account(Name = 'Test Custom Object');
        insert a;
    }

    private static void setupMockConfig() {
        Resume_Studio_Object_Config__mdt mockConfig = new Resume_Studio_Object_Config__mdt();
        mockConfig.Submission_Hierarchy_Object__c = 'Account';
        mockConfig.Submission_Hierarchy_Parent_Field__c = 'ParentId';
        mockConfig.Submission_Template_Field__c = 'Submission_Template__c';
        mockConfig.Temp_Submission_Template_Field__c = 'Temporary_Submission_Template__c';
        ResumeStudioConfig.mockSettings = mockConfig;
    }

    @isTest
    static void testGetJobTypeMappings() {
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            Map<String, String> mappings = CustomObjectSubmissionTemplateCtrl.getJobTypeMappings();
            System.assertNotEquals(null, mappings, 'Job type mappings should not be null');
            System.assert(mappings.containsKey('permanent'), 'Should contain permanent mapping');
            System.assert(mappings.containsKey('temporary'), 'Should contain temporary mapping');
        }
        Test.stopTest();
    }

    @isTest
    static void testGetAllStageConfigs() {
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            List<CustomObjectSubmissionTemplateCtrl.ConfigWrapper> configs =
                CustomObjectSubmissionTemplateCtrl.getAllStageConfigs();
            System.assertNotEquals(null, configs, 'Config list should not be null');
        }
        Test.stopTest();
    }

    @isTest
    static void testGetCustomObjectTemplate() {
        setupMockConfig();
        Account a = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            CustomObjectSubmissionTemplateCtrl.CustomObjectTemplateResult result =
                CustomObjectSubmissionTemplateCtrl.getCustomObjectTemplate(a.Id);
            System.assertNotEquals(null, result, 'Result should not be null');
            System.assertNotEquals(null, result.permanentStages, 'Permanent Stages should not be null');
        }
        Test.stopTest();
    }

    @isTest
    static void testGetCustomObjectTemplateInherited() {
        setupMockConfig();
        Account parent = new Account(Name = 'Test Custom Parent');
        insert parent;

        Account a = [SELECT Id FROM Account WHERE Name = 'Test Custom Object' WITH USER_MODE LIMIT 1];
        a.ParentId = parent.Id;
        update a;

        String stagesJson = '[{"stageKey":"Review","stageIndex":1,"isRequired":false,"isActive":true}]';
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            CustomObjectSubmissionTemplateCtrl.saveCustomObjectTemplate(parent.Id, stagesJson, 'Parent Template', 'Permanent', 'Separate');

            CustomObjectSubmissionTemplateCtrl.CustomObjectTemplateResult result =
                CustomObjectSubmissionTemplateCtrl.getCustomObjectTemplate(a.Id);
            System.assertNotEquals(null, result, 'Result should not be null');
            System.assertEquals(true, result.permanentIsInherited, 'Should be inherited');
            System.assertEquals(true, result.permanentHasParentTemplate, 'Should have parent template');
        }
        Test.stopTest();
    }

    @isTest
    static void testGetCustomObjectTemplateNullId() {
        setupMockConfig();
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            try {
                CustomObjectSubmissionTemplateCtrl.getCustomObjectTemplate(null);
                System.assert(false, 'Should throw for null ID');
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
        }
        Test.stopTest();
    }

    @isTest
    static void testSaveCustomObjectTemplate() {
        setupMockConfig();
        Account a = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        String stagesJson = '[{"stageKey":"Review","stageIndex":1,"isRequired":false,"isActive":true}]';
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            CustomObjectSubmissionTemplateCtrl.saveCustomObjectTemplate(a.Id, stagesJson, 'Test Template', 'Permanent', 'Separate');
            CustomObjectSubmissionTemplateCtrl.CustomObjectTemplateResult result =
                CustomObjectSubmissionTemplateCtrl.getCustomObjectTemplate(a.Id);
            System.assertEquals('Test Template', result.permanentTemplateName);
        }
        Test.stopTest();
    }

    @isTest
    static void testDeleteCustomObjectTemplate() {
        setupMockConfig();
        Account a = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            CustomObjectSubmissionTemplateCtrl.deleteCustomObjectTemplate(a.Id, 'Permanent');
        }
        Test.stopTest();
        Account updated = [SELECT Submission_Template__c FROM Account WHERE Id = :a.Id WITH SYSTEM_MODE];
        System.assertEquals(null, updated.Submission_Template__c, 'Lookup should be null after delete');
    }
}
