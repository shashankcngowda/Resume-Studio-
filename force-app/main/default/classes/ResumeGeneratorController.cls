public with sharing class ResumeGeneratorController {
    
    @AuraEnabled(cacheable=true)
    public static List<RSP_Editor_Tab__mdt> getActiveEditorTabs() {
        return [
            SELECT Id, MasterLabel, Component_Name__c, Order__c
            FROM RSP_Editor_Tab__mdt
            WHERE Is_Active__c = true
            WITH USER_MODE
            ORDER BY Order__c ASC
        ];
    }


    @AuraEnabled
    public static Map<String, Object> getCandidateData(Id contactId) {
        // Delegates to RspLayoutController which uses fully dynamic SOQL via RSP_Field_Mapping__mdt
        return RspLayoutController.getCandidateData(contactId);
    }

    @AuraEnabled
    public static Map<String, Object> getRelatedHistories(Id contactId) {
        // Delegates to RspLayoutController — fully dynamic via RSP_Field_Mapping__mdt
        return RspLayoutController.getRelatedHistories(contactId);
    }

    @AuraEnabled
    public static void updateCandidateData(
        Id     contactId,
        String firstName,
        String lastName,
        String email,
        String phone,
        String mobile,
        String summary,
        String skills,
        String employmentHistory,
        String educationHistory,
        String boardCertifications,
        String languagesSpoken,
        String licenseNumber,
        String licenseIssuingState,
        String mostProudAccomplishment,
        String desiredPay,
        String employmentType,
        String availabilityStatus,
        String availableToStart,
        String recommendation,
        String currentLocation,
        String title,
        String statesWillWork,
        String candidateAiSummary,
        String dynamicFieldsJson
    ) {
        // Delegates to RspLayoutController — fully dynamic via RSP_Field_Mapping__mdt
        RspLayoutController.updateCandidateData(
            contactId, firstName, lastName, email, phone, mobile,
            summary, skills, employmentHistory, educationHistory,
            boardCertifications, languagesSpoken, licenseNumber,
            licenseIssuingState, mostProudAccomplishment, desiredPay,
            employmentType, availabilityStatus, availableToStart,
            recommendation, currentLocation, title, statesWillWork,
            candidateAiSummary, dynamicFieldsJson
        );
    }

    @AuraEnabled
    public static void upsertRelatedHistories(
        Id contactId,
        List<Map<String,String>> employmentEntries,
        List<Map<String,String>> educationEntries
    ) {
        // Delegates to RspLayoutController — fully dynamic via RSP_Field_Mapping__mdt
        RspLayoutController.upsertRelatedHistories(contactId, employmentEntries, educationEntries);
    }

    @AuraEnabled(cacheable=true)
    public static Map<String, String> getStudioLabels() {
        // Returns empty map — labels are handled via default values in LWC
        return new Map<String, String>();
    }

    @AuraEnabled
    public static void saveProfilePhoto(Id contactId, String base64Data, String mimeType) {
        try {
            if (String.isBlank(base64Data)) return;
            String ext = 'jpg';
            String fileType = 'JPG';
            if (mimeType != null && mimeType.containsIgnoreCase('png')) { ext = 'png'; fileType = 'PNG'; }

            // Remove any existing profile photo linked to this contact
            List<ContentDocumentLink> existing = [
                SELECT ContentDocumentId FROM ContentDocumentLink
                WHERE LinkedEntityId = :contactId
                WITH USER_MODE
            ];
            if (!existing.isEmpty()) {
                List<Id> cdIds = new List<Id>();
                for (ContentDocumentLink c : existing) cdIds.add(c.ContentDocumentId);
                List<ContentVersion> oldPhotos = [
                    SELECT ContentDocumentId FROM ContentVersion
                    WHERE ContentDocumentId IN :cdIds
                    AND IsLatest = true
                    AND FileType IN ('JPG','PNG','JPEG')
                    AND Title LIKE 'profile_photo_%'
                    WITH USER_MODE
                ];
                if (!oldPhotos.isEmpty()) {
                    Set<Id> oldDocIds = new Set<Id>();
                    for (ContentVersion cv : oldPhotos) oldDocIds.add(cv.ContentDocumentId);
                    List<ContentDocument> docsToDelete = [SELECT Id FROM ContentDocument WHERE Id IN :oldDocIds WITH USER_MODE];
                    if (!docsToDelete.isEmpty()) delete as user docsToDelete;
                }
            }

            String fileName = 'profile_photo_' + contactId + '.' + ext;
            ContentVersion cv = new ContentVersion();
            cv.Title          = fileName;
            cv.PathOnClient   = fileName;
            cv.VersionData    = EncodingUtil.base64Decode(base64Data);
            cv.IsMajorVersion = true;
            insert as user cv;

            ContentVersion inserted = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE LIMIT 1];
            ContentDocumentLink cdl = new ContentDocumentLink();
            cdl.ContentDocumentId = inserted.ContentDocumentId;
            cdl.LinkedEntityId    = contactId;
            cdl.ShareType         = 'V';
            cdl.Visibility        = 'AllUsers';
            insert as user cdl;
        } catch (Exception e) {
            throw new AuraHandledException('Error saving photo: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static String savePhotoWithPrefix(Id contactId, String base64Data, String fileName, String prefix) {
        try {
            if (String.isBlank(base64Data)) {
                throw new AuraHandledException('No photo data provided');
            }
            // CRUD on the File and on the parent record's object
            if (contactId == null || !Schema.sObjectType.ContentVersion.isCreateable()
                || contactId.getSObjectType() != Contact.SObjectType
                || !Schema.sObjectType.Contact.isAccessible()) {
                throw new AuraHandledException('You do not have permission to add a photo to this record.');
            }

            // Delete existing photos with this prefix for this contact (replace old with new)
            deletePhotoWithPrefix(contactId, prefix);

            // Determine file extension and content type
            String ext = 'jpg';
            String contentType = 'image/jpeg';
            if (String.isNotBlank(fileName)) {
                if (fileName.toLowerCase().endsWith('.png')) {
                    ext = 'png';
                    contentType = 'image/png';
                } else if (fileName.toLowerCase().endsWith('.jpeg')) {
                    ext = 'jpeg';
                    contentType = 'image/jpeg';
                }
            }

            // Remove data URL prefix if present (e.g., "data:image/jpeg;base64,")
            String cleanBase64 = base64Data;
            if (base64Data.contains(',')) {
                cleanBase64 = base64Data.substringAfter(',');
            }

            // Store the photo as a File on the Contact
            RspFileService.saveOnRecord(contactId, RspFileService.photoTitle(prefix, contactId, ext), EncodingUtil.base64Decode(cleanBase64));

            // Return base64 data URL for immediate preview update (no server round-trip needed)
            return 'data:' + contentType + ';base64,' + cleanBase64;

        } catch (Exception e) {
            throw new AuraHandledException('Error saving photo: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static void deletePhotoWithPrefix(Id contactId, String prefix) {
        try {
            // Delete photos with the specified prefix from Attachments (Notes & Attachments)
            List<Attachment> attachmentsToDelete = [
                SELECT Id 
                FROM Attachment
                WHERE ParentId = :contactId
                AND Name LIKE :prefix + '%'
                WITH USER_MODE
            ];
            
            if (!attachmentsToDelete.isEmpty()) {
                delete as user attachmentsToDelete;
            }

            // Photos saved as Files (title '<prefix>_<contactId>_photo.<ext>')
            String photoPattern = prefix + '_' + contactId + '_photo%';
            Set<Id> photoDocIds = new Set<Id>();
            for (ContentDocumentLink link : [
                SELECT ContentDocumentId FROM ContentDocumentLink
                WHERE LinkedEntityId = :contactId AND ContentDocument.Title LIKE :photoPattern
                WITH USER_MODE
            ]) {
                photoDocIds.add(link.ContentDocumentId);
            }
            if (!photoDocIds.isEmpty()) {
                delete as user [SELECT Id FROM ContentDocument WHERE Id IN :photoDocIds WITH USER_MODE];
            }

        } catch (Exception e) {
            throw new AuraHandledException('Error deleting photo: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static Map<String,String> saveResumeAsPDF(Id contactId, String candidateName, String templateId) {
        System.debug('>> saveResumeAsPDF: contactId=' + contactId + ', tmpl=' + templateId);
        try {
            PageReference pdfPage;
            if (templateId == 'ResumeTemplateCleanPDF') {
                pdfPage = Page.ResumeTemplateCleanPDF;
                pdfPage.getParameters().put('contactId', contactId);
            } else {
                String vfPageName = RspStudioUtils.getVfPageForTemplate(templateId);
                pdfPage = new PageReference('/apex/' + vfPageName);
                pdfPage.getParameters().put('contactId',  contactId);
                pdfPage.getParameters().put('templateId', templateId);
                pdfPage.getParameters().put('renderAs',   'pdf');
            }
            
            System.debug('>> Generating PDF Content...');
            Blob pdfBlob;
            if (Test.isRunningTest()) {
                pdfBlob = Blob.valueOf('TEST');
            } else {
                pdfBlob = pdfPage.getContentAsPDF();
            }
            if (pdfBlob == null) throw new IllegalArgumentException('PDF Engine returned empty content.');
            System.debug('>> PDF Generated successfully. Size: ' + pdfBlob.size());

            String fileName = 'RSPB_Resume.pdf';

            System.debug('>> Inserting ContentVersion...');
            ContentVersion cv = new ContentVersion();
            cv.Title          = fileName;
            cv.PathOnClient   = fileName;
            cv.VersionData    = pdfBlob;
            cv.IsMajorVersion = true;
            insert as user cv;

            System.debug('>> Fetching ContentDocumentId for CV: ' + cv.Id);
            ContentVersion inserted = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE LIMIT 1];
            System.debug('>> Found DocId: ' + inserted.ContentDocumentId);

            System.debug('>> Linking document to Contact...');
            ContentDocumentLink cdl = new ContentDocumentLink();
            cdl.ContentDocumentId = inserted.ContentDocumentId;
            cdl.LinkedEntityId    = contactId;
            cdl.ShareType         = 'V';
            cdl.Visibility        = 'AllUsers';
            insert as user cdl;

            Map<String,String> res = new Map<String,String>();
            res.put('contentDocumentId', inserted.ContentDocumentId);
            res.put('fileName',          fileName);
            System.debug('>> Success returning result.');
            return res;

        } catch (Exception e) {
            System.debug('>> PDF ERROR: ' + e.getMessage());
            throw new AuraHandledException('PDF error: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static void sendResumeEmail(
        Id contactId, String toAddress, String subject,
        String body, String contentDocumentId
    ) {
        System.debug('── SEND EMAIL DEBUG ──');
        System.debug('ContactId: ' + contactId);
        System.debug('To: ' + toAddress);
        System.debug('DocId: ' + contentDocumentId);
        
        try {
            if (String.isBlank(toAddress)) {
                throw new AuraHandledException('Recipient email address is required.');
            }

            if (contactId != null && (contactId.getSObjectType() != Contact.SObjectType
                || !Schema.sObjectType.Contact.isAccessible())) {
                throw new AuraHandledException('You do not have access to this record.');
            }
            // The resume PDF must be a File the user can see
            List<ContentVersion> cvs = [
                SELECT ContentDocumentId
                FROM ContentVersion
                WHERE ContentDocumentId = :contentDocumentId
                AND IsLatest = true
                WITH USER_MODE
                LIMIT 1
            ];
            if (cvs.isEmpty()) {
                throw new AuraHandledException('PDF file not found in system.');
            }

            // Record the email (recipients are validated there) and send it in the background
            Id emailId = RspEmailSendJob.saveDraft(
                toAddress,
                String.isNotBlank(subject) ? subject : 'Resume',
                null,
                String.isNotBlank(body) ? body : 'Please find the attached resume.',
                new Set<Id>{ cvs[0].ContentDocumentId }
            );
            System.enqueueJob(new RspEmailSendJob(emailId, null));
        } catch (Exception e) {
            System.debug('EXCEPTION: ' + e.getMessage());
            throw new AuraHandledException(e.getMessage());
        }
    }
}
