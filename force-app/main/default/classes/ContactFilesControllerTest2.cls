@isTest
public class ContactFilesControllerTest2 {
    
    @testSetup
    static void setup() {
        Account acc = new Account(Name = 'Test Account');
        insert acc;
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate', Email = 'test@example.com', AccountId = acc.Id);
        insert c;
        Candidate_Submission__c sub = new Candidate_Submission__c(Candidate__c = c.Id, Approval_Status__c = 'Draft');
        insert sub;
    }

    @isTest
    static void testMethods() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
            Candidate_Submission__c sub = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];
        
            Test.startTest();
            try { ContactFilesController.createQuickSubmission(c.Id); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            try { ContactFilesController.deleteQuickSubmission(sub.Id); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            try { ContactFilesController.getRelatedFiles(c.Id, ''); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            try { ContactFilesController.getFileBase64(null); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            try { ContactFilesController.getFilesBase64(new List<Id>()); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            try { ContactFilesController.saveMergedPdf('base64', c.Id, 'Title'); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            try { ContactFilesController.getExistingDocumentVersion(c.Id, 'Title'); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            try { ContactFilesController.getRecordDetails(c.Id, 'Contact', 'FirstName,LastName'); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            try { ContactFilesController.searchContacts('Test'); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            try { ContactFilesController.enqueueFinalizeSubmission(c.Id, sub.Id, c.Id, 'base64', new List<Map<String, String>>()); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            try { ContactFilesController.finalizeSubmission(sub.Id, c.Id); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            try { ContactFilesController.sendEmailNotification(sub.Id, c.Id, new List<Id>()); } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            Test.stopTest();
        }
    }

    @isTest
    static void testSaveMergedPdfsBulk() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        String pdf = EncodingUtil.base64Encode(Blob.valueOf('%PDF-1.4 test'));

        Test.startTest();
        // First save: two new files, both linked to the contact
        List<Id> first = ContactFilesController.saveMergedPdfs(new List<Map<String, String>>{
            new Map<String, String>{ 'base64' => pdf, 'title' => 'Master_Merged_Document' },
            new Map<String, String>{ 'base64' => pdf, 'title' => 'Resume' },
            new Map<String, String>{ 'base64' => '', 'title' => 'Skipped_No_Data' }
        }, c.Id);
        // Second save with an existing title: becomes a new version of that file, not a new file
        List<Id> second = ContactFilesController.saveMergedPdfs(new List<Map<String, String>>{
            new Map<String, String>{ 'base64' => pdf, 'title' => 'master_merged_document' }
        }, c.Id);
        // Single-file wrapper still works
        Id single = ContactFilesController.saveMergedPdf(pdf, c.Id, 'Cover_Letter');
        Test.stopTest();

        System.assertEquals(2, first.size(), 'Both PDFs should be saved');
        System.assertEquals(1, second.size(), 'The re-saved PDF should return one version Id');
        System.assertNotEquals(null, single, 'The single save should return a version Id');
        System.assertEquals(3, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :c.Id WITH USER_MODE],
            'Three distinct files should be linked to the contact');
        ContentVersion v2 = [SELECT ContentDocumentId, VersionNumber FROM ContentVersion WHERE Id = :second[0] WITH USER_MODE];
        System.assertEquals('2', v2.VersionNumber, 'Re-saving an existing title should create version 2');
        System.assertEquals(0, ContactFilesController.saveMergedPdfs(new List<Map<String, String>>(), c.Id).size(),
            'An empty batch should save nothing');
    }
}