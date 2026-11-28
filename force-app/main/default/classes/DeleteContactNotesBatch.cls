public with sharing class DeleteContactNotesBatch implements Database.Batchable<SObject> {
    
    private String objectType;
    
    /**
     * Constructor to specify which object to delete (Note, Attachment, or ContentDocumentLink)
     * @param objectType The type of object to delete: 'Note', 'Attachment', or 'ContentDocumentLink'
     */
    public DeleteContactNotesBatch(String objectType) {
        if (objectType != 'Note' && objectType != 'Attachment' && objectType != 'ContentDocumentLink') {
            throw new IllegalArgumentException('Invalid objectType. Must be Note, Attachment, or ContentDocumentLink');
        }
        this.objectType = objectType;
    }
    
    /**
     * Start method - Query all Notes or Attachments related to Contacts
     * @param BC BatchableContext
     * @return Database.QueryLocator
     */
    public Database.QueryLocator start(Database.BatchableContext BC) {
        String query;
        
        if (objectType == 'Note') {
            query = 'SELECT Id FROM Note';
        } else if (objectType == 'Attachment') {
            query = 'SELECT Id FROM Attachment';
        } else if (objectType == 'ContentDocumentLink') {
            query = 'SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId IN (SELECT Id FROM Contact)';
        } else {
            throw new IllegalArgumentException('Invalid objectType. Must be Note, Attachment, or ContentDocumentLink');
        }
        
        System.debug('Starting batch for ' + objectType + ' deletion from all Contacts');
        return Database.getQueryLocator(query, AccessLevel.USER_MODE);
    }
    
    /**
     * Execute method - Delete records in batches
     * @param BC BatchableContext
     * @param scope List of records to process
     */
    public void execute(Database.BatchableContext BC, List<SObject> scope) {
        try {
            if (objectType == 'ContentDocumentLink') {
                // For Files, we need to delete ContentDocuments
                Set<Id> contentDocIds = new Set<Id>();
                for (SObject record : scope) {
                    ContentDocumentLink cdl = (ContentDocumentLink)record;
                    contentDocIds.add(cdl.ContentDocumentId);
                }
                
                if (!contentDocIds.isEmpty()) {
                    List<ContentDocument> contentDocs = [SELECT Id FROM ContentDocument WHERE Id IN :contentDocIds WITH USER_MODE];
                    delete as user contentDocs;
                    System.debug('Successfully deleted ' + contentDocs.size() + ' ContentDocuments');
                }
            } else {
                delete as user scope;
                System.debug('Successfully deleted ' + scope.size() + ' ' + objectType + ' records');
            }
        } catch (DmlException e) {
            System.debug('DML Error deleting ' + objectType + ' records: ' + e.getMessage());
            // Log error but continue processing other batches
        } catch (Exception e) {
            System.debug('Error deleting ' + objectType + ' records: ' + e.getMessage());
        }
    }
    
    /**
     * Finish method - Called when batch job completes
     * @param BC BatchableContext
     */
    public void finish(Database.BatchableContext BC) {
        System.debug('Batch job completed for ' + objectType);
        
        // Query the AsyncApexJob to get job details
        AsyncApexJob job = [
            SELECT Id, Status, NumberOfErrors, JobItemsProcessed, TotalJobItems, CreatedDate
            FROM AsyncApexJob
            WHERE Id = :BC.getJobId()
            WITH USER_MODE
        ];
        
        System.debug('Job Status: ' + job.Status);
        System.debug('Total Batches Processed: ' + job.JobItemsProcessed + '/' + job.TotalJobItems);
        System.debug('Number of Errors: ' + job.NumberOfErrors);
    }
}