public with sharing class ConfidentialInfoPdfController {
    public Contact candidate { get; set; }
    public List<ConfidentialFieldWrapper> fields { get; set; }

    public class ConfidentialFieldWrapper {
        public String label { get; set; }
        public String value { get; set; }
        
        public ConfidentialFieldWrapper(String label, String value) {
            this.label = label;
            this.value = value;
        }
    }

    public String pageHeading { get; set; }

    public ConfidentialInfoPdfController() {
        Id candidateId = ApexPages.currentPage().getParameters().get('candidateId');
        String stageKey = ApexPages.currentPage().getParameters().get('stageKey');
        if (String.isBlank(stageKey)) stageKey = 'ConfidentialInfo';
        
        if (stageKey == 'SSN_Stage') {
            pageHeading = 'SSN';
        } else if (stageKey == 'Last_4_SSN_Stage') {
            pageHeading = 'Last 4 SSN';
        } else if (stageKey == 'DOB_Stage') {
            pageHeading = 'Date of Birth';
        } else if (stageKey == 'Address_Email_Phone') {
            pageHeading = 'Address, Email, Phone';
        } else {
            pageHeading = stageKey.replaceAll('_', ' ');
        }
        
        if (candidateId != null) {
            List<Candidate_Confidential_Field__mdt> mdtFields = [
                SELECT Field_Label__c, Contact_Field_API_Name__c, Order__c 
                FROM Candidate_Confidential_Field__mdt 
                WHERE Stage_Key__c = :stageKey
                WITH USER_MODE
                ORDER BY Order__c ASC
            ];
            
            // Get the actual fields that exist on Contact in this org
            Map<String, Schema.SObjectField> contactFieldMap = Schema.SObjectType.Contact.fields.getMap();
            
            Set<String> fieldApiNames = new Set<String>{'Name'};
            for (Candidate_Confidential_Field__mdt f : mdtFields) {
                if (String.isNotBlank(f.Contact_Field_API_Name__c)) {
                    // Only include fields that actually exist in this org
                    String fieldKeyLower = f.Contact_Field_API_Name__c.toLowerCase();
                    if (contactFieldMap.containsKey(fieldKeyLower) && contactFieldMap.get(fieldKeyLower).getDescribe().isAccessible()) {
                        fieldApiNames.add(f.Contact_Field_API_Name__c);
                    } else {
                        System.debug('Skipping non-existent field: ' + f.Contact_Field_API_Name__c);
                    }
                }
            }
            
            // Field names come from metadata and were validated against the Contact describe; escaped as defence in depth
            String query = 'SELECT ' + String.escapeSingleQuotes(String.join(new List<String>(fieldApiNames), ', ')) +
                           ' FROM Contact WHERE Id = :candidateId LIMIT 1';
            
            try {
                candidate = Database.query(query, AccessLevel.USER_MODE);
                fields = new List<ConfidentialFieldWrapper>();
                
                for (Candidate_Confidential_Field__mdt f : mdtFields) {
                    if (String.isNotBlank(f.Contact_Field_API_Name__c)) {
                        String fieldKeyLower = f.Contact_Field_API_Name__c.toLowerCase();
                        if (!contactFieldMap.containsKey(fieldKeyLower)) {
                            // Field doesn't exist in this org — show placeholder
                            fields.add(new ConfidentialFieldWrapper(f.Field_Label__c, '(Not configured)'));
                            continue;
                        }
                        if (!contactFieldMap.get(fieldKeyLower).getDescribe().isAccessible()) {
                            // The running user has no read access to this field
                            fields.add(new ConfidentialFieldWrapper(f.Field_Label__c, '(No access)'));
                            continue;
                        }
                        
                        Object val = candidate.get(f.Contact_Field_API_Name__c);
                        String strVal = val != null ? String.valueOf(val) : '';
                        
                        if (val instanceof Date) {
                            Date d = (Date)val;
                            Datetime dt = Datetime.newInstance(d.year(), d.month(), d.day());
                            strVal = dt.format('MM/dd/yyyy');
                        }
                        
                        fields.add(new ConfidentialFieldWrapper(f.Field_Label__c, strVal));
                        
                        if (f.Field_Label__c == 'Full SS #') {
                            String last4 = strVal.length() >= 4 ? strVal.substring(strVal.length() - 4) : strVal;
                            fields.add(new ConfidentialFieldWrapper('Last 4 of SS #', last4));
                        }
                    }
                }
            } catch (Exception e) {
                System.debug('Error building PDF: ' + e.getMessage());
                // Initialize fields list even on error so PDF shows something
                if (fields == null) {
                    fields = new List<ConfidentialFieldWrapper>();
                    fields.add(new ConfidentialFieldWrapper('Error', e.getMessage()));
                }
            }
        }
    }
}