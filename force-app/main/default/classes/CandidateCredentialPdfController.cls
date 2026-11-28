public with sharing class CandidateCredentialPdfController {
    public class CredentialWrapper {
        public String Credential_Name_c { get; set; }
        public String Status_c { get; set; }
        public String Credential_Type_c { get; set; }
        public String Issued_By_c { get; set; }
        public Date Issued_Date_c { get; set; }
        public Date Expiration_Date_c { get; set; }
        public String Verification_Method_c { get; set; }
        public String Comments_c { get; set; }
        /** The comments as formatted plain-text blocks; the page renders them with normal escaping. */
        public List<RspStudioUtils.RichTextBlock> commentBlocks { get; set; }
        public Boolean hasComments {
            get { return commentBlocks != null && !commentBlocks.isEmpty(); }
        }
    }

    public List<CredentialWrapper> creds { get; set; }
    public String candidateName { get; set; }
    
    public CandidateCredentialPdfController() {
        String idsParam = ApexPages.currentPage().getParameters().get('ids');
        String singleId = ApexPages.currentPage().getParameters().get('id');
        
        // Only valid record Ids from the URL are used (XSS / injection protection)
        List<String> credIds = new List<String>();
        for (Id i : RspStudioUtils.toIdList(String.isNotBlank(idsParam) ? idsParam : singleId)) {
            credIds.add(String.valueOf(i));
        }
        
        String objName = ResumeStudioConfig.getCredentialObjectName();
        
        if (!credIds.isEmpty() && Schema.getGlobalDescribe().containsKey(objName)) {
            List<String> targetFields = new List<String>{
                'Credential_Name__c', 'Status__c', 'Credential_Type__c',
                'Issued_By__c', 'Issued_Date__c', 'Expiration_Date__c',
                'Verification_Method__c', 'Comments__c', 'Contact__c'
            };
            
            // Fields the running user cannot read are left blank on the PDF instead of failing it
            Map<String, String> fMap = RspStudioUtils.readableFields(objName, ResumeStudioConfig.getSafeFieldMap(objName, targetFields));
            List<String> queryFields = new List<String>{'Id', 'CreatedDate'};
            queryFields.addAll(fMap.values());
            
            // For Contact__r.Name we need the relation name
            String contactRelation = '';
            if (fMap.containsKey('Contact__c')) {
                contactRelation = fMap.get('Contact__c').replace('__c', '__r.Name');
                queryFields.add(contactRelation);
            }

            // Object / field names were resolved against the Schema describe; escaped as defence in depth
            String query = 'SELECT ' + String.escapeSingleQuotes(String.join(queryFields, ', ')) + ' ' +
                           'FROM ' + String.escapeSingleQuotes(objName) + ' ' +
                           'WHERE Id IN :credIds ' +
                           'ORDER BY CreatedDate ASC';

            List<SObject> queriedCreds = Database.query(query, AccessLevel.USER_MODE);
            this.creds = new List<CredentialWrapper>();
            
            for (SObject rec : queriedCreds) {
                CredentialWrapper cw = new CredentialWrapper();
                cw.Credential_Name_c = fMap.containsKey('Credential_Name__c') ? (String)rec.get(fMap.get('Credential_Name__c')) : '';
                cw.Status_c = fMap.containsKey('Status__c') ? (String)rec.get(fMap.get('Status__c')) : '';
                cw.Credential_Type_c = fMap.containsKey('Credential_Type__c') ? (String)rec.get(fMap.get('Credential_Type__c')) : '';
                cw.Issued_By_c = fMap.containsKey('Issued_By__c') ? (String)rec.get(fMap.get('Issued_By__c')) : '';
                cw.Issued_Date_c = fMap.containsKey('Issued_Date__c') ? (Date)rec.get(fMap.get('Issued_Date__c')) : null;
                cw.Expiration_Date_c = fMap.containsKey('Expiration_Date__c') ? (Date)rec.get(fMap.get('Expiration_Date__c')) : null;
                cw.Verification_Method_c = fMap.containsKey('Verification_Method__c') ? (String)rec.get(fMap.get('Verification_Method__c')) : '';
                // Rich text is turned into plain-text blocks with formatting classes, so the page never outputs markup
                String comments = fMap.containsKey('Comments__c') ? (String)rec.get(fMap.get('Comments__c')) : '';
                cw.Comments_c = RspStudioUtils.sanitizeHtml(comments);
                cw.commentBlocks = RspStudioUtils.richTextBlocks(comments);
                
                this.creds.add(cw);
            }
            
            if (!queriedCreds.isEmpty() && contactRelation != '') {
                String relName = contactRelation.substringBefore('.Name');
                SObject cand = queriedCreds[0].getSObject(relName);
                this.candidateName = cand != null ? (String)cand.get('Name') : 'N/A';
            } else {
                this.candidateName = 'N/A';
            }
        } else {
            this.creds = new List<CredentialWrapper>();
            this.candidateName = 'N/A';
        }
    }
}