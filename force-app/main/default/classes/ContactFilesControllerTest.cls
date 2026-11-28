@isTest
public class ContactFilesControllerTest {
    
    @testSetup
    static void setupTestData() {
        // Create Contact
        Contact c = new Contact(LastName = 'TestContact');
        insert c;
        
        // Create Opportunity linked to Contact
        Opportunity opp = new Opportunity(Name = 'TestOpp', StageName = 'Prospecting', CloseDate = Date.today());
        insert opp;
        
        OpportunityContactRole ocr = new OpportunityContactRole(ContactId = c.Id, OpportunityId = opp.Id, Role = 'Decision Maker');
        insert ocr;
        
        // Create Case linked to Contact
        Case cs = new Case(Subject = 'TestCase', ContactId = c.Id);
        insert cs;
        
        // Create ContentVersion (File) for Contact
        ContentVersion cv1 = new ContentVersion(
            Title = 'Test Document 1',
            PathOnClient = 'TestDocument1.pdf',
            VersionData = Blob.valueOf('Test Content 1'),
            IsMajorVersion = true
        );
        insert cv1;
        
        ContentDocumentLink cdl1 = new ContentDocumentLink(
            LinkedEntityId = c.Id,
            ContentDocumentId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv1.Id WITH USER_MODE].ContentDocumentId,
            ShareType = 'V'
        );
        insert cdl1;
    }

    @isTest
    static void testGetRelatedFiles() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact testContact = [SELECT Id FROM Contact WHERE LastName = 'TestContact' WITH USER_MODE LIMIT 1];
        
            Test.startTest();
            // Pass "Opportunity, Case, Credential__c" as the configured list
            List<ContactFilesController.GroupWrapper> groups = ContactFilesController.getRelatedFiles(testContact.Id, 'Opportunity, Case');
            Test.stopTest();
        
            System.assertNotEquals(0, groups.size(), 'Should find related groups');
        
            Boolean foundContactGroup = false;
            for (ContactFilesController.GroupWrapper gw : groups) {
                if (gw.groupName == 'Contact') {
                    foundContactGroup = true;
                    System.assertNotEquals(0, gw.records.size(), 'Should have records in group');
                    System.assertEquals(1, gw.records[0].files.size(), 'Should have files in record');
                    System.assertEquals('Test Document 1', gw.records[0].files[0].title, 'File title should match');
                }
            }
            System.assert(foundContactGroup, 'Should find Contact group');
        }
    }

    @isTest
    static void testGetFileBase64() {
        // Looked up as the file owner (a Title search only returns the caller's own / library files);
        // the RSP user reaches the file through the Contact it is linked to.
        ContentVersion testCv = [SELECT Id, VersionData FROM ContentVersion WHERE Title = 'Test Document 1' WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            String base64Data = ContactFilesController.getFileBase64(testCv.Id);
            Test.stopTest();
        
            System.assertNotEquals(null, base64Data, 'Base64 string should not be null');
            System.assertEquals(EncodingUtil.base64Encode(testCv.VersionData), base64Data, 'Base64 data should match');
        }
    }
}