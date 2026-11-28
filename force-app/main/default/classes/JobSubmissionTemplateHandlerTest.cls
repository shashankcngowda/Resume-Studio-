@isTest private class JobSubmissionTemplateHandlerTest {
    @isTest static void test1() {
        JobSubmissionTemplateHandler handler;
        System.runAs(RspTestUsers.rspUser()) {
            handler = new JobSubmissionTemplateHandler();
        }
        System.assertNotEquals(null, handler, 'Handler should be constructible');
    }
}
