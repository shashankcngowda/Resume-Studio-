@isTest
private class RspFileServiceTest {

    @testSetup
    static void setup() {
        Account a = new Account(Name = 'File Service Co');
        insert a;
        insert new Contact(LastName = 'FileCandidate', AccountId = a.Id);
    }

    private static Contact cand() {
        return [SELECT Id FROM Contact WHERE LastName = 'FileCandidate' WITH USER_MODE LIMIT 1];
    }

    private static Integer linkCount(Id docId, Id entityId) {
        return [SELECT COUNT() FROM ContentDocumentLink WHERE ContentDocumentId = :docId AND LinkedEntityId = :entityId WITH USER_MODE];
    }

    @isTest
    static void saveOnRecordCreatesAndReplacesFiles() {
        Contact c = cand();
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Id first = RspFileService.saveOnRecord(c.Id, 'Packet.pdf', Blob.valueOf('one'));
            Id second = RspFileService.saveOnRecord(c.Id, 'Packet.pdf', Blob.valueOf('two'));
            Id kept = RspFileService.saveOnRecord(c.Id, 'Other.pdf', Blob.valueOf('other'));
            Id copy = RspFileService.saveOnRecord(c.Id, 'Other.pdf', Blob.valueOf('copy'), kept);
            Test.stopTest();

            Assert.areEqual(0, [SELECT COUNT() FROM ContentDocument WHERE Id = :first WITH USER_MODE], 'Same-named file is replaced');
            Assert.areEqual(1, linkCount(second, c.Id));
            Assert.areEqual('two', [SELECT VersionData FROM ContentVersion WHERE ContentDocumentId = :second AND IsLatest = true WITH USER_MODE].VersionData.toString());
            Assert.areEqual(1, linkCount(kept, c.Id), 'keepDocId is never removed');
            Assert.areEqual(1, linkCount(copy, c.Id));
        }
    }

    @isTest
    static void saveOnRecordRejectsMissingInput() {
        Contact c = cand();
        Integer failures = 0;
        try { RspFileService.saveOnRecord(null, 'a.pdf', Blob.valueOf('x')); } catch (AuraHandledException e) { failures++; }
        try { RspFileService.saveOnRecord(c.Id, '', Blob.valueOf('x')); } catch (AuraHandledException e) { failures++; }
        try { RspFileService.saveOnRecord(c.Id, 'a.pdf', null); } catch (AuraHandledException e) { failures++; }
        Assert.areEqual(3, failures);
    }

    @isTest
    static void removeByNameDeletesLegacyAttachmentsAndFiles() {
        Contact c = cand();
        insert new Attachment(ParentId = c.Id, Name = 'cv.pdf', Body = Blob.valueOf('legacy'));
        System.runAs(RspTestUsers.rspUser()) {
            Id doc = RspFileService.saveOnRecord(c.Id, 'cv.pdf', Blob.valueOf('file'));
            Test.startTest();
            RspFileService.removeByName(c.Id, 'cv.pdf', null);
            RspFileService.removeByName(null, 'cv.pdf', null);
            RspFileService.removeByName(c.Id, 'missing.pdf', null);
            Test.stopTest();

            Assert.areEqual(0, [SELECT COUNT() FROM Attachment WHERE ParentId = :c.Id WITH USER_MODE]);
            Assert.areEqual(0, [SELECT COUNT() FROM ContentDocument WHERE Id = :doc WITH USER_MODE]);
        }
    }

    @isTest
    static void latestPhotoDataUrlReadsFilesThenLegacyAttachments() {
        Contact c = cand();
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Assert.areEqual('', RspFileService.latestPhotoDataUrl(c.Id), 'No photo yet');
            Assert.areEqual('', RspFileService.latestPhotoDataUrl(null));
            RspFileService.saveOnRecord(c.Id, RspFileService.photoTitle('rsp', c.Id, 'png'), Blob.valueOf('img'));
            String fromFile = RspFileService.latestPhotoDataUrl(c.Id);
            Test.stopTest();
            Assert.areEqual('data:image/png;base64,' + EncodingUtil.base64Encode(Blob.valueOf('img')), fromFile);
        }
        // A photo saved by an older version as a classic attachment is still read
        Contact other = new Contact(LastName = 'LegacyPhoto');
        insert other;
        insert new Attachment(ParentId = other.Id, Name = 'rsp_old_photo.jpg', ContentType = 'image/jpeg', Body = Blob.valueOf('jpg'));
        Assert.areEqual('data:image/jpeg;base64,' + EncodingUtil.base64Encode(Blob.valueOf('jpg')),
            RspFileService.latestPhotoDataUrl(other.Id));
    }
}
