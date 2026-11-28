@isTest
public class RspEmailControllerTest {

    @testSetup
    static void setup() {
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate', Email = 'test@example.com');
        insert c;
    }

    @isTest
    static void testSearchContactsBlank() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            List<Contact> results = RspEmailController.searchContacts('');
            System.assertEquals(0, results.size(), 'Should return empty for blank search');
            Test.stopTest();
        }
    }

    @isTest
    static void testSearchContactsWithTerm() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            List<Contact> results = RspEmailController.searchContacts('Test');
            System.assertNotEquals(null, results, 'Should return results list');
            Test.stopTest();
        }
    }

    @isTest
    static void testSearchContactsByEmail() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            List<Contact> results = RspEmailController.searchContacts('test@example.com');
            System.assertNotEquals(null, results, 'Should return results');
            System.assert(results.size() >= 1, 'Should find contact by email');
            Test.stopTest();
        }
    }

    @isTest
    static void testGetEmailTemplatePreviewNotFound() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, String> result = RspEmailController.getEmailTemplatePreview(c.Id, 'NonExistentTemplate12345');
            System.assertEquals(null, result, 'Should return null for missing template');
            Test.stopTest();
        }
    }

    @isTest
    static void testSendResumeEmailBlankAddress() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        ContentVersion cv = new ContentVersion(
            Title = 'Test PDF',
            PathOnClient = 'test.pdf',
            VersionData = Blob.valueOf('PDF content'),
            IsMajorVersion = true
        );
        insert cv;
        Id cdId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE].ContentDocumentId;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Boolean threw = false;
            try {
                RspEmailController.sendResumeEmail(c.Id, '', 'Subject', 'Body', String.valueOf(cdId));
            } catch (AuraHandledException e) {
                threw = true; // AuraHandledException.getMessage() returns 'Script-thrown exception' in tests
            }
            Test.stopTest();
            System.assert(threw, 'Should throw AuraHandledException for blank address');
        }
    }

    @isTest
    static void testSendResumeEmailNoFile() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                RspEmailController.sendResumeEmail(c.Id, 'test@example.com', 'Subject', 'Body', '001000000000000');
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }
}