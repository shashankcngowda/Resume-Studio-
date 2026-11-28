@isTest
public class ContactNotesAttachmentsDeleterTest {

    @testSetup
    static void setup() {
        Contact c = new Contact(FirstName = 'Test', LastName = 'Contact');
        insert c;
        Note n = new Note(ParentId = c.Id, Title = 'Test Note', Body = 'Body text');
        insert n;
        Attachment a = new Attachment(
            ParentId = c.Id,
            Name = 'Test Attachment',
            Body = Blob.valueOf('test content'),
            ContentType = 'text/plain'
        );
        insert a;
    }

    @isTest
    static void testGetContactNotesAttachmentsCount() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, Integer> counts = ContactNotesAttachmentsDeleter.getContactNotesAttachmentsCount();
            Test.stopTest();
            System.assertNotEquals(null, counts, 'Counts should not be null');
            System.assert(counts.containsKey('Notes'), 'Should have Notes key');
            System.assert(counts.containsKey('Attachments'), 'Should have Attachments key');
            System.assert(counts.get('Notes') >= 1, 'Should have at least 1 note');
        }
    }

    @isTest
    static void testDeleteAllNotes() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Id jobId = ContactNotesAttachmentsDeleter.deleteAllNotes();
            Test.stopTest();
            System.assertNotEquals(null, jobId, 'Job Id should not be null');
        }
    }

    @isTest
    static void testDeleteAllNotesWithBatchSize() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Id jobId = ContactNotesAttachmentsDeleter.deleteAllNotes(50);
            Test.stopTest();
            System.assertNotEquals(null, jobId);
        }
    }

    @isTest
    static void testDeleteAllAttachments() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Id jobId = ContactNotesAttachmentsDeleter.deleteAllAttachments();
            Test.stopTest();
            System.assertNotEquals(null, jobId);
        }
    }

    @isTest
    static void testDeleteAllFiles() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Id jobId = ContactNotesAttachmentsDeleter.deleteAllFiles();
            Test.stopTest();
            System.assertNotEquals(null, jobId);
        }
    }

    @isTest
    static void testDeleteAllNotesAttachmentsAndFiles() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, Id> jobIds = ContactNotesAttachmentsDeleter.deleteAllNotesAttachmentsAndFiles();
            Test.stopTest();
            System.assertNotEquals(null, jobIds, 'Job IDs map should not be null');
            System.assert(jobIds.containsKey('Notes'));
            System.assert(jobIds.containsKey('Attachments'));
            System.assert(jobIds.containsKey('Files'));
        }
    }

    @isTest
    static void testGetBatchJobStatus() {
        System.runAs(RspTestUsers.rspUser()) {
            Id jobId = ContactNotesAttachmentsDeleter.deleteAllNotes();
            Test.startTest();
            AsyncApexJob job = ContactNotesAttachmentsDeleter.getBatchJobStatus(jobId);
            Test.stopTest();
            System.assertNotEquals(null, job, 'Job should not be null');
            System.assertNotEquals(null, job.Status);
        }
    }
}