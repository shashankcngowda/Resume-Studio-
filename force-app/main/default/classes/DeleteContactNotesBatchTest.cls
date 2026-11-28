@isTest
private class DeleteContactNotesBatchTest {
    
    @testSetup
    static void setupTestData() {
        // Create test Contacts
        List<Contact> contacts = new List<Contact>();
        for (Integer i = 0; i < 5; i++) {
            contacts.add(new Contact(
                FirstName = 'Test',
                LastName = 'Contact ' + i,
                Email = 'test' + i + '@example.com'
            ));
        }
        insert contacts;
        
        // Create Notes for each Contact
        List<Note> notes = new List<Note>();
        for (Contact c : contacts) {
            notes.add(new Note(
                ParentId = c.Id,
                Title = 'Test Note for ' + c.LastName,
                Body = 'This is a test note'
            ));
        }
        insert notes;
        
        // Create Attachments for each Contact
        List<Attachment> attachments = new List<Attachment>();
        for (Contact c : contacts) {
            attachments.add(new Attachment(
                ParentId = c.Id,
                Name = 'Test Attachment for ' + c.LastName,
                Body = Blob.valueOf('Test attachment content'),
                ContentType = 'text/plain'
            ));
        }
        insert attachments;
    }
    
    @isTest
    static void testDeleteNotes() {
        System.runAs(RspTestUsers.rspUser()) {
            // Verify Notes exist before deletion
            Integer noteCountBefore = [SELECT COUNT() FROM Note WITH USER_MODE];
            System.assert(noteCountBefore > 0, 'Notes should exist before deletion');
        
            Test.startTest();
            // Execute batch to delete Notes
            DeleteContactNotesBatch batch = new DeleteContactNotesBatch('Note');
            Database.executeBatch(batch, 200);
            Test.stopTest();
        
            // Verify Notes are deleted
            Integer noteCountAfter = [SELECT COUNT() FROM Note WITH USER_MODE];
            System.assertEquals(0, noteCountAfter, 'All Notes should be deleted');
        }
    }
    
    @isTest
    static void testDeleteAttachments() {
        System.runAs(RspTestUsers.rspUser()) {
            // Verify Attachments exist before deletion
            Integer attachmentCountBefore = [SELECT COUNT() FROM Attachment WITH USER_MODE];
            System.assert(attachmentCountBefore > 0, 'Attachments should exist before deletion');
        
            Test.startTest();
            // Execute batch to delete Attachments
            DeleteContactNotesBatch batch = new DeleteContactNotesBatch('Attachment');
            Database.executeBatch(batch, 200);
            Test.stopTest();
        
            // Verify Attachments are deleted
            Integer attachmentCountAfter = [SELECT COUNT() FROM Attachment WITH USER_MODE];
            System.assertEquals(0, attachmentCountAfter, 'All Attachments should be deleted');
        }
    }
    
    @isTest
    static void testDeleteContentDocuments() {
        System.runAs(RspTestUsers.rspUser()) {
            // Create test ContentVersion (Salesforce Files)
            List<Contact> contacts = [SELECT Id FROM Contact WITH USER_MODE LIMIT 5];
        
            List<ContentVersion> contentVersions = new List<ContentVersion>();
            for (Contact c : contacts) {
                contentVersions.add(new ContentVersion(
                    Title = 'Test File for ' + c.Id,
                    PathOnClient = 'TestFile.txt',
                    VersionData = Blob.valueOf('Test file content'),
                    IsMajorVersion = true
                ));
            }
            insert contentVersions;
        
            // Link ContentDocuments to Contacts
            List<ContentDocument> contentDocs = [SELECT Id FROM ContentDocument WHERE Id IN 
                (SELECT ContentDocumentId FROM ContentVersion WHERE Id IN :contentVersions) WITH USER_MODE];
        
            List<ContentDocumentLink> links = new List<ContentDocumentLink>();
            Integer index = 0;
            for (Contact c : contacts) {
                if (index < contentDocs.size()) {
                    links.add(new ContentDocumentLink(
                        ContentDocumentId = contentDocs[index].Id,
                        LinkedEntityId = c.Id,
                        ShareType = 'V'
                    ));
                    index++;
                }
            }
            insert links;
        
            // Verify ContentDocumentLinks exist before deletion
            Integer linkCountBefore = [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId IN (SELECT Id FROM Contact) WITH USER_MODE];
            System.assert(linkCountBefore > 0, 'ContentDocumentLinks should exist before deletion');
        
            Test.startTest();
            // Execute batch to delete ContentDocuments
            DeleteContactNotesBatch batch = new DeleteContactNotesBatch('ContentDocumentLink');
            Database.executeBatch(batch, 200);
            Test.stopTest();
        
            // Verify ContentDocuments are deleted
            Integer linkCountAfter = [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId IN (SELECT Id FROM Contact) WITH USER_MODE];
            System.assertEquals(0, linkCountAfter, 'All ContentDocumentLinks should be deleted');
        }
    }
    
    @isTest
    static void testInvalidObjectType() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                DeleteContactNotesBatch batch = new DeleteContactNotesBatch('InvalidType');
                Database.executeBatch(batch, 200);
                System.assert(false, 'Should have thrown an exception for invalid object type');
            } catch (Exception e) {
                System.assert(e.getMessage().contains('Invalid objectType'), 'Should throw IllegalArgumentException');
            }
            Test.stopTest();
        }
    }
}