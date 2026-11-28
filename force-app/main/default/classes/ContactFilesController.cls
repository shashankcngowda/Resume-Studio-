public with sharing class ContactFilesController {

    // Configurable default list — only RSP-owned objects.
    // Subscriber orgs may override via the configuredRelatedLists property on the LWC.
    private static final List<String> DEFAULT_RELATED_OBJECTS = new List<String>{
        'Candidate_Submission__c'
    };

    // Lookup field map for RSP-owned objects (auto-resolved for all others)
    private static final Map<String, String> LOOKUP_FIELD_MAP = new Map<String, String>{
        'Candidate_Submission__c' => 'Candidate__c'
    };

    @AuraEnabled
    public static Id createQuickSubmission(Id contactId) {
        try {
            Contact con = [SELECT Name FROM Contact WHERE Id = :contactId WITH USER_MODE LIMIT 1];
            SObject sub = Schema.getGlobalDescribe().get('Candidate_Submission__c').newSObject();
            Map<String, Schema.RecordTypeInfo> rtMap = Schema.getGlobalDescribe().get('Candidate_Submission__c').getDescribe().getRecordTypeInfosByDeveloperName();
            if (rtMap.containsKey('Quick_Submission')) {
                sub.put('RecordTypeId', rtMap.get('Quick_Submission').getRecordTypeId());
            }
            sub.put('Candidate__c', contactId);
            sub.put('Name', con.Name + ' - Submission');
            insert as user sub;
            return sub.Id;
        } catch (Exception e) {
            throw new AuraHandledException('Failed to create Candidate Submission: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static void deleteQuickSubmission(Id submissionId) {
        try {
            if (submissionId != null) {
                Database.delete(submissionId, true, AccessLevel.USER_MODE);
            }
        } catch (Exception e) {
            System.debug('Failed to delete submission: ' + e.getMessage());
        }
    }

    @AuraEnabled(cacheable=true)
    public static List<GroupWrapper> getRelatedFiles(Id contactId, String configuredRelatedLists) {
        List<GroupWrapper> result = new List<GroupWrapper>();
        if (String.isBlank(contactId)) return result;

        // Determine which objects to query
        List<String> objectsToQuery = new List<String>();
        if (!String.isBlank(configuredRelatedLists)) {
            for (String s : configuredRelatedLists.split(',')) {
                objectsToQuery.add(s.trim());
            }
        } else {
            objectsToQuery = DEFAULT_RELATED_OBJECTS;
        }

        Map<Id, String> entityIdToGroup = new Map<Id, String>();
        Map<String, GroupWrapper> groupMap = new Map<String, GroupWrapper>();
        Map<String, Schema.SObjectType> globalDescribe = Schema.getGlobalDescribe();

        // 1. Always add Contact itself first
        Contact con = [SELECT Name FROM Contact WHERE Id = :contactId WITH USER_MODE LIMIT 1];

        GroupWrapper contactGroup = new GroupWrapper();
        contactGroup.groupName     = 'Contact';
        contactGroup.groupLabel    = 'Contact';
        contactGroup.fileCount     = 0;
        contactGroup.records       = new List<RecordWrapper>();

        RecordWrapper conRec = new RecordWrapper();
        conRec.recordId       = contactId;
        conRec.objectApiName  = 'Contact';
        conRec.recordName     = con.Name;
        conRec.files          = new List<FileWrapper>();
        contactGroup.records.add(conRec);
        groupMap.put('Contact', contactGroup);
        entityIdToGroup.put(contactId, 'Contact');

        // 2. Iterate over configured related objects
        for (String objName : objectsToQuery) {
            Schema.SObjectType childType = globalDescribe.get(objName);
            if (childType == null) continue;

            Schema.DescribeSObjectResult childDescribe = childType.getDescribe();
            String groupLabel   = childDescribe.getLabelPlural();
            String childApiName = childDescribe.getName();
            Map<String, Schema.SObjectField> fieldMap = childDescribe.fields.getMap();

            // Resolve lookup field
            String lookupField = LOOKUP_FIELD_MAP.containsKey(childApiName)
                ? LOOKUP_FIELD_MAP.get(childApiName)
                : resolveLookupField(childDescribe);
            // Only a real field of the object (describe name) may reach the query
            if (String.isBlank(lookupField) || !fieldMap.containsKey(lookupField)) continue;
            lookupField = fieldMap.get(lookupField).getDescribe().getName();

            // Resolve name field
            String nameField = 'Id';
            if (fieldMap.containsKey('Name'))        nameField = 'Name';
            else if (fieldMap.containsKey('CaseNumber'))  nameField = 'CaseNumber';
            else if (fieldMap.containsKey('Subject'))     nameField = 'Subject';
            else if (fieldMap.containsKey('Title'))       nameField = 'Title';

            // Create the group (even if 0 records)
            GroupWrapper gw = new GroupWrapper();
            gw.groupName  = childApiName;
            gw.groupLabel = groupLabel;
            gw.fileCount  = 0;
            gw.records    = new List<RecordWrapper>();
            groupMap.put(childApiName, gw);

            // Dynamic SOQL: object / field names come from the describe, the Contact Id is a bind variable
            String query = 'SELECT Id, ' + nameField
                + ' FROM ' + childApiName
                + ' WHERE ' + lookupField + ' = :contactId LIMIT 100';
            try {
                for (SObject record : Database.queryWithBinds(query, new Map<String, Object>{ 'contactId' => contactId }, AccessLevel.USER_MODE)) {
                    Id   rId   = (Id)record.get('Id');
                    String rName = String.valueOf(record.get(nameField));
                    entityIdToGroup.put(rId, childApiName);

                    RecordWrapper rw = new RecordWrapper();
                    rw.recordId      = rId;
                    rw.objectApiName = childApiName;
                    rw.recordName    = rName;
                    rw.files         = new List<FileWrapper>();
                    gw.records.add(rw);
                }
            } catch (Exception e) {
                System.debug('Error querying ' + childApiName + ': ' + e.getMessage());
            }
        }

        // 3. Fetch all ContentDocumentLinks for all entity IDs
        if (!entityIdToGroup.isEmpty()) {
            List<ContentDocumentLink> links = [
                SELECT ContentDocumentId, LinkedEntityId,
                       ContentDocument.Title, ContentDocument.FileExtension,
                       ContentDocument.ContentSize, ContentDocument.LatestPublishedVersionId
                FROM ContentDocumentLink
                WHERE LinkedEntityId IN :entityIdToGroup.keySet()
                WITH USER_MODE
            ];

            for (ContentDocumentLink link : links) {
                Id     eId      = link.LinkedEntityId;
                String groupKey = entityIdToGroup.get(eId);
                if (groupMap.containsKey(groupKey)) {
                    GroupWrapper gw = groupMap.get(groupKey);
                    gw.fileCount++;
                    for (RecordWrapper rw : gw.records) {
                        if (rw.recordId == eId) {
                            FileWrapper fw = new FileWrapper();
                            fw.contentDocumentId = link.ContentDocumentId;
                            fw.contentVersionId  = link.ContentDocument.LatestPublishedVersionId;
                            fw.title             = link.ContentDocument.Title;
                            fw.fileExtension     = link.ContentDocument.FileExtension;
                            fw.contentSize       = link.ContentDocument.ContentSize;
                            rw.files.add(fw);
                            break;
                        }
                    }
                }
            }
        }

        // 4. Sort descending by fileCount (bubble sort - safe for small lists)
        List<GroupWrapper> sorted = groupMap.values();
        for (Integer i = 0; i < sorted.size(); i++) {
            for (Integer j = i + 1; j < sorted.size(); j++) {
                if (sorted[j].fileCount > sorted[i].fileCount) {
                    GroupWrapper tmp = sorted[i];
                    sorted[i] = sorted[j];
                    sorted[j] = tmp;
                }
            }
        }
        return sorted;
    }

    private static String resolveLookupField(Schema.DescribeSObjectResult sObjectDescribe) {
        for (Schema.SObjectField field : sObjectDescribe.fields.getMap().values()) {
            Schema.DescribeFieldResult dfr = field.getDescribe();
            if (dfr.getType() == Schema.DisplayType.Reference) {
                for (Schema.SObjectType ref : dfr.getReferenceTo()) {
                    if (ref.getDescribe().getName() == 'Contact') {
                        return dfr.getName();
                    }
                }
            }
        }
        return '';
    }

    @AuraEnabled
    public static String getFileBase64(Id contentVersionId) {
        try {
            ContentVersion cv = [
                SELECT VersionData
                FROM ContentVersion
                WHERE Id = :contentVersionId
                WITH USER_MODE
                LIMIT 1
            ];
            return EncodingUtil.base64Encode(cv.VersionData);
        } catch (Exception e) {
            throw new AuraHandledException('Error fetching file: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static Map<Id, String> getFilesBase64(List<Id> contentVersionIds) {
        try {
            Map<Id, String> base64Map = new Map<Id, String>();
            for(ContentVersion cv : [
                SELECT Id, VersionData
                FROM ContentVersion
                WHERE Id IN :contentVersionIds
                WITH USER_MODE
            ]) {
                base64Map.put(cv.Id, EncodingUtil.base64Encode(cv.VersionData));
            }
            return base64Map;
        } catch (Exception e) {
            throw new AuraHandledException('Error fetching files: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static Id saveMergedPdf(String base64Data, Id linkedEntityId, String title) {
        try {
            List<Id> ids = saveMergedPdfs(
                new List<Map<String, String>>{ new Map<String, String>{ 'base64' => base64Data, 'title' => title } },
                linkedEntityId);
            return ids.isEmpty() ? null : ids[0];
        } catch (Exception e) {
            throw new AuraHandledException('Error saving merged PDF: ' + e.getMessage());
        }
    }

    /**
     * Saves several merged PDFs in bulk: one query, one ContentVersion insert and one link insert.
     * Each entry is a map with 'base64' (file data) and 'title'; entries without data are skipped.
     * A PDF whose title is already linked to the record is saved as a new version of that file.
     * When a title repeats in the batch, the last entry wins (as a later save would have versioned it).
     */
    public static List<Id> saveMergedPdfs(List<Map<String, String>> pdfs, Id linkedEntityId) {
        List<Id> result = new List<Id>();
        if (pdfs == null || pdfs.isEmpty()) return result;

        Map<String, String> dataByTitle = new Map<String, String>();
        for (Map<String, String> pdf : pdfs) {
            if (pdf == null || String.isBlank(pdf.get('base64'))) continue;
            String t = String.isNotBlank(pdf.get('title')) ? pdf.get('title') : 'Merged_Documents';
            dataByTitle.put(t, pdf.get('base64'));
        }
        if (dataByTitle.isEmpty()) return result;

        // Existing files on the record, matched case-insensitively by title (as the SOQL comparison is)
        Map<String, Id> existingDocByTitle = new Map<String, Id>();
        if (linkedEntityId != null) {
            Set<String> docTitles = dataByTitle.keySet();
            for (ContentDocumentLink l : [
                SELECT ContentDocumentId, ContentDocument.Title
                FROM ContentDocumentLink
                WHERE LinkedEntityId = :linkedEntityId AND ContentDocument.Title IN :docTitles
                WITH USER_MODE
            ]) {
                String key = l.ContentDocument.Title.toLowerCase();
                if (!existingDocByTitle.containsKey(key)) existingDocByTitle.put(key, l.ContentDocumentId);
            }
        }

        List<ContentVersion> cvs = new List<ContentVersion>();
        for (String t : dataByTitle.keySet()) {
            ContentVersion cv = new ContentVersion(
                Title        = t,
                PathOnClient = t + '.pdf',
                VersionData  = EncodingUtil.base64Decode(dataByTitle.get(t))
            );
            Id existingDocId = existingDocByTitle.get(t.toLowerCase());
            if (existingDocId != null) cv.ContentDocumentId = existingDocId;
            cvs.add(cv);
        }
        insert as user cvs;

        Set<Id> newFileVersionIds = new Set<Id>();
        for (ContentVersion cv : cvs) {
            result.add(cv.Id);
            if (cv.ContentDocumentId == null) newFileVersionIds.add(cv.Id);
        }

        // Link the brand-new files to the record (new versions of existing files are already linked)
        if (linkedEntityId != null && !newFileVersionIds.isEmpty()) {
            List<ContentDocumentLink> links = new List<ContentDocumentLink>();
            for (ContentVersion cv : [SELECT ContentDocumentId FROM ContentVersion WHERE Id IN :newFileVersionIds WITH USER_MODE]) {
                links.add(new ContentDocumentLink(
                    ContentDocumentId = cv.ContentDocumentId,
                    LinkedEntityId    = linkedEntityId,
                    ShareType         = 'V',
                    Visibility        = 'AllUsers'
                ));
            }
            insert as user links;
        }
        return result;
    }

    @AuraEnabled(cacheable=false)
    public static Id getExistingDocumentVersion(Id linkedEntityId, String title) {
        if (linkedEntityId == null || String.isBlank(title)) {
            return null;
        }
        try {
            List<ContentDocumentLink> links = [
                SELECT ContentDocument.LatestPublishedVersionId 
                FROM ContentDocumentLink 
                WHERE LinkedEntityId = :linkedEntityId 
                AND ContentDocument.Title = :title
                WITH USER_MODE
                LIMIT 1
            ];
            if (!links.isEmpty()) {
                return links[0].ContentDocument.LatestPublishedVersionId;
            }
            return null;
        } catch (Exception e) {
            return null;
        }
    }

    public class GroupWrapper {
        @AuraEnabled public String          groupName;
        @AuraEnabled public String          groupLabel;
        @AuraEnabled public Integer         fileCount;
        @AuraEnabled public List<RecordWrapper> records;
    }

    public class RecordWrapper {
        @AuraEnabled public Id              recordId;
        @AuraEnabled public String          objectApiName;
        @AuraEnabled public String          recordName;
        @AuraEnabled public List<FileWrapper>  files;
    }

    public class FileWrapper {
        @AuraEnabled public Id     contentDocumentId;
        @AuraEnabled public Id     contentVersionId;
        @AuraEnabled public String title;
        @AuraEnabled public String fileExtension;
        @AuraEnabled public Integer contentSize;
    }

    @AuraEnabled
    public static List<Map<String, String>> getRecordDetails(Id recordId, String objectApiName, String fields) {
        List<Map<String, String>> results = new List<Map<String, String>>();
        try {
            Map<String, Schema.SObjectType> globalDescribe = Schema.getGlobalDescribe();
            Schema.SObjectType sObjectType = globalDescribe.get(objectApiName);
            if (sObjectType == null) return results;

            Schema.DescribeSObjectResult describeResult = sObjectType.getDescribe();
            Map<String, Schema.SObjectField> fieldMap = describeResult.fields.getMap();

            List<String> validFields = new List<String>();
            for (String f : fields.split(',')) {
                String cleanF = f.trim();
                // Handle standard/custom field differences gracefully
                for (String fieldName : fieldMap.keySet()) {
                    if (fieldName.equalsIgnoreCase(cleanF)) {
                        validFields.add(fieldName);
                        break;
                    }
                }
            }
            if (validFields.isEmpty()) validFields.add('Id');

            // Object and field names are the describe names validated above; the record Id is a bind variable
            String query = 'SELECT ' + String.join(validFields, ',') + ' FROM ' + describeResult.getName() + ' WHERE Id = :recordId LIMIT 1';
            SObject record = Database.queryWithBinds(query, new Map<String, Object>{ 'recordId' => recordId }, AccessLevel.USER_MODE)[0];

            for (String f : validFields) {
                Schema.DescribeFieldResult dfr = fieldMap.get(f).getDescribe();
                Map<String, String> entry = new Map<String, String>();
                entry.put('label', dfr.getLabel());
                Object val = record.get(f);
                entry.put('value', val == null ? '-' : String.valueOf(val));
                results.add(entry);
            }
        } catch (Exception e) {
            System.debug('Error getting record details: ' + e.getMessage());
        }
        return results;
    }

    @AuraEnabled
    public static List<Map<String, String>> searchContacts(String searchTerm) {
        try {
            String searchKey = '%' + searchTerm + '%';
            List<Contact> contacts = [
                SELECT Id, Name
                FROM Contact
                WHERE Name LIKE :searchKey
                WITH USER_MODE
                ORDER BY Name
                LIMIT 10
            ];
            List<Map<String, String>> result = new List<Map<String, String>>();
            for (Contact c : contacts) {
                Map<String, String> entry = new Map<String, String>();
                entry.put('id', c.Id);
                entry.put('name', c.Name);
                result.add(entry);
            }
            return result;
        } catch (Exception e) {
            throw new AuraHandledException('Error searching contacts: ' + e.getMessage());
        }
    }

    public class FinalizeSubmissionQueueable implements System.Queueable {
        private Id targetId;
        private Id accountManagerId;
        private String masterB64;
        private List<Map<String, String>> categoriesList;

        public FinalizeSubmissionQueueable(Id targetId, Id accountManagerId, String masterB64, List<Map<String, String>> categoriesList) {
            this.targetId = targetId;
            this.accountManagerId = accountManagerId;
            this.masterB64 = masterB64;
            this.categoriesList = categoriesList;
        }

        public void execute(QueueableContext context) {
            try {
                // Hand every PDF to one bulk save (one insert); entries without data are skipped there
                List<Map<String, String>> pdfs = new List<Map<String, String>>();
                if (String.isNotBlank(masterB64)) {
                    pdfs.add(new Map<String, String>{ 'base64' => masterB64, 'title' => 'Master_Merged_Document' });
                }
                if (categoriesList != null) {
                    pdfs.addAll(categoriesList);
                }
                List<Id> contentVersionIds = ContactFilesController.saveMergedPdfs(pdfs, targetId);
                if (accountManagerId != null) {
                    ContactFilesController.finalizeSubmission(targetId, accountManagerId);
                    ContactFilesController.sendEmailNotification(targetId, accountManagerId, contentVersionIds);
                }
            } catch (Exception e) {
                System.debug('Error in FinalizeSubmissionQueueable: ' + e.getMessage());
            }
        }
    }

    public static void sendEmailNotification(Id targetId, Id accountManagerId, List<Id> contentVersionIds) {
        try {
            List<EmailTemplate> templates = [SELECT Id FROM EmailTemplate WHERE DeveloperName = 'Candidate_Submission_Notification' WITH USER_MODE LIMIT 1];
            if (templates.isEmpty()) {
                System.debug('Email template not found.');
                return;
            }
            
            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            mail.setTemplateId(templates[0].Id);
            mail.setTargetObjectId(accountManagerId);
            mail.setWhatId(targetId);
            mail.setSaveAsActivity(false); // Don't create an activity if not needed, or true if preferred
            
            if (contentVersionIds != null && !contentVersionIds.isEmpty()) {
                mail.setEntityAttachments(contentVersionIds);
            }
            
            Messaging.sendEmail(new Messaging.SingleEmailMessage[] { mail });
        } catch (Exception e) {
            System.debug('Error sending email: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static void enqueueFinalizeSubmission(Id targetId, Id submissionId, Id accountManagerId, String masterB64, List<Map<String, String>> categoriesList) {
        try {
            System.enqueueJob(new FinalizeSubmissionQueueable(targetId, accountManagerId, masterB64, categoriesList));
        } catch (Exception e) {
            throw new AuraHandledException('Error enqueueing submission: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static void finalizeSubmission(Id submissionId, Id accountManagerId) {
        try {
            Candidate_Submission__c sub = new Candidate_Submission__c(Id = submissionId);
            sub.Account_Manager__c = accountManagerId;
            update as user sub;
        } catch (Exception e) {
            throw new AuraHandledException('Error finalizing submission: ' + e.getMessage());
        }
    }
}