/**
 * Sends the saved Account Manager draft email for each Candidate Submission.
 * Runs with a scope size of 1, so every submission is sent (and its records updated)
 * in its own transaction: no DML or email send happens inside a loop, and the
 * per-transaction email limits apply to one submission at a time.
 */
public with sharing class SendDraftAMSubmissionBatch implements Database.Batchable<Id> {

    private final List<Id> submissionIds;

    public SendDraftAMSubmissionBatch(List<Id> submissionIds) {
        this.submissionIds = submissionIds != null ? submissionIds : new List<Id>();
    }

    public Iterable<Id> start(Database.BatchableContext bc) {
        return submissionIds;
    }

    public void execute(Database.BatchableContext bc, List<Id> scope) {
        if (scope == null || scope.isEmpty()) return;
        sendDraft(scope[0]);
    }

    public void finish(Database.BatchableContext bc) {
        System.debug('[SendDraftAMSubmissionBatch] Finished sending draft submission emails.');
    }

    @TestVisible
    private static void sendDraft(Id subId) {
        // Latest draft (Status 5) logged on this submission; drafts are only visible to their creator
        List<EmailMessage> drafts = [
            SELECT Id, ToAddress, CcAddress, BccAddress, Subject, HtmlBody, TextBody
            FROM EmailMessage
            WHERE RelatedToId = :subId AND Status = '5'
            WITH USER_MODE
            ORDER BY CreatedDate DESC
            LIMIT 1
        ];
        if (drafts.isEmpty()) return;
        EmailMessage draft = drafts[0];
        String body = String.isNotBlank(draft.HtmlBody) ? draft.HtmlBody : draft.TextBody;

        CandidateSubmissionReviewController.sendEmailAndUpdateStatus(
            subId,
            'Submitted to Account manager',
            '',
            draft.ToAddress,
            draft.CcAddress,
            draft.BccAddress,
            draft.Subject,
            body
        );

        // Remove the draft, plus the matching draft logged on the Job Applicant
        List<EmailMessage> toDelete = new List<EmailMessage>{ draft };
        String jaField = ResumeStudioConfig.getSafeField(
            Candidate_Submission__c.SObjectType.getDescribe().getName(),
            ResumeStudioConfig.getJobApplicantLookupName());
        if (jaField != null && draft.Subject != null) {
            List<SObject> subs = Database.queryWithBinds(
                'SELECT Id, ' + jaField + ' FROM Candidate_Submission__c WHERE Id = :subId LIMIT 1',
                new Map<String, Object>{ 'subId' => subId },
                AccessLevel.USER_MODE);
            Id jaId = subs.isEmpty() ? null : (Id) subs[0].get(jaField);
            if (jaId != null) {
                String draftSubject = draft.Subject;
                toDelete.addAll([
                    SELECT Id FROM EmailMessage
                    WHERE RelatedToId = :jaId AND Status = '5' AND Subject = :draftSubject
                    WITH USER_MODE
                ]);
            }
        }
        if (Schema.sObjectType.EmailMessage.isDeletable()) {
            delete as user toDelete;
        }
    }
}
