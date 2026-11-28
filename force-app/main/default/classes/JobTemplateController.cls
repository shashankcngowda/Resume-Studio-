public with sharing class JobTemplateController {
    
    @AuraEnabled
    public static void saveResumeTemplate(Id recordId, String templateName) {
        try {
            // Get the SObject type dynamically from the record ID
            Schema.SObjectType sObjectType = recordId.getSObjectType();
            Schema.DescribeSObjectResult describeResult = sObjectType.getDescribe();
            String objectName = describeResult.getName();
            
            // Validate that the Resume_Templates__c field exists on the target object
            Map<String, Schema.SObjectField> fieldMap = describeResult.fields.getMap();
            
            if (!fieldMap.containsKey('Resume_Templates__c') && !fieldMap.containsKey('Resume_Template__c')) {
                throw new AuraHandledException(
                    'The Resume_Templates__c field does not exist on ' + objectName + 
                    '. Please contact your administrator to add this field.'
                );
            }
            
            // Determine which field name to use (Resume_Templates__c or Resume_Template__c)
            String fieldName = fieldMap.containsKey('Resume_Templates__c') ? 'Resume_Templates__c' : 'Resume_Template__c';
            
            // objectName comes from the record Id's describe and fieldName is one of two literals
            String query = 'SELECT Id, ' + String.escapeSingleQuotes(fieldName) + ' FROM ' + String.escapeSingleQuotes(objectName) + ' WHERE Id = :recordId LIMIT 1';
            SObject record = Database.query(query, AccessLevel.USER_MODE);
            
            // Set the field dynamically
            record.put(fieldName, templateName);
            
            // Update the record
            update as user record;
        } catch (Exception e) {
            throw new AuraHandledException('Error saving template: ' + e.getMessage());
        }
    }
    
    @AuraEnabled(cacheable=true)
    public static String getDefaultContactId() {
        try {
            Template_Selector_Settings__c settings = Template_Selector_Settings__c.getInstance();
            
            if (settings == null || String.isBlank(settings.Default_Contact_Id__c)) {
                throw new AuraHandledException(
                    'Please configure the Default Contact ID in Template Selector Settings. ' +
                    'Go to Setup > Custom Settings > Template Selector Settings > Manage, ' +
                    'then add a new record with a valid Contact ID.'
                );
            }
            
            return settings.Default_Contact_Id__c;
        } catch (Exception e) {
            throw new AuraHandledException('Error loading default contact ID: ' + e.getMessage());
        }
    }
    
    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getContactData(String contactId) {
        try {
            // Delegate to RspLayoutController — fully dynamic via RSP_Field_Mapping__mdt
            Map<String, Object> data = RspLayoutController.getCandidateData(contactId);
            Map<String, Object> histories = RspLayoutController.getRelatedHistories(contactId);

            // Build full name and initials from the dynamic data
            String fn = data.get('firstName') != null ? String.valueOf(data.get('firstName')).trim() : '';
            String ln = data.get('lastName')  != null ? String.valueOf(data.get('lastName')).trim()  : '';
            String fullName = (fn + ' ' + ln).trim();
            if (String.isBlank(fullName)) fullName = 'Candidate';
            String initials = (fn.length() > 0 ? fn.substring(0,1).toUpperCase() : '')
                            + (ln.length() > 0 ? ln.substring(0,1).toUpperCase() : '');

            // Build employment history text from structured entries
            List<String> empLines = new List<String>();
            String empHistoryText = data.get('employmentHistory') != null ? String.valueOf(data.get('employmentHistory')) : '';
            if (String.isNotBlank(empHistoryText)) empLines.add(empHistoryText);
            Object empEntriesRaw = histories.get('employmentEntries');
            if (empEntriesRaw instanceof List<Object>) {
                for (Object entryObj : (List<Object>) empEntriesRaw) {
                    if (entryObj instanceof Map<String,Object>) {
                        Map<String,Object> e = (Map<String,Object>) entryObj;
                        String t     = e.get('positionTitle')    != null ? String.valueOf(e.get('positionTitle'))    : '';
                        String org   = e.get('organizationName') != null ? String.valueOf(e.get('organizationName')) : '';
                        String city  = e.get('city')             != null ? String.valueOf(e.get('city'))             : '';
                        String sDate = e.get('startDate')        != null ? String.valueOf(e.get('startDate'))        : '';
                        String eDate = e.get('endDate')          != null ? String.valueOf(e.get('endDate'))          : '';
                        String descr = e.get('description')      != null ? String.valueOf(e.get('description'))      : '';
                        String line1 = t + (String.isNotBlank(org)  ? ' / ' + org  : '') + (String.isNotBlank(city) ? ' \u2013 ' + city : '');
                        String line2 = (String.isNotBlank(sDate) ? sDate : '') + (String.isNotBlank(eDate) ? ' - ' + eDate : (String.isNotBlank(sDate) ? ' - Present' : ''));
                        empLines.add(line1 + '\n' + (String.isNotBlank(line2) ? line2 : ' ') + '\n' + (String.isNotBlank(descr) ? descr : ''));
                    }
                }
            }

            // Build education history text from structured entries
            List<String> eduLines = new List<String>();
            String eduHistoryText = data.get('educationHistory') != null ? String.valueOf(data.get('educationHistory')) : '';
            if (String.isNotBlank(eduHistoryText)) eduLines.add(eduHistoryText);
            Object eduEntriesRaw = histories.get('educationEntries');
            if (eduEntriesRaw instanceof List<Object>) {
                for (Object entryObj : (List<Object>) eduEntriesRaw) {
                    if (entryObj instanceof Map<String,Object>) {
                        Map<String,Object> e = (Map<String,Object>) entryObj;
                        String deg   = e.get('degree')    != null ? String.valueOf(e.get('degree'))    : '';
                        String maj   = e.get('major')     != null ? String.valueOf(e.get('major'))     : '';
                        String sch   = e.get('school')    != null ? String.valueOf(e.get('school'))    : '';
                        String city  = e.get('city')      != null ? String.valueOf(e.get('city'))      : '';
                        String sDate = e.get('startDate') != null ? String.valueOf(e.get('startDate')) : '';
                        String eDate = e.get('endDate')   != null ? String.valueOf(e.get('endDate'))   : '';
                        String line1 = deg + (String.isNotBlank(maj) ? ' (' + maj + ')' : '');
                        String line2 = sch + (String.isNotBlank(city) ? ' \u2013 ' + city : '');
                        String line3 = (String.isNotBlank(sDate) ? sDate : '') + (String.isNotBlank(eDate) ? ' - ' + eDate : (String.isNotBlank(sDate) ? ' - Present' : ''));
                        eduLines.add(line1 + '\n' + (String.isNotBlank(line2) ? line2 : ' ') + '\n' + (String.isNotBlank(line3) ? line3 : ' '));
                    }
                }
            }

            // Merge into result map (preserving existing keys expected by LWC)
            Map<String, Object> contactData = new Map<String, Object>(data);
            contactData.put('fullName',         fullName);
            contactData.put('initials',         initials);
            contactData.put('employmentHistory', String.join(empLines, '\n\n'));
            contactData.put('educationHistory',  String.join(eduLines, '\n\n'));
            return contactData;

        } catch (Exception e) {
            throw new AuraHandledException('Error fetching contact data: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static List<Map<String, String>> getTemplates() {
        // Dynamically loaded from Resume_Template__mdt (Context = JobTemplates | Both)
        return TemplateConfigController.getJobTemplates();
    }
}