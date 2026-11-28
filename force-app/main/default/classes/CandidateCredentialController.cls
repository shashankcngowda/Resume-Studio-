public with sharing class CandidateCredentialController {
    @AuraEnabled(cacheable=true)
    public static List<Map<String, Object>> getCredentials(Id contactId) {
        String credObjName = ResumeStudioConfig.getCredentialObjectName();
        if (contactId == null || !ResumeStudioConfig.isObjectAvailable(credObjName)
            || !ResumeStudioConfig.getGlobalDescribeCached().get(credObjName).getDescribe().isAccessible()) {
            return new List<Map<String, Object>>();
        }

        List<String> targetFields = new List<String>{
            'Contact__c', 'Credential_Name__c', 'Status__c', 'Issued_By__c',
            'Issued_Date__c', 'Expiration_Date__c', 'Verification_Method__c',
            'Comments__c', 'Document_Id__c', 'Document_URL__c'
        };
        // Fields the running user cannot read are left out (returned as null) rather than failing the list
        Map<String, String> fMap = RspStudioUtils.readableFields(credObjName, ResumeStudioConfig.getSafeFieldMap(credObjName, targetFields));
        
        List<String> queryFields = new List<String>{'Id', 'CreatedDate'};
        queryFields.addAll(fMap.values());
        
        String contactField = fMap.get('Contact__c');
        if (contactField == null) return new List<Map<String, Object>>();
        
        String sortField = fMap.containsKey('Credential_Name__c') ? fMap.get('Credential_Name__c') : 'CreatedDate';
        
        // Object / field names are resolved against the Schema describe by ResumeStudioConfig; escaped as defence in depth
        String query = 'SELECT ' + String.escapeSingleQuotes(String.join(queryFields, ', '))
                     + ' FROM ' + String.escapeSingleQuotes(credObjName)
                     + ' WHERE ' + String.escapeSingleQuotes(contactField) + ' = :contactId'
                     + ' ORDER BY ' + String.escapeSingleQuotes(sortField) + ' ASC, CreatedDate DESC';

        List<SObject> records = Database.query(query, AccessLevel.USER_MODE);
        List<Map<String, Object>> results = new List<Map<String, Object>>();
        
        for (SObject rec : records) {
            Map<String, Object> safeMap = new Map<String, Object>();
            safeMap.put('Id', rec.Id);
            safeMap.put('CreatedDate', rec.get('CreatedDate'));
            for (String internalField : targetFields) {
                if (fMap.containsKey(internalField)) {
                    safeMap.put(internalField, rec.get(fMap.get(internalField)));
                } else {
                    safeMap.put(internalField, null);
                }
            }
            results.add(safeMap);
        }
        
        return results;
    }

    @AuraEnabled
    public static Map<String, String> generateCredentialPdf(Id credentialId, Id contactId) {
        String credObjName = ResumeStudioConfig.getCredentialObjectName();
        if (!ResumeStudioConfig.isObjectAvailable(credObjName))
            throw new AuraHandledException(credObjName + ' object is not available in this org.');
        try {
            List<String> targetFields = new List<String>{'Credential_Name__c', 'Document_Id__c'};
            Map<String, String> fMap = RspStudioUtils.readableFields(credObjName, ResumeStudioConfig.getSafeFieldMap(credObjName, targetFields));
            List<String> queryFields = new List<String>{'Id'};
            queryFields.addAll(fMap.values());
            
            String query = 'SELECT ' + String.escapeSingleQuotes(String.join(queryFields, ', '))
                + ' FROM ' + String.escapeSingleQuotes(credObjName) + ' WHERE Id = :credentialId LIMIT 1';
            List<SObject> creds = Database.query(query, AccessLevel.USER_MODE);
            
            if (creds.isEmpty()) throw new AuraHandledException('Credential not found.');
            SObject cred = creds[0];
            
            PageReference pdfPage = Page.CandidateCredentialPdf;
            pdfPage.getParameters().put('id', credentialId);
            
            Blob pdfBlob;
            if (Test.isRunningTest()) {
                pdfBlob = Blob.valueOf('Mock PDF Content');
            } else {
                pdfBlob = pdfPage.getContentAsPDF();
            }
            
            String credNameField = fMap.get('Credential_Name__c');
            String credName = (credNameField != null && cred.get(credNameField) != null) ? String.valueOf(cred.get(credNameField)) : '';
            String fileName = String.isNotBlank(credName)
                ? credName + '_Summary.pdf'
                : 'Credential_Summary.pdf';

            ContentVersion cv = new ContentVersion();
            cv.Title = fileName; cv.PathOnClient = fileName;
            cv.VersionData = pdfBlob; cv.IsMajorVersion = true;
            insert as user cv;

            ContentVersion insertedCv = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE LIMIT 1];
            Id contentDocId = insertedCv.ContentDocumentId;

            ContentDocumentLink cdlCred = new ContentDocumentLink();
            cdlCred.ContentDocumentId = contentDocId;
            cdlCred.LinkedEntityId    = credentialId;
            cdlCred.ShareType         = 'V';
            cdlCred.Visibility        = 'AllUsers';
            insert as user cdlCred;

            String docIdField = fMap.get('Document_Id__c');
            if (docIdField != null) {
                // Only the document id is written (the queried name field is not re-saved)
                SObject credUpdate = cred.getSObjectType().newSObject(cred.Id);
                credUpdate.put(docIdField, contentDocId);
                update as user credUpdate;
            }

            Map<String, String> result = new Map<String, String>();
            result.put('contentDocumentId', contentDocId);
            result.put('fileName', fileName);
            return result;
        } catch (Exception e) {
            throw new AuraHandledException('Error generating PDF: ' + e.getMessage());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3. Generate Combined Credential Base PDF (Stateful)
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static Map<String, String> generateCombinedCredentialPdf(List<Id> credentialIds, Id contactId, Id submissionId) {
        if (credentialIds == null || credentialIds.isEmpty()) {
            throw new AuraHandledException('No credentials selected.');
        }
        try {
            PageReference pdfPage = Page.CandidateCredentialPdf;
            pdfPage.getParameters().put('ids', String.join(credentialIds, ','));

            Blob pdfBlob;
            if (Test.isRunningTest()) {
                pdfBlob = Blob.valueOf('Mock Combined Credential PDF Content');
            } else {
                pdfBlob = pdfPage.getContentAsPDF();
            }

            // Draft persistence: store the PDF as a File on the Candidate Submission
            if (submissionId != null) {
                if (submissionId.getSObjectType() != Candidate_Submission__c.SObjectType
                    || !Schema.sObjectType.Candidate_Submission__c.isAccessible()) {
                    throw new AuraHandledException('You do not have permission to add files to this submission.');
                }
                Id docId = RspFileService.saveOnRecord(submissionId, 'Credentials.pdf', pdfBlob);
                Map<String, String> result = new Map<String, String>();
                result.put('fileName', 'Credentials.pdf');
                result.put('contentDocumentId', docId);
                return result;
            }

            ContentVersion cv = new ContentVersion();
            cv.Title = 'Credentials.pdf';
            cv.PathOnClient = 'Credentials.pdf';
            cv.VersionData = pdfBlob;
            cv.IsMajorVersion = true;
            insert as user cv;

            ContentVersion inserted = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE LIMIT 1];

            ContentDocumentLink cdl = new ContentDocumentLink();
            cdl.ContentDocumentId = inserted.ContentDocumentId;
            cdl.LinkedEntityId = contactId;
            cdl.ShareType = 'V';
            cdl.Visibility = 'AllUsers';
            insert as user cdl;

            Map<String, String> result = new Map<String, String>();
            result.put('fileName', cv.Title);
            result.put('contentDocumentId', inserted.ContentDocumentId);
            return result;
        } catch (Exception e) {
            throw new AuraHandledException('Error generating combined credential PDF: ' + e.getMessage());
        }
    }



    public class CredentialAttachment {
        @AuraEnabled public Id contentDocumentId;
        @AuraEnabled public Id linkedEntityId;
        @AuraEnabled public String title;
        @AuraEnabled public String fileExtension;
        @AuraEnabled public Integer contentSize;
        @AuraEnabled public String credentialName;
    }

    @AuraEnabled(cacheable=true)
    public static List<CredentialAttachment> getCredentialAttachments(List<Id> credentialIds) {
        List<CredentialAttachment> results = new List<CredentialAttachment>();
        if (credentialIds == null || credentialIds.isEmpty()) return results;
        
        Map<Id, String> credNames = new Map<Id, String>();
        String credObjName = ResumeStudioConfig.getCredentialObjectName();
        if (ResumeStudioConfig.isObjectAvailable(credObjName)
            && ResumeStudioConfig.getGlobalDescribeCached().get(credObjName).getDescribe().isAccessible()) {
            String credNameField = RspStudioUtils.readableFields(credObjName,
                ResumeStudioConfig.getSafeFieldMap(credObjName, new List<String>{ 'Credential_Name__c' })).get('Credential_Name__c');
            if (credNameField != null) {
                String nameQuery = 'SELECT Id, ' + String.escapeSingleQuotes(credNameField)
                    + ' FROM ' + String.escapeSingleQuotes(credObjName) + ' WHERE Id IN :credentialIds';
                for (SObject c : Database.query(nameQuery, AccessLevel.USER_MODE)) {
                    credNames.put((Id) c.get('Id'), c.get(credNameField) != null ? String.valueOf(c.get(credNameField)) : '');
                }
            }
        }
        
        List<ContentDocumentLink> links = [
            SELECT ContentDocumentId, LinkedEntityId, ContentDocument.Title, ContentDocument.FileExtension, ContentDocument.ContentSize
            FROM ContentDocumentLink 
            WHERE LinkedEntityId IN :credentialIds AND ContentDocument.FileType = 'PDF'
            WITH USER_MODE
            ORDER BY ContentDocument.CreatedDate DESC
        ];
        
        for (ContentDocumentLink link : links) {
            CredentialAttachment att = new CredentialAttachment();
            att.contentDocumentId = link.ContentDocumentId;
            att.linkedEntityId = link.LinkedEntityId;
            att.title = link.ContentDocument.Title;
            att.fileExtension = link.ContentDocument.FileExtension;
            att.contentSize = link.ContentDocument.ContentSize;
            att.credentialName = credNames.get(link.LinkedEntityId);
            results.add(att);
        }
        return results;
    }
}