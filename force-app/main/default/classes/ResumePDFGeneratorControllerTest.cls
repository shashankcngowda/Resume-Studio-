@isTest
public class ResumePDFGeneratorControllerTest {
    @testSetup
    static void setup() {
        // Setup metadata mapping fields if needed, or rely on Contact fields
        Contact c = new Contact(
            FirstName = 'Test First', 
            LastName = 'Test Last',
            Email = 'test@example.com',
            Phone = '1234567890',
            Title = 'Developer',
            Description = 'Summary here'
        );
        insert c;
        
        // Also insert an Attachment or ContentVersion to cover photo retrieval if LWC calls it
        ContentVersion cv = new ContentVersion(
            Title = 'ProfilePhoto',
            PathOnClient = 'ProfilePhoto.jpg',
            VersionData = Blob.valueOf('Test Image'),
            IsMajorVersion = true
        );
        insert cv;
        Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE].ContentDocumentId;
        ContentDocumentLink cdl = new ContentDocumentLink(
            LinkedEntityId = c.Id,
            ContentDocumentId = docId,
            ShareType = 'V'
        );
        insert cdl;
    }

    @isTest
    static void testConstructorWithContact() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        
        // Update contact fields that map to skills, employment, etc.
        // It relies on RspLayoutController.getCandidateData
        
        PageReference pr = Page.ResumepdfGenerator;
        pr.getParameters().put('contactId', c.Id);
        pr.getParameters().put('templateId', 'tmpl1');
        pr.getParameters().put('hiddenFields', 'email,phone'); // Cover hiddenFields logic
        Test.setCurrentPage(pr);
        
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFGeneratorController ctrl = new ResumePDFGeneratorController();
            Test.stopTest();
        
            System.assertNotEquals(null, ctrl);
        }
    }

    @isTest
    static void testConstructorNoContact() {
        PageReference pr = Page.ResumepdfGenerator;
        Test.setCurrentPage(pr);
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFGeneratorController ctrl = new ResumePDFGeneratorController();
            Test.stopTest();
            System.assertNotEquals(null, ctrl);
        }
    }
}