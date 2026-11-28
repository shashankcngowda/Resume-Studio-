public with sharing class CandidateSubmissionEmailHandler {

    public static void sendEmail(List<Candidate_Submission__c> submissions) {
        // Nothing to notify (an empty Id set would also break the ContentDocumentLink filter below)
        if (submissions == null || submissions.isEmpty()) return;

        // Step 1: Collect Submission IDs
        Set<Id> submissionIds = new Map<Id, 
                            Candidate_Submission__c>(submissions).keySet();

        // Step 2: Query full record with Account Manager + Candidate details
        // Dynamically include Job__c if it exists on Candidate_Submission__c
        Boolean hasJobField = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('job__c');
        String soql = 'SELECT Id, Name, Approval_Status__c,'
            + ' Account__r.Name, Account_Manager__c, Account_Manager__r.Name, Account_Manager__r.Email,'
            + ' Candidate__r.Name'
            + (hasJobField ? ', Job__c' : '')
            + ' FROM Candidate_Submission__c WHERE Id IN :submissionIds';
        Map<Id, Candidate_Submission__c> submissionMap =
            new Map<Id, Candidate_Submission__c>(
                (List<Candidate_Submission__c>) Database.queryWithBinds(soql, new Map<String, Object>{ 'submissionIds' => submissionIds }, AccessLevel.USER_MODE)
            );

        // Step 3: Get all Files attached to these records
        List<ContentDocumentLink> docLinks = [
            SELECT ContentDocumentId, LinkedEntityId
            FROM ContentDocumentLink
            WHERE LinkedEntityId IN :submissionIds
            WITH USER_MODE
        ];

        // Step 4: Map submissionId → List of DocumentIds
        Map<Id, List<Id>> submissionToDocIds = new Map<Id, List<Id>>();
        for (ContentDocumentLink cdl : docLinks) {
            if (!submissionToDocIds.containsKey(cdl.LinkedEntityId)) {
                submissionToDocIds.put(cdl.LinkedEntityId, new List<Id>());
            }
            submissionToDocIds.get(cdl.LinkedEntityId)
                              .add(cdl.ContentDocumentId);
        }

        // Step 5: Get actual file data (ContentVersion)
        Set<Id> allDocIds = new Set<Id>();
        for (List<Id> docIds : submissionToDocIds.values()) {
            allDocIds.addAll(docIds);
        }

        Map<Id, ContentVersion> docToVersion = new Map<Id, ContentVersion>();
        if (!allDocIds.isEmpty()) {
            for (ContentVersion cv : [
                SELECT Id, Title, VersionData, 
                       FileExtension, ContentDocumentId
                FROM ContentVersion
                WHERE ContentDocumentId IN :allDocIds
                AND IsLatest = true
                WITH USER_MODE
            ]) {
                docToVersion.put(cv.ContentDocumentId, cv);
            }
        }

        // Step 6: Build and send emails
        List<Messaging.SingleEmailMessage> emails = 
                            new List<Messaging.SingleEmailMessage>();

        // ✅ FIXED: getSalesforceBaseUrl removed after v58.0
        String orgUrl = System.URL.getOrgDomainUrl().toExternalForm();

        for (Candidate_Submission__c cs : submissionMap.values()) {

            // Skip if Account Manager has no email
            if (cs.Account_Manager__r == null 
                || String.isBlank(cs.Account_Manager__r.Email)) {
                continue;
            }

            // Build clickable record URL
            // NEW - proper Lightning record URL
String recordUrl = orgUrl 
    + '/lightning/r/Candidate_Submission__c/' 
    + cs.Id 
    + '/view';

            // Build attachments list
            List<Messaging.EmailFileAttachment> attachments = 
                                new List<Messaging.EmailFileAttachment>();

            if (submissionToDocIds.containsKey(cs.Id)) {
                for (Id docId : submissionToDocIds.get(cs.Id)) {
                    if (docToVersion.containsKey(docId)) {
                        ContentVersion cv = docToVersion.get(docId);
                        Messaging.EmailFileAttachment efa = 
                                    new Messaging.EmailFileAttachment();
                        efa.setFileName(cv.Title + '.' + cv.FileExtension);
                        efa.setBody(cv.VersionData);
                        attachments.add(efa);
                    }
                }
            }

            // Compose the email
            Messaging.SingleEmailMessage mail = 
                            new Messaging.SingleEmailMessage();

            mail.setToAddresses(
                new List<String>{ cs.Account_Manager__r.Email }
            );
            mail.setSubject(
                'Candidate Submission Review Required – ' + cs.Name
            );
            mail.setHtmlBody(buildEmailBody(cs, recordUrl));

            if (!attachments.isEmpty()) {
                mail.setFileAttachments(attachments);
            }

            emails.add(mail);
        }

        if (!emails.isEmpty()) {
            Messaging.sendEmail(emails);
        }
    }


    // ── Email Body Builder ──────────────────────────────────────────
    private static String buildEmailBody(Candidate_Submission__c cs, 
                                         String recordUrl) {
        String accountName = cs.Account__r != null ? 
                             cs.Account__r.Name : 'N/A';
        String candidateName = cs.Candidate__r != null ? 
                               cs.Candidate__r.Name : 'N/A';
        String managerName = cs.Account_Manager__r != null ? 
                             cs.Account_Manager__r.Name : 'Account Manager';

        return '<html><body style="font-family:Arial,sans-serif;color:#333;">'
            + '<div style="max-width:600px;margin:auto;border:1px solid #ddd;'
            + 'border-radius:8px;overflow:hidden;">'

            // Header
            + '<div style="background:#0070d2;padding:20px;text-align:center;">'
            + '<h2 style="color:#fff;margin:0;">Candidate Submission Review</h2>'
            + '</div>'

            // Body
            + '<div style="padding:24px;">'
            + '<p>Dear <b>' + managerName + '</b>,</p>'
            + '<p>A candidate submission has been submitted and requires '
            + 'your review. Please find the details below:</p>'

            // Details Table
            + '<table style="width:100%;border-collapse:collapse;'
            + 'margin-bottom:20px;">'
            + tableRow('Submission ID', cs.Name)
            + tableRow('Account', accountName)
            + tableRow('Candidate', candidateName)
            + tableRow('Status', cs.Approval_Status__c)
            + '</table>'

            // Attachments note
            + '<p style="color:#555;">📎 Please find the relevant documents '
            + 'attached to this email.</p>'

            // CTA Button
            + '<div style="text-align:center;margin:30px 0;">'
            + '<a href="' + recordUrl + '" '
            + 'style="background:#0070d2;color:#fff;padding:14px 32px;'
            + 'text-decoration:none;border-radius:6px;font-weight:bold;'
            + 'font-size:15px;display:inline-block;">'
            + '🔗 View Candidate Submission Record'
            + '</a>'
            + '</div>'

            + '<p style="color:#888;font-size:12px;text-align:center;">'
            + 'This is an automated notification from Resume Studio.</p>'
            + '</div></div>'
            + '</body></html>';
    }

    // ── Table Row Helper ────────────────────────────────────────────
    private static String tableRow(String label, String value) {
        return '<tr>'
            + '<td style="padding:10px;border:1px solid #ddd;'
            + 'background:#f4f6f9;font-weight:bold;width:40%;">'
            + label + '</td>'
            + '<td style="padding:10px;border:1px solid #ddd;">'
            + value + '</td>'
            + '</tr>';
    }
}