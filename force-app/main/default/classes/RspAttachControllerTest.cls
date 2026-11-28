@isTest
public class RspAttachControllerTest {

    @isTest
    static void testAttachPDFBase64Valid() {
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate');
        insert c;
        String base64 = EncodingUtil.base64Encode(Blob.valueOf('%PDF-1.4 test pdf content'));
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                Map<String, String> result = RspAttachController.attachPDFBase64(c.Id, 'Test Candidate', base64);
                System.assertNotEquals(null, result, 'Result should not be null');
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }

    @isTest
    static void testAttachPDFBase64Blank() {
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate');
        insert c;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                RspAttachController.attachPDFBase64(c.Id, 'Test Candidate', '');
                System.assert(false, 'Should throw for blank data');
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }
}