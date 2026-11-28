public with sharing class ContactNotesAttachmentsDeleter {
    
    /**
     * Deletes all Notes from all Contacts using batch processing
     * @param batchSize Number of records to process per batch (default: 200)
     * @return Batch job ID
     */
    public static Id deleteAllNotes(Integer batchSize) {
        DeleteContactNotesBatch batch = new DeleteContactNotesBatch('Note');
        return Database.executeBatch(batch, batchSize);
    }
    
    /**
     * Deletes all Notes from all Contacts using default batch size
     * @return Batch job ID
     */
    public static Id deleteAllNotes() {
        return deleteAllNotes(200);
    }
    
    /**
     * Deletes all Attachments from all Contacts using batch processing
     * @param batchSize Number of records to process per batch (default: 200)
     * @return Batch job ID
     */
    public static Id deleteAllAttachments(Integer batchSize) {
        DeleteContactNotesBatch batch = new DeleteContactNotesBatch('Attachment');
        return Database.executeBatch(batch, batchSize);
    }
    
    /**
     * Deletes all Attachments from all Contacts using default batch size
     * @return Batch job ID
     */
    public static Id deleteAllAttachments() {
        return deleteAllAttachments(200);
    }
    
    /**
     * Deletes all Files (ContentDocuments) from all Contacts using batch processing
     * @param batchSize Number of records to process per batch (default: 200)
     * @return Batch job ID
     */
    public static Id deleteAllFiles(Integer batchSize) {
        DeleteContactNotesBatch batch = new DeleteContactNotesBatch('ContentDocumentLink');
        return Database.executeBatch(batch, batchSize);
    }
    
    /**
     * Deletes all Files (ContentDocuments) from all Contacts using default batch size
     * @return Batch job ID
     */
    public static Id deleteAllFiles() {
        return deleteAllFiles(200);
    }
    
    /**
     * Deletes all Notes, Attachments, and Files from all Contacts
     * @return Map of object type to batch job ID
     */
    public static Map<String, Id> deleteAllNotesAttachmentsAndFiles() {
        Map<String, Id> jobIds = new Map<String, Id>();
        
        jobIds.put('Notes', deleteAllNotes());
        jobIds.put('Attachments', deleteAllAttachments());
        jobIds.put('Files', deleteAllFiles());
        
        return jobIds;
    }
    
    /**
     * Gets the status of a batch job
     * @param jobId The batch job ID
     * @return AsyncApexJob record with job details
     */
    public static AsyncApexJob getBatchJobStatus(Id jobId) {
        return [
            SELECT Id, Status, NumberOfErrors, JobItemsProcessed, TotalJobItems, 
                   CreatedDate, CompletedDate, ExtendedStatus
            FROM AsyncApexJob
            WHERE Id = :jobId
            WITH USER_MODE
        ];
    }
    
    /**
     * Gets the count of Notes, Attachments, and Files for all Contacts
     * @return Map of object type to count
     */
    public static Map<String, Integer> getContactNotesAttachmentsCount() {
        Map<String, Integer> counts = new Map<String, Integer>();
        
        counts.put('Notes', [SELECT COUNT() FROM Note WITH USER_MODE LIMIT 50000]);
        counts.put('Attachments', [SELECT COUNT() FROM Attachment WITH USER_MODE LIMIT 50000]);
        counts.put('Files', [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId IN (SELECT Id FROM Contact) WITH USER_MODE]);
        
        return counts;
    }
}