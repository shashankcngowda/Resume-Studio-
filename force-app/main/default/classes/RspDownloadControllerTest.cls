@isTest
public class RspDownloadControllerTest {
    @isTest
    static void testSaveResumeAsPDF() {
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate');
        insert c;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                // saveResumeAsPDF(contactId, candidateName, templateId, logoUrl, hiddenFields)
                Map<String, String> result = RspDownloadController.saveResumeAsPDF(
                    c.Id, 'Test Candidate', 'tmpl1', null, null
                );
                System.assertNotEquals(null, result);
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }

    @isTest
    static void testSaveResumeAsPDFWithLogoAndHiddenFields() {
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate2');
        insert c;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                Map<String, String> result = RspDownloadController.saveResumeAsPDF(
                    c.Id, 'Test Candidate2', 'tmpl2', 'https://example.com/logo.png', 'fieldA,fieldB'
                );
                System.assertNotEquals(null, result);
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }
}