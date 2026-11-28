public with sharing class CandidateReferencePdfController {
    public List<Map<String, Object>> refs { get; set; }
    public String candidateName { get; set; }
    
    public class FieldConfig {
        public String label { get; set; }
        public String apiName { get; set; }
        public Boolean isRichText { get; set; }
        
        public FieldConfig(String label, String apiName, Boolean isRichText) {
            this.label = label;
            this.apiName = apiName;
            this.isRichText = isRichText;
        }
    }
    
    public List<FieldConfig> leftColFields { get; set; }
    public List<FieldConfig> rightColFields { get; set; }
    public List<FieldConfig> fullWidthFields { get; set; }
    
    public CandidateReferencePdfController() {
        String idsParam = ApexPages.currentPage().getParameters().get('ids');
        String singleId = ApexPages.currentPage().getParameters().get('id');
        
        // Only valid record Ids from the URL are used (XSS / injection protection)
        List<String> refIds = new List<String>();
        for (Id i : RspStudioUtils.toIdList(String.isNotBlank(idsParam) ? idsParam : singleId)) {
            refIds.add(String.valueOf(i));
        }
        
        this.leftColFields = new List<FieldConfig>();
        this.rightColFields = new List<FieldConfig>();
        this.fullWidthFields = new List<FieldConfig>();
        
        String objName = ResumeStudioConfig.getCandidateReferenceObjectName();
                         
        if (!refIds.isEmpty() && Schema.getGlobalDescribe().containsKey(objName)) {
            
            // 1. Load dynamic fields from Metadata
            List<Reference_PDF_Field__mdt> mdts = new List<Reference_PDF_Field__mdt>();
            try {
                mdts = [
                    SELECT MasterLabel, Field_API_Name__c, Column_Placement__c, Order__c, Is_Rich_Text__c 
                    FROM Reference_PDF_Field__mdt
                    WITH USER_MODE
                    ORDER BY Order__c ASC LIMIT 1000
                ];
            } catch (Exception e) {
                // If metadata is missing or not deployed yet, degrade gracefully
            }
            
            // We still need baseline fields for the header to work properly
            List<String> targetFields = new List<String>{
                'Candidate__c', 'Reference_First_Name__c', 'Reference_Last_Name__c',
                'Supervision_Start_Date__c', 'Supervision_End_Date__c', 'Under_Supervision_Current__c'
            };
            
            for (Reference_PDF_Field__mdt mdt : mdts) {
                if (String.isNotBlank(mdt.Field_API_Name__c)) {
                    if (!targetFields.contains(mdt.Field_API_Name__c)) {
                        targetFields.add(mdt.Field_API_Name__c);
                    }
                    
                    FieldConfig fc = new FieldConfig(mdt.MasterLabel, mdt.Field_API_Name__c, mdt.Is_Rich_Text__c);
                    if (mdt.Column_Placement__c == 'Left') {
                        this.leftColFields.add(fc);
                    } else if (mdt.Column_Placement__c == 'Right') {
                        this.rightColFields.add(fc);
                    } else if (mdt.Column_Placement__c == 'Full Width') {
                        this.fullWidthFields.add(fc);
                    }
                }
            }
            
            // Fields the running user cannot read are left blank on the PDF instead of failing it
            Map<String, String> fMap = RspStudioUtils.readableFields(objName, ResumeStudioConfig.getSafeFieldMap(objName, targetFields));
            
            Set<String> uniqueQueryFields = new Set<String>{'Id'};
            for (String val : fMap.values()) {
                if (String.isNotBlank(val)) {
                    uniqueQueryFields.add(val);
                }
            }
            
            // For Candidate__r.Name we need the relation name
            String candRelation = '';
            if (fMap.containsKey('Candidate__c')) {
                candRelation = fMap.get('Candidate__c').replace('__c', '__r.Name');
                uniqueQueryFields.add(candRelation);
            }

            List<String> queryFields = new List<String>(uniqueQueryFields);
            // Object / field names were resolved against the Schema describe; escaped as defence in depth
            String query = 'SELECT ' + String.escapeSingleQuotes(String.join(queryFields, ', ')) + ' ' +
                           'FROM ' + String.escapeSingleQuotes(objName) + ' ' +
                           'WHERE Id IN :refIds ' +
                           'ORDER BY LastModifiedDate DESC';

            List<SObject> queriedRefs = Database.query(query, AccessLevel.USER_MODE);
            this.refs = new List<Map<String, Object>>();
            
            for (SObject rec : queriedRefs) {
                Map<String, Object> safeMap = new Map<String, Object>();
                for (String internalField : targetFields) {
                    Object val = null;
                    String actualField = fMap.get(internalField);
                    
                    if (String.isNotBlank(actualField)) {
                        try {
                            val = rec.get(actualField);
                        } catch (Exception ex) {
                            val = null;
                        }
                        
                        // Automatically format Date fields for display
                        if (val != null && val instanceof Date) {
                            Date d = (Date)val;
                            String m = d.month() < 10 ? '0' + d.month() : String.valueOf(d.month());
                            String day = d.day() < 10 ? '0' + d.day() : String.valueOf(d.day());
                            val = m + '/' + day + '/' + d.year();
                        } else if (val != null && val instanceof Datetime) {
                            val = ((Datetime)val).format('MM/dd/yyyy');
                        }
                    }
                    
                    if (val == null) {
                        val = '';
                    }
                    safeMap.put(internalField, val);
                }
                
                // Manually construct the composite Supervision_Period__c string
                String supStart = String.valueOf(safeMap.get('Supervision_Start_Date__c'));
                String supEnd = '';
                
                if (safeMap.get('Under_Supervision_Current__c') == true) {
                    supEnd = 'Current';
                } else {
                    supEnd = String.valueOf(safeMap.get('Supervision_End_Date__c'));
                }
                
                String supPeriod = '';
                if (String.isNotBlank(supStart)) {
                    supPeriod = supStart + ' - ' + supEnd;
                }
                
                safeMap.put('Supervision_Period__c', supPeriod);
                
                this.refs.add(safeMap);
            }
            
            if (!queriedRefs.isEmpty() && candRelation != '') {
                String relName = candRelation.substringBefore('.Name');
                SObject cand = queriedRefs[0].getSObject(relName);
                this.candidateName = cand != null ? (String)cand.get('Name') : 'N/A';
            } else {
                this.candidateName = 'N/A';
            }
        } else {
            this.refs = new List<Map<String, Object>>();
            this.candidateName = 'N/A';
        }
    }
}