public with sharing class CandidateSubmissionEmailQueueable implements Queueable {

    private Set<Id> submissionIds;
    private Integer retryCount;
    private static final Integer MAX_RETRIES = 3; // NEW: up to 3 retries

    public CandidateSubmissionEmailQueueable(Set<Id> submissionIds) {
        this(submissionIds, 0);
    }

    public CandidateSubmissionEmailQueueable(Set<Id> submissionIds, Integer retryCount) {
        this.submissionIds = submissionIds;
        this.retryCount = retryCount;
    }

    public void execute(QueueableContext context) {

        // Dynamically include Job__c / Job__r.Name if the field exists
        Boolean hasJobField = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('job__c');

        // ── Recruiter lookup (mirrors sendEmailAndUpdateStatus logic) ─────────
        String jaField = ResumeStudioConfig.getSafeField(
            Candidate_Submission__c.sObjectType.getDescribe().getName(),
            ResumeStudioConfig.getJobApplicantLookupName()
        );
        String recruiterField = null;
        String jaRel = null;
        String recRel = null;
        if (jaField != null) {
            recruiterField = ResumeStudioConfig.getJobApplicantRecruiterField();
            jaRel = jaField.endsWith('__c') ? jaField.replace('__c', '__r') : jaField;
            if (jaRel.endsWith('Id')) jaRel = jaRel.substring(0, jaRel.length() - 2);
            if (recruiterField != null) {
                recRel = recruiterField.endsWith('__c') ? recruiterField.replace('__c', '__r') : recruiterField;
                if (recRel.endsWith('Id')) recRel = recRel.substring(0, recRel.length() - 2);
            }
        }

        String soql = 'SELECT Id, Name, Account_Manager__c,'
            + ' Account_Manager__r.Email, Account_Manager__r.Name,'
            + ' Candidate__c, Candidate__r.Name, Candidate__r.Email,'
            + ' Approval_Status__c, Document_Selection_JSON__c'
            + (hasJobField ? ', Job__c, Job__r.Name' : '');
        if (jaField != null) {
            soql += ', ' + jaField;
            if (recruiterField != null && jaRel != null && recRel != null) {
                soql += ', ' + jaRel + '.' + recRel + '.Name, ' + jaRel + '.' + recRel + '.Email';
            }
        }
        soql += ' FROM Candidate_Submission__c WHERE Id IN :submissionIds';
        List<Candidate_Submission__c> submissions = (List<Candidate_Submission__c>) Database.queryWithBinds(soql, new Map<String, Object>{ 'submissionIds' => submissionIds }, AccessLevel.USER_MODE);

        if (submissions.isEmpty()) return;

        // ── 2. Collect all ContentDocumentLinks ────────────────────────────
        List<ContentDocumentLink> allLinks = [
            SELECT ContentDocumentId,
                   LinkedEntityId
            FROM   ContentDocumentLink
            WHERE  LinkedEntityId IN :submissionIds
            WITH USER_MODE
        ];

        Set<Id> submissionsWithDocs = new Set<Id>();
        for (ContentDocumentLink cdl : allLinks) {
            submissionsWithDocs.add(cdl.LinkedEntityId);
        }

        // ── ALSO: Check for classic Attachments (used for Combined PDFs) ───
        for (Attachment att : [
            SELECT ParentId 
            FROM   Attachment 
            WHERE  ParentId IN :submissionIds
            WITH USER_MODE
        ]) {
            submissionsWithDocs.add(att.ParentId);
        }

        Set<Id> submissionsWithoutDocs = new Set<Id>();
        for (Candidate_Submission__c cs : submissions) {
            if (!submissionsWithDocs.contains(cs.Id)) {
                submissionsWithoutDocs.add(cs.Id);
            }
        }

        // ── NEW: If some submissions still have no docs, retry those ───────
        if (!submissionsWithoutDocs.isEmpty() && retryCount < MAX_RETRIES) {
            System.debug('Retry ' + (retryCount + 1) + ' of ' + MAX_RETRIES 
                + ' for submissions with no docs yet: ' + submissionsWithoutDocs);
            if (!Test.isRunningTest()) {
                System.enqueueJob(
                    new CandidateSubmissionEmailQueueable(
                        submissionsWithoutDocs, 
                        retryCount + 1
                    )
                );
            }
        }

        // ── Proceed to send email ONLY for submissions that HAVE docs ──────
        // (or if we've hit max retries — send anyway so email isn't lost)
        Set<Id> idsToProcess = new Set<Id>();
        for (Candidate_Submission__c cs : submissions) {
            // Process if it has docs, OR if this is the final retry attempt
            if (submissionsWithDocs.contains(cs.Id) || retryCount >= MAX_RETRIES) {
                idsToProcess.add(cs.Id);
            }
        }

        if (idsToProcess.isEmpty()) return; // Nothing to send yet

        // Map: submissionId → list of ContentDocumentIds
        Map<Id, List<Id>> submissionToDocIds = new Map<Id, List<Id>>();
        Set<Id> allDocIds = new Set<Id>();

        for (ContentDocumentLink cdl : allLinks) {
            if (!idsToProcess.contains(cdl.LinkedEntityId)) continue; // skip unrelated
            if (!submissionToDocIds.containsKey(cdl.LinkedEntityId)) {
                submissionToDocIds.put(cdl.LinkedEntityId, new List<Id>());
            }
            submissionToDocIds.get(cdl.LinkedEntityId).add(cdl.ContentDocumentId);
            allDocIds.add(cdl.ContentDocumentId);
        }

        // ── 3. Load the latest ContentVersions ────────────────────────────
        Map<Id, ContentVersion> docIdToVersion = new Map<Id, ContentVersion>();

        if (!allDocIds.isEmpty()) {
            for (ContentVersion cv : [
                SELECT Id,
                       Title,
                       VersionData,
                       FileType,
                       FileExtension,
                       ContentDocumentId
                FROM   ContentVersion
                WHERE  ContentDocumentId IN :allDocIds
                AND    IsLatest = true
                WITH USER_MODE
                ORDER BY CreatedDate DESC
            ]) {
                docIdToVersion.put(cv.ContentDocumentId, cv);
            }
        }

        // ── 4. Build and send emails ───────────────────────────────────────
        List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();

        for (Candidate_Submission__c cs : submissions) {

            if (!idsToProcess.contains(cs.Id)) continue; // skip submissions waiting for retry

            if (cs.Account_Manager__c == null
                || String.isBlank(cs.Account_Manager__r.Email)) {
                System.debug('Skipping ' + cs.Id + ' — no Account Manager email.');
                continue;
            }

            List<Messaging.EmailFileAttachment> attachments =
                new List<Messaging.EmailFileAttachment>();

            // --- NEW: Parse Document_Selection_JSON__c to determine filtering ---
            Boolean isCombineEnabled = false;
            String mergedDocIdStr = null;
            Set<Id> individualDocIds = new Set<Id>();
            Boolean hasJson = false;

            if (String.isNotBlank(cs.Document_Selection_JSON__c)) {
                try {
                    Map<String, Object> jsonMap = (Map<String, Object>) JSON.deserializeUntyped(cs.Document_Selection_JSON__c);
                    hasJson = true;
                    if (jsonMap.containsKey('isCombineEnabled') && jsonMap.get('isCombineEnabled') != null) {
                        isCombineEnabled = (Boolean) jsonMap.get('isCombineEnabled');
                    }
                    if (jsonMap.containsKey('finalMergedAttachmentId') && jsonMap.get('finalMergedAttachmentId') != null) {
                        mergedDocIdStr = (String) jsonMap.get('finalMergedAttachmentId');
                    }
                    if (jsonMap.containsKey('finalIndividualDocIds') && jsonMap.get('finalIndividualDocIds') != null) {
                        List<Object> rawIds = (List<Object>) jsonMap.get('finalIndividualDocIds');
                        for (Object o : rawIds) {
                            if (o != null) {
                                try { individualDocIds.add((Id)String.valueOf(o)); } catch(Exception ex) {}
                            }
                        }
                    }
                } catch (Exception e) {
                    System.debug('Error parsing JSON for ' + cs.Id + ': ' + e.getMessage());
                }
            }

            List<Id> docIds = submissionToDocIds.get(cs.Id);

            if (docIds != null && !docIds.isEmpty()) {
                for (Id docId : docIds) {
                    // --- NEW: Filter based on JSON selection ---
                    Boolean shouldInclude = false;
                    if (!hasJson) {
                        shouldInclude = true; // Fallback for old submissions without JSON
                    } else if (isCombineEnabled) {
                        if (String.isNotBlank(mergedDocIdStr) && String.valueOf(docId) == mergedDocIdStr) {
                            shouldInclude = true;
                        }
                    } else {
                        if (individualDocIds.contains(docId)) {
                            shouldInclude = true;
                        }
                    }

                    if (!shouldInclude) continue;

                    ContentVersion cv = docIdToVersion.get(docId);
                    if (cv == null || cv.VersionData == null) continue;

                    String fileName = cv.Title;
                    if (String.isNotBlank(cv.FileExtension)
                        && !fileName.toLowerCase()
                                    .endsWith('.' + cv.FileExtension.toLowerCase())) {
                        fileName += '.' + cv.FileExtension;
                    }

                    Messaging.EmailFileAttachment att = new Messaging.EmailFileAttachment();
                    att.setFileName(fileName);
                    att.setBody(cv.VersionData);
                    att.setContentType(getMimeType(cv.FileExtension));
                    attachments.add(att);
                }
            }

            // Draft persistence: also include classic Attachments (Notes & Attachments)
            // stored on the submission record during the draft flow
            for (Attachment classicAtt : [
                SELECT Name, ContentType, Body
                FROM Attachment
                WHERE ParentId = :cs.Id
                WITH USER_MODE
            ]) {
                if (classicAtt.Body == null) continue;

                // --- NEW: Filter classic Attachments based on JSON selection ---
                Boolean shouldInclude = false;
                if (!hasJson) {
                    shouldInclude = true; // Fallback
                } else if (isCombineEnabled) {
                    if (String.isNotBlank(mergedDocIdStr) && String.valueOf(classicAtt.Id) == mergedDocIdStr) {
                        shouldInclude = true;
                    }
                } else {
                    if (individualDocIds.contains(classicAtt.Id)) {
                        shouldInclude = true;
                    }
                }

                if (!shouldInclude) continue;

                Messaging.EmailFileAttachment efa = new Messaging.EmailFileAttachment();
                efa.setFileName(classicAtt.Name);
                efa.setBody(classicAtt.Body);
                efa.setContentType(
                    String.isNotBlank(classicAtt.ContentType)
                        ? classicAtt.ContentType
                        : 'application/octet-stream'
                );
                attachments.add(efa);
            }

            String candidateName = cs.Candidate__r != null ? cs.Candidate__r.Name : 'Candidate';
            String jobName = '';
            if (hasJobField && cs.getSObject('Job__r') != null) {
                SObject jobRef = (SObject) cs.getSObject('Job__r');
                jobName = jobRef.get('Name') != null ? String.valueOf(jobRef.get('Name')) : '';
            }
            String amName = cs.Account_Manager__r.Name;

            // ── Resolve recruiter sender identity ────────────────────────────
            String fromName    = UserInfo.getName();
            String fromAddress = UserInfo.getUserEmail();
            if (jaField != null && recruiterField != null && jaRel != null && recRel != null
                    && cs.get(jaField) != null) {
                try {
                    SObject jaRecord = cs.getSObject(jaRel);
                    if (jaRecord != null) {
                        SObject recruiterRecord = jaRecord.getSObject(recRel);
                        if (recruiterRecord != null) {
                            if (String.isNotBlank((String) recruiterRecord.get('Name'))) {
                                fromName = (String) recruiterRecord.get('Name');
                            }
                            if (String.isNotBlank((String) recruiterRecord.get('Email'))) {
                                fromAddress = (String) recruiterRecord.get('Email');
                            }
                        }
                    }
                } catch (Exception ex) {
                    System.debug('Recruiter lookup failed in Queueable: ' + ex.getMessage());
                }
            }

            String subject = 'Candidate Submission: ' + candidateName
                + (String.isNotBlank(jobName) ? ' — ' + jobName : '');

            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            mail.setToAddresses(new List<String>{ cs.Account_Manager__r.Email });
            mail.setSenderDisplayName(fromName);
            mail.setReplyTo(fromAddress);
            mail.setSubject(subject);
            mail.setHtmlBody(buildEmailBody(cs, candidateName, jobName, amName, attachments.size()));
            mail.setSaveAsActivity(false);
            mail.setTargetObjectId(cs.Account_Manager__c);

            if (!attachments.isEmpty()) {
                mail.setFileAttachments(attachments);
            }

            emails.add(mail);
        }

        if (!emails.isEmpty()) {
            try {
                List<Messaging.SendEmailResult> results =
                    Messaging.sendEmail(emails, false);

                for (Integer i = 0; i < results.size(); i++) {
                    if (results[i].isSuccess()) {
                        System.debug('Email sent for index: ' + i + ' (Submission: ' + emails[i].getTargetObjectId() + ')');
                    } else {
                        for (Messaging.SendEmailError err : results[i].getErrors()) {
                            System.debug('❌ Email error index ' + i + ': ' + err.getStatusCode() + ' - ' + err.getMessage()
                                + ' (Target: ' + emails[i].getTargetObjectId() + ')');
                        }
                    }
                }
            } catch (Exception ex) {
                System.debug('❌ sendEmail exception: ' + ex.getMessage() + ' at ' + ex.getStackTraceString());
            }
        }
    }

    // ── Email body (unchanged) ─────────────────────────────────────────────
    private static String buildEmailBody(
        Candidate_Submission__c cs,
        String candidateName,
        String jobName,
        String amName,
        Integer attachmentCount
    ) {
        String recordUrl = System.URL.getOrgDomainUrl().toExternalForm() + '/' + cs.Id;

        String attachmentNote = attachmentCount > 0
            ? '<p style="color:#1a6e3c;font-weight:600;">&#128206; '
                + attachmentCount + ' document(s) attached to this email.</p>'
            : '<p style="color:#b04a00;">No documents were attached to this submission.</p>';

        return '<!DOCTYPE html><html><body style="font-family:Arial,sans-serif;color:#333;max-width:600px;margin:0 auto;">'
            + '<div style="background:#1e3a8a;padding:20px 28px;">'
            + '<h2 style="color:#fff;margin:0;">Candidate Submission</h2>'
            + '</div>'
            + '<div style="padding:28px;border:1px solid #e2e8f0;border-top:none;">'
            + '<p>Hi <strong>' + amName + '</strong>,</p>'
            + '<p>A new candidate submission has been routed to you for review.</p>'
            + '<table style="width:100%;border-collapse:collapse;margin:16px 0;">'
            + '<tr><td style="padding:8px 12px;background:#f8fafc;font-weight:600;width:40%;border:1px solid #e2e8f0;">Candidate</td>'
            + '<td style="padding:8px 12px;border:1px solid #e2e8f0;">' + candidateName + '</td></tr>'
            + (String.isNotBlank(jobName)
                ? '<tr><td style="padding:8px 12px;background:#f8fafc;font-weight:600;border:1px solid #e2e8f0;">Job</td>'
                    + '<td style="padding:8px 12px;border:1px solid #e2e8f0;">' + jobName + '</td></tr>'
                : '')
            + '<tr><td style="padding:8px 12px;background:#f8fafc;font-weight:600;border:1px solid #e2e8f0;">Submission #</td>'
            + '<td style="padding:8px 12px;border:1px solid #e2e8f0;">' + cs.Name + '</td></tr>'
            + '<tr><td style="padding:8px 12px;background:#f8fafc;font-weight:600;border:1px solid #e2e8f0;">Status</td>'
            + '<td style="padding:8px 12px;border:1px solid #e2e8f0;">' + cs.Approval_Status__c + '</td></tr>'
            + '</table>'
            + attachmentNote
            + '<p style="margin-top:20px;">'
            + '<a href="' + recordUrl + '" style="background:#1e3a8a;color:#fff;padding:10px 20px;'
            + 'text-decoration:none;border-radius:4px;font-weight:600;">View Submission in Salesforce</a>'
            + '</p>'
            + '<p style="margin-top:24px;color:#666;font-size:12px;">This is an automated notification from Resume Studio.</p>'
            + '</div></body></html>';
    }

    private static String getMimeType(String extension) {
        if (String.isBlank(extension)) return 'application/octet-stream';
        Map<String, String> mimeMap = new Map<String, String>{
            'pdf'  => 'application/pdf',
            'doc'  => 'application/msword',
            'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            'xls'  => 'application/vnd.ms-excel',
            'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            'png'  => 'image/png',
            'jpg'  => 'image/jpeg',
            'jpeg' => 'image/jpeg',
            'txt'  => 'text/plain'
        };
        return mimeMap.containsKey(extension.toLowerCase())
            ? mimeMap.get(extension.toLowerCase())
            : 'application/octet-stream';
    }
}