global with sharing class SendDraftAMSubmissionAction {
    @InvocableMethod(label='Send Draft AM Submission Emails' description='Finds draft emails for the given Candidate Submissions and sends them.')
    global static void sendDraftEmails(List<Id> submissionIds) {
        if (submissionIds == null || submissionIds.isEmpty()) return;

        // Each submission is sent in its own batch transaction (scope size 1),
        // so the email send and its DML never run inside a loop.
        List<Id> uniqueIds = new List<Id>(new Set<Id>(submissionIds));
        Database.executeBatch(new SendDraftAMSubmissionBatch(uniqueIds), 1);
    }
}
