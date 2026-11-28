@isTest
private class RspAttachmentServiceTest {

    @isTest
    static void serviceIsDeprecated() {
        Assert.isTrue(RspAttachmentService.isDeprecated(), 'Files are saved by RspFileService');
    }
}
