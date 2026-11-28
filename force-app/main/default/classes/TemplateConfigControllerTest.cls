@isTest
public class TemplateConfigControllerTest {

    @isTest
    static void testGetResumeStudioConfig() {
        Map<String, Object> config;
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            config = TemplateConfigController.getResumeStudioConfig();
        }
        Test.stopTest();
        System.assertNotEquals(null, config, 'Config should not be null');
        System.assert(config.containsKey('categories'), 'Should have categories key');
        System.assert(config.containsKey('templates'), 'Should have templates key');
    }

    @isTest
    static void testGetJobTemplates() {
        List<Map<String, String>> templates;
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            templates = TemplateConfigController.getJobTemplates();
        }
        Test.stopTest();
        System.assertNotEquals(null, templates, 'Job templates should not be null');
    }
}
