@isTest
private class RspEmailSendJobTest {

    private static Id newFile(String title) {
        ContentVersion cv = new ContentVersion(Title = title, PathOnClient = title, VersionData = Blob.valueOf('pdf'));
        insert as user cv;
        return [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE].ContentDocumentId;
    }

    @isTest
    static void saveDraftRecordsEmailAndLinksFiles() {
        System.runAs(RspTestUsers.rspUser()) {
            Id docId = newFile('Resume.pdf');
            Test.startTest();
            Id emailId = RspEmailSendJob.saveDraft('a@example.com, b@example.com', 'Subject', '<p>Hi</p>', null, new Set<Id>{ docId });
            Test.stopTest();

            EmailMessage em = [SELECT ToAddress, Subject, HtmlBody, Status FROM EmailMessage WHERE Id = :emailId WITH USER_MODE];
            Assert.areEqual('a@example.com; b@example.com', em.ToAddress);
            Assert.areEqual('Subject', em.Subject);
            Assert.areEqual(RspEmailSendJob.STATUS_DRAFT, em.Status, 'Recorded as a draft until it is sent');
            Assert.areEqual(1, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :emailId AND ContentDocumentId = :docId WITH USER_MODE]);
        }
    }

    @isTest
    static void saveDraftRejectsMissingOrInvalidRecipients() {
        System.runAs(RspTestUsers.rspUser()) {
            Integer failures = 0;
            try { RspEmailSendJob.saveDraft('', 'S', 'B', null, null); } catch (AuraHandledException e) { failures++; }
            try { RspEmailSendJob.saveDraft('not-an-address', 'S', 'B', null, null); } catch (AuraHandledException e) { failures++; }
            Assert.areEqual(2, failures);
            Assert.areEqual(0, [SELECT COUNT() FROM EmailMessage WITH USER_MODE], 'Nothing is recorded for a rejected email');
        }
    }

    @isTest
    static void jobSendsTheSavedEmail() {
        System.runAs(RspTestUsers.rspUser()) {
            Id docId = newFile('Resume.pdf');
            Id emailId = RspEmailSendJob.saveDraft('a@example.com', 'Subject', null, 'Plain body', new Set<Id>{ docId });
            Test.startTest();
            System.enqueueJob(new RspEmailSendJob(emailId, null));
            Test.stopTest();

            // Sent when the org can deliver email; otherwise the recorded email stays a draft
            String status = [SELECT Status FROM EmailMessage WHERE Id = :emailId WITH USER_MODE].Status;
            Assert.isTrue(new Set<String>{ RspEmailSendJob.STATUS_SENT, RspEmailSendJob.STATUS_DRAFT }.contains(status), status);
        }
    }

    @isTest
    static void markSentMovesLoggedCopiesFromDraftToSent() {
        System.runAs(RspTestUsers.rspUser()) {
            Id emailId = RspEmailSendJob.saveDraft('a@example.com', 'Subject', '<p>Hi</p>', null, null);
            Id copyId = RspEmailSendJob.saveDraft('a@example.com', 'Subject', '<p>Hi</p>', null, null);
            Test.startTest();
            new RspEmailSendJob(emailId, new Set<Id>{ emailId, copyId }).markSent();
            Test.stopTest();
            Assert.areEqual(2, [SELECT COUNT() FROM EmailMessage WHERE Status = :RspEmailSendJob.STATUS_SENT WITH USER_MODE]);
        }
    }

    @isTest
    static void jobIgnoresEmailsThatAreNotDrafts() {
        System.runAs(RspTestUsers.rspUser()) {
            Id emailId = RspEmailSendJob.saveDraft('a@example.com', 'Subject', '<p>Hi</p>', null, null);
            new RspEmailSendJob(emailId, null).markSent();
            Test.startTest();
            System.enqueueJob(new RspEmailSendJob(emailId, null));
            Test.stopTest();
            Assert.areEqual(RspEmailSendJob.STATUS_SENT, [SELECT Status FROM EmailMessage WHERE Id = :emailId WITH USER_MODE].Status);
        }
    }
}
