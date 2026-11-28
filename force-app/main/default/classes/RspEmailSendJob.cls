/**
 * RspEmailSendJob
 * ─────────────────────────────────────────────────────────────────────────────
 * Outbox for emails a user composes in Resume Studio.
 *
 *   1. saveDraft() records the email as a Draft EmailMessage (recipients,
 *      subject, body) and links the Files to send with it. All writes run in
 *      user mode, so the user needs create access to EmailMessage and the
 *      files they attach.
 *   2. This Queueable then sends the saved email in the background, as the
 *      same user, and marks the logged EmailMessage copies as Sent. If sending
 *      fails, the logged email stays in Draft status.
 * ─────────────────────────────────────────────────────────────────────────────
 */
public with sharing class RspEmailSendJob implements Queueable {

    @TestVisible private static final String STATUS_SENT  = '3';
    @TestVisible private static final String STATUS_DRAFT = '5';

    private final Id emailMessageId;
    private final Set<Id> loggedCopyIds;

    /**
     * @param emailMessageId  the Draft EmailMessage to send
     * @param loggedCopyIds   EmailMessage records to mark as Sent after a successful send
     *                        (the email itself and any copies logged on related records)
     */
    public RspEmailSendJob(Id emailMessageId, Set<Id> loggedCopyIds) {
        this.emailMessageId = emailMessageId;
        this.loggedCopyIds  = loggedCopyIds != null ? loggedCopyIds : new Set<Id>{ emailMessageId };
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Record an outgoing email as a Draft EmailMessage with its files linked
    // ─────────────────────────────────────────────────────────────────────────
    public static Id saveDraft(String toAddress, String subject, String htmlBody, String textBody, Set<Id> contentDocumentIds) {
        if (!Schema.sObjectType.EmailMessage.isCreateable()) {
            throw new AuraHandledException('You do not have permission to send emails.');
        }
        String recipients = RspStudioUtils.normalizeEmailList(toAddress);
        if (String.isBlank(recipients)) {
            throw new AuraHandledException('Recipient email address is required.');
        }
        EmailMessage em = new EmailMessage(
            ToAddress   = recipients,
            Subject     = subject,
            HtmlBody    = htmlBody,
            TextBody    = textBody,
            FromAddress = UserInfo.getUserEmail(),
            FromName    = UserInfo.getName(),
            Status      = STATUS_DRAFT,
            MessageDate = Datetime.now()
        );
        insert as user em;
        linkFiles(em.Id, contentDocumentIds);
        return em.Id;
    }

    /** Links Files (ContentDocument Ids) to a logged email so they are sent and shown with it. */
    public static void linkFiles(Id emailMessageId, Set<Id> contentDocumentIds) {
        if (emailMessageId == null || contentDocumentIds == null || contentDocumentIds.isEmpty()) {
            return;
        }
        List<ContentDocumentLink> links = new List<ContentDocumentLink>();
        for (ContentDocument doc : [SELECT Id FROM ContentDocument WHERE Id IN :contentDocumentIds WITH USER_MODE]) {
            links.add(new ContentDocumentLink(
                LinkedEntityId    = emailMessageId,
                ContentDocumentId = doc.Id,
                ShareType         = 'V',
                Visibility        = 'AllUsers'
            ));
        }
        if (!links.isEmpty() && Schema.sObjectType.ContentDocumentLink.isCreateable()) {
            insert as user Security.stripInaccessible(AccessType.CREATABLE, links).getRecords();
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Send the saved email
    // ─────────────────────────────────────────────────────────────────────────
    public void execute(QueueableContext context) {
        List<EmailMessage> rows = [
            SELECT Id, ToAddress, CcAddress, BccAddress, Subject, HtmlBody, TextBody, FromAddress, FromName
            FROM EmailMessage
            WHERE Id = :emailMessageId AND Status = :STATUS_DRAFT
            WITH USER_MODE LIMIT 1
        ];
        if (rows.isEmpty()) {
            return;
        }
        EmailMessage saved = rows[0];

        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
        List<String> toList  = RspStudioUtils.parseEmailList(saved.ToAddress);
        List<String> ccList  = RspStudioUtils.parseEmailList(saved.CcAddress);
        List<String> bccList = RspStudioUtils.parseEmailList(saved.BccAddress);
        if (toList.isEmpty() && ccList.isEmpty() && bccList.isEmpty()) {
            return;
        }
        if (!toList.isEmpty())  mail.setToAddresses(toList);
        if (!ccList.isEmpty())  mail.setCcAddresses(ccList);
        if (!bccList.isEmpty()) mail.setBccAddresses(bccList);
        if (String.isNotBlank(saved.FromAddress)) mail.setReplyTo(saved.FromAddress);
        if (String.isNotBlank(saved.FromName))    mail.setSenderDisplayName(saved.FromName);
        mail.setSubject(saved.Subject);
        if (String.isNotBlank(saved.HtmlBody)) {
            mail.setHtmlBody(saved.HtmlBody);
        } else {
            mail.setPlainTextBody(saved.TextBody);
        }
        // Already logged as an EmailMessage above
        mail.setSaveAsActivity(false);

        // Files linked to the logged email are sent with it (latest version of each)
        Set<Id> docIds = new Set<Id>();
        for (ContentDocumentLink link : [
            SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :saved.Id WITH USER_MODE
        ]) {
            docIds.add(link.ContentDocumentId);
        }
        if (!docIds.isEmpty()) {
            List<Id> versionIds = new List<Id>();
            for (ContentVersion cv : [
                SELECT Id FROM ContentVersion WHERE ContentDocumentId IN :docIds AND IsLatest = true WITH USER_MODE
            ]) {
                versionIds.add(cv.Id);
            }
            if (!versionIds.isEmpty()) {
                mail.setEntityAttachments(versionIds);
            }
        }

        Boolean sent = false;
        try {
            // allOrNothing=false: if one address fails, still send to the rest
            List<Messaging.SendEmailResult> results =
                Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail }, false);
            sent = !results.isEmpty() && results[0].isSuccess();
            if (!sent && !results.isEmpty() && !results[0].getErrors().isEmpty()) {
                System.debug(LoggingLevel.WARN, 'RspEmailSendJob: ' + results[0].getErrors()[0].getMessage());
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'RspEmailSendJob: ' + e.getMessage());
        }
        if (sent) {
            markSent();
        }
    }

    // Logged copies move from Draft to Sent; a failed send leaves them as Draft
    @TestVisible
    private void markSent() {
        List<EmailMessage> copies = new List<EmailMessage>();
        for (EmailMessage copy : [SELECT Id FROM EmailMessage WHERE Id IN :loggedCopyIds AND Status = :STATUS_DRAFT WITH USER_MODE]) {
            copies.add(new EmailMessage(Id = copy.Id, Status = STATUS_SENT));
        }
        if (copies.isEmpty() || !Schema.sObjectType.EmailMessage.fields.Status.isUpdateable()) {
            return;
        }
        try {
            update as user copies;
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'RspEmailSendJob: could not mark email as sent: ' + e.getMessage());
        }
    }
}
