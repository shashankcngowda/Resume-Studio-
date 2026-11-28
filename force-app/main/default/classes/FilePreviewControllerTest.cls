@isTest
public class FilePreviewControllerTest {

    @isTest
    static void testWithValidContentVersion() {
        System.runAs(RspTestUsers.rspUser()) {
            ContentVersion cv = new ContentVersion(
                Title = 'TestPDF',
                PathOnClient = 'TestPDF.pdf',
                VersionData = Blob.valueOf('%PDF-1.4 test'),
                IsMajorVersion = true
            );
            insert cv;
            cv = [SELECT Id FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE];

            PageReference pr = Page.FilePreview;
            pr.getParameters().put('vid', cv.Id);
            Test.setCurrentPage(pr);

            Test.startTest();
            FilePreviewController ctrl = new FilePreviewController();
            Test.stopTest();

            System.assertEquals(true, ctrl.hasContent, 'Should have content');
            System.assertEquals('application/pdf', ctrl.mimeType, 'Should be PDF mime type');
            System.assertNotEquals(null, ctrl.base64Data, 'Base64 should not be null');
        }
    }

    @isTest
    static void testWithNoVid() {
        System.runAs(RspTestUsers.rspUser()) {
            PageReference pr = Page.FilePreview;
            Test.setCurrentPage(pr);

            Test.startTest();
            FilePreviewController ctrl = new FilePreviewController();
            Test.stopTest();

            System.assertEquals(false, ctrl.hasContent, 'Should not have content');
            System.assertEquals('text/html', ctrl.mimeType);
        }
    }

    @isTest
    static void testWithInvalidVid() {
        System.runAs(RspTestUsers.rspUser()) {
            PageReference pr = Page.FilePreview;
            pr.getParameters().put('vid', 'invalidId');
            Test.setCurrentPage(pr);

            Test.startTest();
            FilePreviewController ctrl = new FilePreviewController();
            Test.stopTest();

            System.assertEquals(false, ctrl.hasContent, 'Should not have content for invalid id');
        }
    }
}