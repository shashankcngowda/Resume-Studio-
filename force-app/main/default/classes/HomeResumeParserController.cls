/**
 * HomeResumeParserController
 * ─────────────────────────────────────────────────────────────────────────────
 * Lean resume parsing controller for the homeResumeParser LWC.
 *
 * What it does:
 *   1. Parses the resume text with RuleBasedResumeParser (no AI, no external callouts)
 *   2. Creates a Contact mapped dynamically via Resume_Parser_Mapping__mdt
 *   3. Saves the uploaded file to the Contact
 *   4. Creates employment / education child records mapped dynamically
 */
public with sharing class HomeResumeParserController {

    /** Label stored on the Contact / log to identify the parser that produced the data. */
    public static final String PARSER_LABEL = 'Standard Parser (' + RuleBasedResumeParser.MODEL_NAME + ')';

    // ─── Utility: Get Namespace ─────────────────────────────────────────────
    @AuraEnabled(cacheable=true)
    public static String getNamespacePrefix() {
        String className = HomeResumeParserController.class.getName();
        if (className.contains('.')) {
            return className.substringBefore('.') + '__';
        }
        return '';
    }

    // ─── 1. Main entry point called by LWC ───────────────────────────────────

    // ─── Form Field Config Methods (Assignments Panel) ─────────────────────

    @AuraEnabled(cacheable=true)
    public static List<Resume_Parser_Form_Field__mdt> getFormFields() {
        return [
            SELECT Id, MasterLabel, DeveloperName, Target_Object__c, Target_Field__c,
                   Order__c, Is_Required__c, Is_Active__c, Default_Value__c
            FROM   Resume_Parser_Form_Field__mdt
            WHERE  Is_Active__c = true
            WITH   USER_MODE
            ORDER BY Order__c ASC NULLS LAST
        ];
    }

    // Job form-field config is set per org (not packaged), so tests supply their own record.
    @TestVisible private static List<Resume_Parser_Form_Field__mdt> testJobFormFields;

    private static List<Resume_Parser_Form_Field__mdt> getJobFormFieldSettings() {
        if (Test.isRunningTest() && testJobFormFields != null) {
            return testJobFormFields;
        }
        return [
            SELECT Target_Object__c, Target_Field__c
            FROM   Resume_Parser_Form_Field__mdt
            WHERE  DeveloperName = 'Job' AND Is_Active__c = true
            WITH   USER_MODE
            LIMIT  1
        ];
    }

    @AuraEnabled(cacheable=true)
    public static String getJobObjectApiName() {
        try {
            List<Resume_Parser_Form_Field__mdt> settings = getJobFormFieldSettings();
            if (settings.isEmpty()) return 'Job__c'; // fallback

            String targetObj   = settings[0].Target_Object__c;
            String targetField = settings[0].Target_Field__c;

            Schema.SObjectType jobAppType = Schema.getGlobalDescribe().get(targetObj);
            if (jobAppType == null) return 'Job__c';

            Schema.SObjectField lookupField = jobAppType.getDescribe().fields.getMap().get(targetField);
            if (lookupField == null || lookupField.getDescribe().getType() != Schema.DisplayType.Reference) return 'Job__c';

            return lookupField.getDescribe().getReferenceTo()[0].getDescribe().getName();
        } catch (Exception e) {
            System.debug('Error resolving Job object: ' + e.getMessage());
            return 'Job__c';
        }
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getRecentJobs() {
        List<Map<String, String>> result = new List<Map<String, String>>();
        try {
            List<Resume_Parser_Form_Field__mdt> settings = getJobFormFieldSettings();
            if (settings.isEmpty()) return result;

            String targetObj   = settings[0].Target_Object__c;
            String targetField = settings[0].Target_Field__c;

            // Resolve the object type the Job field points to
            Schema.SObjectType jobAppType = Schema.getGlobalDescribe().get(targetObj);
            if (jobAppType == null) return result;

            Schema.SObjectField lookupField = jobAppType.getDescribe().fields.getMap().get(targetField);
            if (lookupField == null || lookupField.getDescribe().getType() != Schema.DisplayType.Reference) return result;

            // Object name comes from the field describe (never from request input)
            Schema.SObjectType jobType = lookupField.getDescribe().getReferenceTo()[0];
            String jobObjName = jobType.getDescribe().getName();

            // Try RecentlyViewed first
            try {
                List<SObject> recent = [
                    SELECT Id, Name FROM RecentlyViewed WHERE Type = :jobObjName
                    WITH USER_MODE ORDER BY LastViewedDate DESC LIMIT 5
                ];
                for (SObject obj : recent) {
                    Map<String, String> m = new Map<String, String>();
                    m.put('Id',   (String) obj.get('Id'));
                    m.put('Name', (String) obj.get('Name'));
                    result.add(m);
                }
            } catch (Exception e) {
                System.debug('Error querying RecentlyViewed: ' + e.getMessage());
            }

            // Fallback to recently created
            if (result.isEmpty()) {
                List<SObject> jobs = Database.query(
                    'SELECT Id, Name FROM ' + describedObjectName(jobType) + ' ORDER BY CreatedDate DESC LIMIT 5',
                    AccessLevel.USER_MODE
                );
                for (SObject job : jobs) {
                    Map<String, String> m = new Map<String, String>();
                    m.put('Id',   (String) job.get('Id'));
                    m.put('Name', (String) job.get('Name'));
                    result.add(m);
                }
            }
        } catch (Exception e) {
            System.debug('Error in getRecentJobs: ' + e.getMessage());
        }
        return result;
    }

    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getMultiSelectPicklistMetadata(List<String> apiNames) {
        Map<String, Object> result = new Map<String, Object>();
        try {
            Schema.DescribeSObjectResult describe = Contact.SObjectType.getDescribe();
            Map<String, Schema.SObjectField> fieldMap = describe.fields.getMap();
            for (String apiName : apiNames) {
                Schema.SObjectField field = fieldMap.get(apiName.toLowerCase());
                if (field == null) continue;
                Schema.DescribeFieldResult fieldDesc = field.getDescribe();
                Boolean isMultiSelect = (fieldDesc.getType() == Schema.DisplayType.MultiPicklist);
                List<Map<String, String>> options = new List<Map<String, String>>();
                for (Schema.PicklistEntry entry : fieldDesc.getPicklistValues()) {
                    if (entry.isActive()) {
                        options.add(new Map<String, String>{ 'label' => entry.getLabel(), 'value' => entry.getValue() });
                    }
                }
                result.put(apiName, new Map<String, Object>{ 'isMultiSelect' => isMultiSelect, 'options' => options });
            }
        } catch (Exception e) {
            System.debug('Error in getMultiSelectPicklistMetadata: ' + e.getMessage());
        }
        return result;
    }

    // ─── 1. Main entry point called by LWC ───────────────────────────────────

    @AuraEnabled
    public static Map<String, Object> parseAndCreateContact(
        String fileBase64,
        String mimeType,
        String fileName,
        String extractedText,
        String existingLogId,
        String accountId,
        String defaultFieldsJson,
        String jobId
    ) {
        List<Resume_Parser_Mapping__mdt> mappings = getFieldMappings();

        // 1. Parse with the standard rule-based parser (no AI, no external callout)
        extractedText = RuleBasedResumeParser.resolveText(fileBase64, mimeType, fileName, extractedText);
        String parsedJsonStr = RuleBasedResumeParser.parseOrThrow(extractedText);
        String keyUsed       = PARSER_LABEL;
        Map<String, Object> parsedData = (Map<String, Object>) JSON.deserializeUntyped(parsedJsonStr);

        // 1a. Resolve Account
        Id targetAccountId = null;
        if(String.isNotBlank(accountId)) {
            targetAccountId = (Id) accountId;
        }

        // 5. Create or Update the Contact
        Contact newContact = buildContact(parsedData, parsedJsonStr, fileName, mimeType, keyUsed, mappings);
        newContact.AccountId = targetAccountId;
        
        if (String.isNotBlank(defaultFieldsJson)) {
            try {
                Map<String, Object> defaults = (Map<String, Object>) JSON.deserializeUntyped(defaultFieldsJson);
                for (String fieldNameStr : defaults.keySet()) {
                    newContact.put(fieldNameStr, defaults.get(fieldNameStr));
                }
            } catch (Exception e) {
                System.debug('Error applying default fields: ' + e.getMessage());
            }
        }
        
        // Find existing duplicates
        Resume_Parser_Settings__c parserSettings = Resume_Parser_Settings__c.getInstance();
        Map<Contact, List<Contact>> dupes = (parserSettings?.Enable_Deduplication__c == true)
            ? checkDuplicates(new List<Contact>{newContact})
            : new Map<Contact, List<Contact>>();
        if (dupes.containsKey(newContact) && !dupes.get(newContact).isEmpty()) {
            return duplicateFoundResult(dupes.get(newContact), newContact, existingLogId, fileName, mimeType, extractedText,
                targetAccountId, parsedJsonStr, fileBase64, keyUsed, accountId);
        }

        // Insert Contact — if individual field errors occur, strip those fields and retry.
        // Fields the user cannot create are removed first (same idea as the strip-and-retry below),
        // then the insert itself runs in user mode.
        Database.DMLOptions dml = new Database.DMLOptions();
        dml.DuplicateRuleHeader.allowSave = true;

        Contact contactToInsert = (Contact) Security.stripInaccessible(
            AccessType.CREATABLE, new List<Contact>{ newContact }).getRecords()[0];
        Database.SaveResult sr = Database.insert(contactToInsert, dml, AccessLevel.USER_MODE);
        if (!sr.isSuccess()) {
            // Another package/trigger refused a duplicate ("... already exists ... Existing candidate Id is 003...")
            List<Contact> blockedBy = findBlockingDuplicate(sr.getErrors());
            if (!blockedBy.isEmpty()) {
                return duplicateFoundResult(blockedBy, newContact, existingLogId, fileName, mimeType, extractedText,
                    targetAccountId, parsedJsonStr, fileBase64, keyUsed, accountId);
            }
            List<String> skippedFields = new List<String>();
            for (Database.Error err : sr.getErrors()) {
                // Try to strip the offending fields and retry
                for (String f : err.getFields()) {
                    try { newContact.put(f, null); contactToInsert.put(f, null); skippedFields.add(f); } catch(Exception ex){}
                }
            }
            if (!skippedFields.isEmpty()) {
                // Retry without the bad fields
                Database.SaveResult sr2 = Database.insert(contactToInsert, dml, AccessLevel.USER_MODE);
                if (!sr2.isSuccess()) {
                    throw new AuraHandledException('Failed to insert Contact: ' + sr2.getErrors()[0].getMessage());
                }
                System.debug('Contact inserted successfully. Skipped fields due to errors: ' + skippedFields);
            } else {
                throw new AuraHandledException('Failed to insert Contact: ' + sr.getErrors()[0].getMessage());
            }
        }
        newContact.Id = contactToInsert.Id;

        // ─── NEW: Create Job Applicant record if jobId was provided ──────────
        if (String.isNotBlank(jobId)) {
            createJobApplicantRecord(newContact.Id, jobId, targetAccountId);
        }
        // 6. Log the Instant Parse to History
        Id logIdToUse = null;
        if(String.isNotBlank(existingLogId)) {
            logIdToUse = existingLogId;
            Resume_Parser_Log__c logToUpdate = new Resume_Parser_Log__c(Id = existingLogId);
            logToUpdate.Account__c = targetAccountId;
            update as user logToUpdate;
        } else {
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(
                Status__c = 'Completed',
                Candidate__c = newContact.Id,
                Result__c = 'Instantly parsed successfully.',
                File_Name__c = fileName,
                Mime_Type__c = mimeType,
                Extracted_Text__c = extractedText,
                Account__c = targetAccountId
            );
            insert as user log;
            logIdToUse = log.Id;
        }

        if (String.isNotBlank(fileBase64)) {
            saveFileToContact(newContact.Id, logIdToUse, fileBase64, mimeType, fileName);
        }

        Resume_parse_edu_emp_settings__c settings = Resume_parse_edu_emp_settings__c.getInstance();

        // 7. Cleanup is now handled inside createDynamicChildRecords

        // 8. Create child records dynamically
        createDynamicChildRecords(newContact.Id, parsedData, mappings);

        // 9. Return result to LWC
        return new Map<String, Object>{
            'contactId'    => newContact.Id,
            'logId'        => logIdToUse,
            'keyUsed'      => keyUsed
        };
    }

    /** Stores the parse on a log (so it can be resolved later) and returns the "pick a duplicate" response for the UI. */
    private static Map<String, Object> duplicateFoundResult(
        List<Contact> existingDuplicates, Contact newContact, String existingLogId, String fileName, String mimeType,
        String extractedText, Id targetAccountId, String parsedJsonStr, String fileBase64,
        String keyUsed, String accountId
    ) {
        Id logIdForDupe = String.isBlank(existingLogId) ? null : (Id) existingLogId;
        if (String.isBlank(logIdForDupe)) {
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(
                Status__c = 'Processing',
                Result__c = 'Duplicate found. Waiting for resolution...',
                File_Name__c = fileName,
                Mime_Type__c = mimeType,
                Extracted_Text__c = extractedText,
                Account__c = targetAccountId
            );
            
            // Save JSON for inline history resolution
            Map<String, Object> dataObj = (Map<String, Object>) JSON.deserializeUntyped(parsedJsonStr);
            dataObj.put('_duplicateContacts', existingDuplicates);
            dataObj.put('_parsedContact', newContact);
            log.Parsed_JSON__c = JSON.serialize(dataObj);
            insert as user log;
            logIdForDupe = log.Id;
            
            // Save the file to the log so we can reparse if abandoned
            if (String.isNotBlank(fileBase64)) {
                saveFileToContact(logIdForDupe, null, fileBase64, mimeType, fileName);
            }
        } else {
            Resume_Parser_Log__c logToUpdate = new Resume_Parser_Log__c(
                Id = logIdForDupe,
                Result__c = 'Duplicate found. Waiting for resolution...',
                Status__c = 'Processing'
            );
            
            Map<String, Object> dataObj = (Map<String, Object>) JSON.deserializeUntyped(parsedJsonStr);
            dataObj.put('_duplicateContacts', existingDuplicates);
            dataObj.put('_parsedContact', newContact);
            logToUpdate.Parsed_JSON__c = JSON.serialize(dataObj);

            update as user logToUpdate;
        }

        return new Map<String, Object>{
            'status' => 'DUPLICATE_FOUND',
            'duplicateContacts' => existingDuplicates,
            'logId' => logIdForDupe,
            'parsedContact' => newContact,
            'parsedJsonStr' => parsedJsonStr,
            'keyUsed' => keyUsed,
            'fileName' => fileName,
            'mimeType' => mimeType,
            'accountId' => accountId
        };
    }

    private static final Pattern BLOCKED_DUPLICATE_P = Pattern.compile('(?i)already\\s+exists');
    private static final Pattern CONTACT_ID_P = Pattern.compile('\\b(003[A-Za-z0-9]{12}(?:[A-Za-z0-9]{3})?)\\b');

    /**
     * Some orgs (e.g. TargetRecruit) refuse a new candidate that already exists with an error like
     * "Candidate ... already exists. You can't insert this candidate. Existing candidate Id is 003...".
     * Returns that existing Contact so the user can update it instead of seeing a failure.
     */
    private static List<Contact> findBlockingDuplicate(List<Database.Error> errors) {
        List<String> messages = new List<String>();
        for (Database.Error err : errors) messages.add(err.getMessage());
        return findBlockingDuplicateIn(messages);
    }

    @TestVisible
    private static List<Contact> findBlockingDuplicateIn(List<String> messages) {
        Set<Id> ids = new Set<Id>();
        for (String msg : messages) {
            if (String.isBlank(msg) || !BLOCKED_DUPLICATE_P.matcher(msg).find()) continue;
            Matcher m = CONTACT_ID_P.matcher(msg);
            while (m.find()) {
                try { ids.add((Id) m.group(1)); } catch (Exception e) { /* not an Id */ }
            }
        }
        if (ids.isEmpty()) return new List<Contact>();

        Set<String> fields = new Set<String>{ 'Id', 'Name', 'FirstName', 'LastName', 'Email', 'Phone', 'MobilePhone' };
        Resume_Parser_Settings__c settings = Resume_Parser_Settings__c.getInstance();
        if (String.isNotBlank(settings?.Duplicate_Table_Columns__c)) {
            for (String col : settings.Duplicate_Table_Columns__c.split(',')) {
                if (String.isNotBlank(col)) fields.add(col.trim());
            }
        }
        // Column names come from settings: only real Contact fields (from describe) reach the query
        return Database.queryWithBinds(
            'SELECT ' + contactFieldList(fields) + ' FROM Contact WHERE Id IN :ids',
            new Map<String, Object>{ 'ids' => ids }, AccessLevel.USER_MODE);
    }

    // ─── 2. Parsing statistics for the dashboard ─────────────────────────────

    @AuraEnabled(cacheable=false)
    public static Map<String, Object> getParsingStats() {
        Map<String, Object> result = new Map<String, Object>();
        try {
            Integer totalSuccess = 0;
            Integer totalFailed = 0;
            Integer currentlyProcessing = 0;
            Integer currentlyQueued = 0;
            for (AggregateResult ar : [
                SELECT Status__c stat, COUNT(Id) cnt FROM Resume_Parser_Log__c WITH USER_MODE GROUP BY Status__c
            ]) {
                String status = (String) ar.get('stat');
                Integer cnt = (Integer) ar.get('cnt');
                if (status == 'Completed') totalSuccess += cnt;
                else if (status == 'Failed') totalFailed += cnt;
                else if (status == 'Processing') currentlyProcessing += cnt;
                else if (status == 'Queued') currentlyQueued += cnt;
            }
            Integer totalAttempts = totalSuccess + totalFailed;
            result.put('totalSuccess', totalSuccess);
            result.put('totalFailed', totalFailed);
            result.put('currentlyProcessing', currentlyProcessing);
            result.put('currentlyQueued', currentlyQueued);
            result.put('successRate', totalAttempts > 0 ? (totalSuccess * 100) / totalAttempts : 100);
            result.put('success', true);
        } catch (Exception e) {
            result.put('success', false);
            result.put('error', e.getMessage());
        }
        return result;
    }

    // ─── 3. Parse history ────────────────────────────────────────────────────

    @AuraEnabled
    public static List<Resume_Parser_Log__c> getRecentLogs() {
        return [
            SELECT Id, Name, File_Name__c, Status__c, Result__c, CreatedDate, Parsed_JSON__c, Candidate__c
            FROM Resume_Parser_Log__c
            WHERE CreatedById = :UserInfo.getUserId()
            WITH USER_MODE
            ORDER BY CreatedDate DESC
            LIMIT 20
        ];
    }

    /** Re-parses a logged file immediately (the file was stored on the log when it was first parsed). */
    @AuraEnabled
    public static Map<String, Object> retrySingleInstantParse(Id logId) {
        Resume_Parser_Log__c log = [
            SELECT Id, File_Name__c, Mime_Type__c, Extracted_Text__c, Account__c, Default_Fields_JSON__c
            FROM Resume_Parser_Log__c WHERE Id = :logId WITH USER_MODE LIMIT 1
        ];
        List<ContentDocumentLink> cdls = [
            SELECT ContentDocument.LatestPublishedVersion.VersionData
            FROM ContentDocumentLink WHERE LinkedEntityId = :logId WITH USER_MODE LIMIT 1
        ];
        String base64 = cdls.isEmpty() ? '' : EncodingUtil.base64Encode(cdls[0].ContentDocument.LatestPublishedVersion.VersionData);
        try {
            Map<String, Object> res = parseAndCreateContact(
                base64, log.Mime_Type__c, log.File_Name__c, log.Extracted_Text__c,
                log.Id, log.Account__c, log.Default_Fields_JSON__c
            );
            if (res.get('status') != 'DUPLICATE_FOUND') {
                log.Status__c = 'Completed';
                log.Candidate__c = (Id) res.get('contactId');
                log.Result__c = 'Instantly parsed successfully.';
                update as user log;
            }
            return res;
        } catch (Exception e) {
            log.Status__c = 'Failed';
            log.Result__c = e.getMessage();
            update as user log;
            AuraHandledException ahe = new AuraHandledException(e.getMessage());
            ahe.setMessage(e.getMessage());
            throw ahe;
        }
    }

    // Apex overload without a Job (used by retrySingleInstantParse and tests)
    public static Map<String, Object> parseAndCreateContact(
        String fileBase64,
        String mimeType,
        String fileName,
        String extractedText,
        String existingLogId,
        String accountId,
        String defaultFieldsJson
    ) {
        return parseAndCreateContact(fileBase64, mimeType, fileName, extractedText, existingLogId, accountId, defaultFieldsJson, null);
    }


    // ─── Load field mappings from MDT ────────────────────────────────────────
    // Mapping records are configured per org (not packaged), so tests supply their own deterministic set.
    @TestVisible private static List<Resume_Parser_Mapping__mdt> testMappings;

    public static List<Resume_Parser_Mapping__mdt> getFieldMappings() {
        if (Test.isRunningTest() && testMappings != null) {
            return testMappings;
        }
        return [
            SELECT Label, JSON_Node_Path__c, Target_UI_Key__c, Field_API_Name__c, Target_Object__c,
                   Update_if_Empty__c, Always_Update__c, JSON_Array_Key__c, Parent_Lookup_Field__c
            FROM   Resume_Parser_Mapping__mdt
            WITH   USER_MODE
        ];
    }


    
    // Helper to resolve nested JSON paths (e.g. 'personalInfo.firstName')
    private static Object getNestedValue(Map<String, Object> data, String path) {
        if (data == null || String.isBlank(path)) return null;
        
        List<String> parts = path.split('\\.');
        Object current = data;
        
        for (Integer i = 0; i < parts.size(); i++) {
            if (current instanceof Map<String, Object>) {
                current = ((Map<String, Object>) current).get(parts[i]);
            } else {
                return null;
            }
        }
        return current;
    }

    // Helper to safely format JSON lists or maps to a String for Salesforce text fields
    private static Object formatValueForSObject(Object val) {
        if (val == null) return null;
        if (val instanceof List<Object>) {
            List<String> strList = new List<String>();
            for (Object obj : (List<Object>)val) {
                if (obj == null) continue;
                if (obj instanceof Map<String, Object>) {
                    Map<String, Object> m = (Map<String, Object>)obj;
                    List<String> vals = new List<String>();
                    for (String key : m.keySet()) {
                        Object v = m.get(key);
                        if (v != null && String.isNotBlank(String.valueOf(v))) vals.add(String.valueOf(v));
                    }
                    strList.add('• ' + String.join(vals, ' - '));
                } else if (String.isNotBlank(String.valueOf(obj))) {
                    strList.add('• ' + String.valueOf(obj));
                }
            }
            if (strList.isEmpty()) return null;
            return String.join(strList, '\n');
        } else if (val instanceof Map<String, Object>) {
            Map<String, Object> m = (Map<String, Object>)val;
            List<String> strList = new List<String>();
            for (String key : m.keySet()) {
                Object childVal = m.get(key);
                if (childVal instanceof List<Object>) {
                    List<String> childList = new List<String>();
                    for (Object o : (List<Object>)childVal) {
                        if (o != null && String.isNotBlank(String.valueOf(o))) childList.add(String.valueOf(o));
                    }
                    // Skip empty groups so the field doesn't show "Languages:" / "Tools:" with nothing after them
                    if (!childList.isEmpty()) strList.add(key.capitalize() + ': ' + String.join(childList, ', '));
                } else if (childVal != null && String.isNotBlank(String.valueOf(childVal))) {
                    strList.add(key.capitalize() + ': ' + String.valueOf(childVal));
                }
            }
            if (strList.isEmpty()) return null;
            return String.join(strList, '\n');
        }
        return val;
    }

    private static final Pattern RANGE_LABEL_P = Pattern.compile('(\\d+(?:\\.\\d+)?)\\s*(?:-|\\u2013|to)\\s*(\\d+(?:\\.\\d+)?)');
    private static final Pattern PLUS_LABEL_P = Pattern.compile('(\\d+(?:\\.\\d+)?)\\s*\\+');
    private static final Pattern LESS_LABEL_P = Pattern.compile('(?i)(?:less\\s+than|under|below|<)\\s*(\\d+(?:\\.\\d+)?)');

    /**
     * When the parsed value is a number and the picklist holds ranges ("01-03 Years", "10+ Years",
     * "Less than 1 Year"), returns the value whose range contains the number; otherwise null.
     */
    @TestVisible
    private static String matchRangePicklist(String rawVal, List<Schema.PicklistEntry> entries) {
        if (String.isBlank(rawVal) || !Pattern.matches('^\\s*\\d+(?:\\.\\d+)?\\s*$', rawVal)) return null;
        Decimal n = Decimal.valueOf(rawVal.trim());
        for (Schema.PicklistEntry pe : entries) {
            if (!pe.isActive()) continue;
            String label = pe.getLabel();
            Matcher r = RANGE_LABEL_P.matcher(label);
            if (r.find()) {
                Decimal lo = Decimal.valueOf(r.group(1)), hi = Decimal.valueOf(r.group(2));
                if (n >= lo && n < hi + 1) return pe.getValue();
                continue;
            }
            Matcher p = PLUS_LABEL_P.matcher(label);
            if (p.find()) {
                if (n >= Decimal.valueOf(p.group(1))) return pe.getValue();
                continue;
            }
            Matcher l = LESS_LABEL_P.matcher(label);
            if (l.find() && n < Decimal.valueOf(l.group(1))) return pe.getValue();
        }
        return null;
    }

    // ─── Public: Build Contact record from parsed JSON ────────────────────────

    public static Contact buildContact(
        Map<String, Object> parsedData, String fullJson, String fileName, String mimeType, String keyUsed,
        List<Resume_Parser_Mapping__mdt> mappings
    ) {
        Contact c = new Contact();
        Map<String, Schema.SObjectField> contactFields = Contact.SObjectType.getDescribe().fields.getMap();
        RuleBasedResumeParser.addDerivedFields(parsedData); // previousEmployers, previousTitles, summaries...

        for (Resume_Parser_Mapping__mdt mdt : mappings) {
            String target = mdt.Target_Object__c;
            if (String.isBlank(target) || target == 'Contact') {
                // Support nested paths (e.g., 'personalInfo.firstName')
                Object val = getNestedValue(parsedData, mdt.JSON_Node_Path__c);
                val = formatValueForSObject(val);
                if (val != null) {
                    try {
                        // Special handling for Years_of_Experience__c (Number field)
                        if (mdt.Field_API_Name__c.endsWithIgnoreCase('Years_of_Experience__c')) {
                            String sVal = String.valueOf(val);
                            String digits = sVal.replaceAll('[^0-9]', '');
                            if (String.isNotBlank(digits)) {
                                val = Decimal.valueOf(digits);
                            } else {
                                val = null;
                            }
                        }

                        // Sanitize restricted picklists and skip Lookup/Reference fields
                        Schema.SObjectField sField = contactFields.get(mdt.Field_API_Name__c);
                        if (sField != null && val != null) {
                            Schema.DescribeFieldResult dfr = sField.getDescribe();
                            Schema.DisplayType fType = dfr.getType();
                            
                            // Skip Reference/Lookup fields — AI returns text, not Salesforce IDs
                            if (fType == Schema.DisplayType.Reference) {
                                System.debug('Skipping lookup field ' + mdt.Field_API_Name__c + ' (cannot assign text to a Reference field)');
                                val = null;
                            } else if (fType == Schema.DisplayType.Picklist) {
                                // Normalize both restricted and non-restricted picklists
                                // to the exact Salesforce API value (case-insensitive match)
                                String rawVal = String.valueOf(val).trim();
                                String matched = null;
                                for (Schema.PicklistEntry pe : dfr.getPicklistValues()) {
                                    if (pe.isActive() && (
                                        pe.getValue().equalsIgnoreCase(rawVal) ||
                                        pe.getLabel().equalsIgnoreCase(rawVal)
                                    )) {
                                        matched = pe.getValue();
                                        break;
                                    }
                                }
                                // A number for a range picklist: 10 → "10+ Years", 5 → "04-06 Years"
                                if (matched == null) matched = matchRangePicklist(rawVal, dfr.getPicklistValues());
                                if (matched != null) {
                                    val = matched; // Use exact Salesforce API value
                                } else if (dfr.isRestrictedPicklist()) {
                                    val = null; // Restricted: must match exactly or discard
                                }
                                // Non-restricted with no match: keep original value as-is
                            } else if (fType == Schema.DisplayType.MultiPicklist) {
                                // Normalize each semicolon-separated value
                                List<String> rawVals = String.valueOf(val).split(';');
                                List<String> cleanVals = new List<String>();
                                List<Schema.PicklistEntry> pickEntries = dfr.getPicklistValues();
                                for (String raw : rawVals) {
                                    String trimmed = raw.trim();
                                    String matchedMpl = null;
                                    for (Schema.PicklistEntry pe : pickEntries) {
                                        if (pe.isActive() && (
                                            pe.getValue().equalsIgnoreCase(trimmed) ||
                                            pe.getLabel().equalsIgnoreCase(trimmed)
                                        )) {
                                            matchedMpl = pe.getValue();
                                            break;
                                        }
                                    }
                                    if (matchedMpl != null) cleanVals.add(matchedMpl);
                                    else if (!dfr.isRestrictedPicklist()) cleanVals.add(trimmed);
                                }
                                val = cleanVals.isEmpty() ? null : String.join(cleanVals, ';');
                            } else if (val instanceof String && dfr.getLength() > 0 && ((String) val).length() > dfr.getLength()
                                       && (fType == Schema.DisplayType.String || fType == Schema.DisplayType.TextArea)) {
                                val = ((String) val).left(dfr.getLength()); // too long would fail the whole insert
                            }
                        }

                        if (val != null) {
                            c.put(mdt.Field_API_Name__c, val);
                        }
                    } catch (Exception e) {
                        System.debug('Mapping failed for ' + mdt.Field_API_Name__c + ': ' + e.getMessage());
                    }
                }
            }
        }
        
        // Ensure required fields are not completely empty
        if (String.isBlank(c.LastName)) {
            c.LastName = 'Unknown';
        }

        // System fields
        try { c.put('Resume_Raw_Data__c',    JSON.serializePretty(parsedData)); } catch(Exception e){}
        try { c.put('Resume_Parse_Date__c',  Datetime.now()); } catch(Exception e){}
        try { c.put('Resume_Source__c',      getFileType(fileName, mimeType)); } catch(Exception e){}

        return c;
    }

    // ─── Public: Deduplicate Contacts ───────────────────────────────

    public static Map<Contact, List<Contact>> checkDuplicates(List<Contact> contacts) {
        Map<Contact, List<Contact>> results = new Map<Contact, List<Contact>>();
        
        Resume_Parser_Settings__c settings = Resume_Parser_Settings__c.getInstance();
        String matchLogic = settings?.Duplicate_Match_Fields__c;
        if (String.isBlank(matchLogic)) {
            return results; // No duplicate logic provided, skip deduplication
        }
        // The logic may only hold field names, AND / OR and parentheses — anything else could alter the query
        if (!Pattern.matches('[A-Za-z0-9_\\s()]+', matchLogic)) {
            System.debug('Duplicate_Match_Fields__c contains unsupported characters; deduplication skipped.');
            return results;
        }
        Map<String, Schema.SObjectField> contactFields = Contact.SObjectType.getDescribe().fields.getMap();

        // 1. Extract all unique API names from the logic string
        Pattern p = Pattern.compile('(?i)\\b[a-zA-Z_0-9]+\\b');
        Matcher m = p.matcher(matchLogic);
        Set<String> allFields = new Set<String>();
        while (m.find()) {
            String word = m.group();
            if (word.toUpperCase() != 'AND' && word.toUpperCase() != 'OR') {
                allFields.add(word);
            }
        }
        
        Set<String> fieldsToQuery = new Set<String>{'Id', 'Name', 'Email', 'Phone'};
        fieldsToQuery.addAll(allFields);
        
        if (String.isNotBlank(settings?.Duplicate_Table_Columns__c)) {
            List<String> tableCols = settings.Duplicate_Table_Columns__c.split(',');
            for (String col : tableCols) {
                if (String.isNotBlank(col)) {
                    fieldsToQuery.add(col.trim());
                }
            }
        }
        
        List<String> validClauses = new List<String>();
        Map<String, Object> binds = new Map<String, Object>();

        // 2. Build SOQL clauses safely substituting blanks with `Id = null` (FALSE).
        //    Field names are taken from the Contact describe and values are passed as bind variables.
        for (Contact c : contacts) {
            Matcher m2 = p.matcher(matchLogic);
            String currentClause = '';
            Integer lastEnd = 0;
            Boolean hasAnyValidField = false;

            while (m2.find()) {
                currentClause += matchLogic.substring(lastEnd, m2.start());
                String word = m2.group();

                if (word.toUpperCase() == 'AND' || word.toUpperCase() == 'OR') {
                    currentClause += word.toUpperCase();
                } else {
                    try {
                        Schema.SObjectField field = contactFields.get(word);
                        Object val = field == null ? null : c.get(field);
                        if (val != null && String.isNotBlank(String.valueOf(val))) {
                            String bindName = 'v' + binds.size();
                            binds.put(bindName, String.valueOf(val));
                            currentClause += field.getDescribe().getName() + ' = :' + bindName;
                            hasAnyValidField = true;
                        } else {
                            currentClause += 'Id = null'; 
                        }
                    } catch (Exception e) {
                        currentClause += 'Id = null'; 
                    }
                }
                lastEnd = m2.end();
            }
            currentClause += matchLogic.substring(lastEnd);
            
            if (hasAnyValidField) {
                validClauses.add('(' + currentClause + ')');
            }
        }
        
        if (validClauses.isEmpty()) return results;
        
        // 3. Query all possible matches
        String query = 'SELECT ' + contactFieldList(fieldsToQuery) + ' FROM Contact WHERE ' + String.join(validClauses, ' OR ') + ' LIMIT 1000';
        List<Contact> existingContacts = Database.queryWithBinds(query, binds, AccessLevel.USER_MODE);
        
        // 4. Re-evaluate matches in memory to assign exact duplicates to exact new contacts
        for (Contact newC : contacts) {
            for (Contact existing : existingContacts) {
                if (evaluateBooleanMatch(newC, existing, matchLogic)) {
                    if (!results.containsKey(newC)) {
                        results.put(newC, new List<Contact>());
                    }
                    results.get(newC).add(existing);
                }
            }
        }
        
        return results;
    }
    
    private static Boolean evaluateBooleanMatch(Contact newC, Contact existing, String logicStr) {
        Pattern p = Pattern.compile('(?i)\\b[a-zA-Z_0-9]+\\b');
        Matcher m = p.matcher(logicStr);
        String evalStr = '';
        Integer lastEnd = 0;
        
        while (m.find()) {
            evalStr += logicStr.substring(lastEnd, m.start());
            String word = m.group();
            
            if (word.toUpperCase() == 'AND' || word.toUpperCase() == 'OR') {
                evalStr += word.toUpperCase();
            } else {
                try {
                    Object newVal = newC.get(word);
                    Object existingVal = existing.get(word);
                    if (newVal != null && existingVal != null && String.valueOf(newVal).toLowerCase() == String.valueOf(existingVal).toLowerCase()) {
                        evalStr += ' TRUE ';
                    } else {
                        evalStr += ' FALSE ';
                    }
                } catch (Exception e) {
                    evalStr += ' FALSE ';
                }
            }
            lastEnd = m.end();
        }
        evalStr += logicStr.substring(lastEnd);
        
        return evaluateExpression(evalStr);
    }
    
    private static Boolean evaluateExpression(String expr) {
        expr = expr.toUpperCase();
        Integer safetyCheck = 0;
        while (expr.contains('(') && safetyCheck < 100) {
            Integer endIdx = expr.indexOf(')');
            Integer startIdx = expr.lastIndexOf('(', endIdx);
            if (startIdx == -1 || endIdx == -1) break; // Unbalanced parens
            
            String innerExpr = expr.substring(startIdx + 1, endIdx);
            Boolean res = evaluateFlatBoolean(innerExpr);
            expr = expr.substring(0, startIdx) + (res ? ' TRUE ' : ' FALSE ') + expr.substring(endIdx + 1);
            safetyCheck++;
        }
        return evaluateFlatBoolean(expr);
    }
    
    private static Boolean evaluateFlatBoolean(String expr) {
        List<String> orParts = expr.split('\\s+OR\\s+');
        for (String orPart : orParts) {
            List<String> andParts = orPart.split('\\s+AND\\s+');
            Boolean andResult = true;
            for (String p : andParts) {
                p = p.trim();
                // Strip stray characters if any
                if (p.contains('FALSE')) {
                    andResult = false;
                } else if (!p.contains('TRUE')) {
                    andResult = false;
                }
            }
            if (andResult) return true;
        }
        return false;
    }

    public static void deduplicateContacts(List<Contact> contacts) {
        Resume_Parser_Settings__c settings = Resume_Parser_Settings__c.getInstance();
        if (settings?.Enable_Deduplication__c != true) return;
        
        String batchAction = settings?.Default_Batch_Action__c;
        if (String.isBlank(batchAction)) batchAction = 'Update'; // Default
        if (batchAction == 'Allow') return;
        
        Map<Contact, List<Contact>> dupes = checkDuplicates(contacts);
        
        for (Integer i = contacts.size() - 1; i >= 0; i--) {
            Contact c = contacts[i];
            if (dupes.containsKey(c) && !dupes.get(c).isEmpty()) {
                if (batchAction == 'Skip' || batchAction == 'Ignore') {
                    contacts.remove(i);
                } else if (batchAction == 'Update') {
                    Contact existing = dupes.get(c)[0];
                    Contact updateC = applyUpdateFields(c, existing);
                    // Safe copy back to original reference to not break maps
                    for(String field : c.getPopulatedFieldsAsMap().keySet()) {
                        if(field != 'Id') c.put(field, null);
                    }
                    for(String field : updateC.getPopulatedFieldsAsMap().keySet()) {
                        c.put(field, updateC.get(field));
                    }
                    c.Id = existing.Id;
                }
            }
        }
    }

    public static Contact applyUpdateFields(Contact newC, Contact existing) {
        return applyUpdateFields(newC, existing, null, null);
    }

    // fieldRules: optional per-field override from the Review Changes modal ('Always Update' | 'Update if Empty' | 'Skip').
    // changesOut: optional list that collects {fieldApi, fieldLabel, oldValue, newValue} for every field actually changed.
    public static Contact applyUpdateFields(Contact newC, Contact existing, Map<String, Object> fieldRules, List<Map<String, String>> changesOut) {
        List<Resume_Parser_Mapping__mdt> mappings = getFieldMappings();
        Set<String> mappedFields = new Set<String>();
        Boolean hasRules = fieldRules != null && !fieldRules.isEmpty();

        Map<String, Schema.SObjectField> contactFields = Schema.SObjectType.Contact.fields.getMap();
        Set<String> fieldsToQuery = new Set<String>();
        for (Resume_Parser_Mapping__mdt mdt : mappings) {
            if (mdt.Target_Object__c == 'Contact' && String.isNotBlank(mdt.Field_API_Name__c)) {
                mappedFields.add(mdt.Field_API_Name__c.toLowerCase());
                if (contactFields.containsKey(mdt.Field_API_Name__c.toLowerCase())) {
                    if (mdt.Update_if_Empty__c == true || mdt.Always_Update__c == true || hasRules) {
                        fieldsToQuery.add(mdt.Field_API_Name__c);
                    }
                }
            }
        }

        Contact temp = new Contact(Id = existing.Id);

        if (!fieldsToQuery.isEmpty()) {
            Set<String> selectFields = new Set<String>{ 'Id' };
            selectFields.addAll(fieldsToQuery);
            String queryStr = 'SELECT ' + contactFieldList(selectFields) + ' FROM Contact WHERE Id = :existingId';
            Contact queriedExisting;
            Map<String, Map<String, String>> changeByField = new Map<String, Map<String, String>>();
            try {
                queriedExisting = (Contact) Database.queryWithBinds(
                    queryStr, new Map<String, Object>{ 'existingId' => existing.Id }, AccessLevel.USER_MODE)[0];
                for (Resume_Parser_Mapping__mdt mdt : mappings) {
                    if (mdt.Target_Object__c != 'Contact') continue;

                    String fieldApi = mdt.Field_API_Name__c;
                    if (!fieldsToQuery.contains(fieldApi)) continue;

                    try {
                        Object newVal = newC.get(fieldApi);
                        Object existingVal = queriedExisting.get(fieldApi);
                        Boolean existingEmpty = existingVal == null || String.isBlank(String.valueOf(existingVal));

                        Boolean doUpdate = false;
                        String rule = hasRules ? (String) fieldRules.get(fieldApi) : null;

                        if (rule == 'Skip') {
                            doUpdate = false;
                        } else if (rule == 'Always Update') {
                            doUpdate = true;
                        } else if (rule == 'Update if Empty') {
                            doUpdate = existingEmpty;
                        } else if (mdt.Always_Update__c == true) {
                            doUpdate = true;
                        } else if (mdt.Update_if_Empty__c == true) {
                            if (existingEmpty) {
                                doUpdate = true;
                            }
                        }

                        if (doUpdate && newVal != null && String.isNotBlank(String.valueOf(newVal))) {
                            temp.put(fieldApi, newVal);
                            if (changesOut != null && contactValuesDiffer(contactFields.get(fieldApi.toLowerCase()),
                                    existingEmpty ? '' : String.valueOf(existingVal), String.valueOf(newVal))) {
                                changeByField.put(fieldApi.toLowerCase(), new Map<String, String>{
                                    'fieldApi'   => fieldApi,
                                    'fieldLabel' => mdt.Label,
                                    'oldValue'   => existingEmpty ? '' : String.valueOf(existingVal),
                                    'newValue'   => String.valueOf(newVal)
                                });
                            }
                        }
                    } catch (Exception e) {
                        System.debug('Error applying update for field ' + fieldApi + ': ' + e.getMessage());
                    }
                }
            } catch (Exception e) {
                System.debug('Query failed: ' + e.getMessage());
            }
            if (changesOut != null) {
                changesOut.addAll(changeByField.values());
            }
        }

        // Apply any UI assignment fields that were populated on newC but are not part of AI mappings
        Map<String, Object> populatedFields = newC.getPopulatedFieldsAsMap();
        for (String fieldName : populatedFields.keySet()) {
            if (fieldName != 'Id' && fieldName != 'AccountId') {
                if (!mappedFields.contains(fieldName.toLowerCase())) {
                    temp.put(fieldName, populatedFields.get(fieldName));
                }
            }
        }
        
        return temp;
    }
    
    @AuraEnabled
    public static Resume_Parser_Settings__c getParserSettings() {
return Resume_Parser_Settings__c.getInstance();
    }

    @AuraEnabled
    public static Map<String, String> getContactFieldLabels(List<String> apiNames) {
Map<String, String> result = new Map<String, String>();
        if (apiNames == null || apiNames.isEmpty()) return result;
        
        Map<String, Schema.SObjectField> fieldMap = Schema.SObjectType.Contact.fields.getMap();
        
        for (String apiName : apiNames) {
            String trimmed = apiName.trim();
            if (fieldMap.containsKey(trimmed)) {
                result.put(trimmed, fieldMap.get(trimmed).getDescribe().getLabel());
            } else {
                result.put(trimmed, trimmed); // Fallback to API name if not found
            }
        }
        return result;
    }

    @AuraEnabled
    public static Map<String, Object> resolveDuplicate(String action, String parsedContactJson, Id duplicateContactId, String parsedJsonStr, String fileName, String mimeType, String accountId, String logId, String fileBase64, String jobId) {
        return resolveDuplicateWithRules(action, parsedContactJson, duplicateContactId, parsedJsonStr, fileName, mimeType, accountId, logId, fileBase64, jobId, null);
    }

    // Same as resolveDuplicate, plus optional per-field rule overrides chosen in the Review Changes modal.
    // On 'Update', the old -> new values of every changed field are appended to Resume_Parser_Log__c.Field_Changes_JSON__c.
    @AuraEnabled
    public static Map<String, Object> resolveDuplicateWithRules(String action, String parsedContactJson, Id duplicateContactId, String parsedJsonStr, String fileName, String mimeType, String accountId, String logId, String fileBase64, String jobId, String fieldRulesJson) {
        String fieldChangesJson = null;
        Set<String> keptObjects = new Set<String>();
        Set<String> addNewOnlyObjects = new Set<String>();
try {
            Contact parsedContact = new Contact();
            if (String.isNotBlank(parsedContactJson)) {
                // Remove attributes block if it exists because JSON.deserialize doesn't like generic Object to SObject maps sometimes
                Map<String, Object> rawMap = (Map<String, Object>) JSON.deserializeUntyped(parsedContactJson);
                if (rawMap.containsKey('attributes')) {
                    rawMap.remove('attributes');
                }
                parsedContact = (Contact) JSON.deserialize(JSON.serialize(rawMap), Contact.class);
            }

            if (action == 'Skip' || action == 'Ignore') {
                if(String.isNotBlank(logId)) {
                    update as user new Resume_Parser_Log__c(Id = logId, Status__c = 'Completed', Result__c = 'Skipped (Duplicate ignored)');
                }
                return new Map<String, Object>{'status' => 'SKIPPED'};
            }
            
            Database.DMLOptions dml = new Database.DMLOptions();
            dml.DuplicateRuleHeader.allowSave = true;
            dml.DuplicateRuleHeader.runAsCurrentUser = true;
            
            if (action == 'Update') {
                Map<String, Object> fieldRules = String.isNotBlank(fieldRulesJson)
                    ? (Map<String, Object>) JSON.deserializeUntyped(fieldRulesJson)
                    : null;
                // History objects set to "Keep existing" in the review modal (rule key 'object:<ObjectApiName>')
                if (fieldRules != null) {
                    for (String key : fieldRules.keySet()) {
                        if (!key.startsWith(HISTORY_RULE_PREFIX)) continue;
                        String historyRule = String.valueOf(fieldRules.get(key));
                        if (historyRule == HISTORY_RULE_KEEP) {
                            keptObjects.add(key.removeStart(HISTORY_RULE_PREFIX));
                        } else if (historyRule == HISTORY_RULE_ADD_NEW) {
                            addNewOnlyObjects.add(key.removeStart(HISTORY_RULE_PREFIX));
                        }
                    }
                }
                List<Map<String, String>> changes = new List<Map<String, String>>();
                Contact updateC = applyUpdateFields(parsedContact, new Contact(Id = duplicateContactId), fieldRules, changes);
                if (String.isNotBlank(logId)) {
                    // Capture old vs new history before the old child records are replaced
                    List<Map<String, Object>> historyChanges = new List<Map<String, Object>>();
                    try {
                        Map<String, Object> parsedDataForLog = String.isNotBlank(parsedJsonStr)
                            ? (Map<String, Object>) JSON.deserializeUntyped(parsedJsonStr) : null;
                        historyChanges = historyChangesForLog(buildChildHistoryPreview(duplicateContactId, parsedDataForLog, getFieldMappings()), keptObjects, addNewOnlyObjects);
                    } catch (Exception e) {
                        System.debug('History change log failed: ' + e.getMessage());
                    }
                    fieldChangesJson = appendFieldChanges(logId, duplicateContactId, changes, historyChanges);
                }
                if (String.isNotBlank(accountId)) {
                    updateC.AccountId = (Id) accountId;
                }
                Database.SaveResult sr = Database.update(updateC, dml, AccessLevel.USER_MODE);
                if (!sr.isSuccess()) {
                    AuraHandledException err = new AuraHandledException(sr.getErrors()[0].getMessage());
                    err.setMessage(sr.getErrors()[0].getMessage());
                    throw err;
                }
                parsedContact.Id = duplicateContactId; // So child records get linked properly
            } else if (action == 'Allow') {
                Database.SaveResult sr = Database.insert(parsedContact, dml, AccessLevel.USER_MODE);
                if (!sr.isSuccess()) {
                    AuraHandledException err = new AuraHandledException(sr.getErrors()[0].getMessage());
                    err.setMessage(sr.getErrors()[0].getMessage());
                    throw err;
                }
            }
            
            if (String.isNotBlank(fileBase64)) {
                saveFileToContact(parsedContact.Id, logId, fileBase64, mimeType, fileName);
            } else if (String.isNotBlank(logId)) {
                // If Base64 is missing (e.g. History resolving), link the existing file from the log to the new/updated Contact
                List<ContentDocumentLink> logLinks = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :logId WITH USER_MODE LIMIT 1];
                if (!logLinks.isEmpty()) {
                    Id docId = logLinks[0].ContentDocumentId;
                    List<ContentDocumentLink> existingLinks = [SELECT Id FROM ContentDocumentLink WHERE ContentDocumentId = :docId AND LinkedEntityId = :parsedContact.Id WITH USER_MODE LIMIT 1];
                    if (existingLinks.isEmpty()) {
                        ContentDocumentLink cdl = new ContentDocumentLink(
                            ContentDocumentId = docId,
                            LinkedEntityId = parsedContact.Id,
                            ShareType = 'V',
                            Visibility = 'AllUsers'
                        );
                        insert as user cdl;
                        
                        // Update the document title to the required format
                        String fName = String.isNotBlank(parsedContact.FirstName) ? parsedContact.FirstName : '';
                        String lName = String.isNotBlank(parsedContact.LastName) ? parsedContact.LastName : 'Unknown';
                        String baseName = 'RSPB_' + fName + (String.isNotBlank(fName) ? '_' : '') + lName + '_Resume';
                        baseName = baseName.replaceAll('\\s+', '_').replaceAll('[^a-zA-Z0-9_-]', '');
                        
                        ContentDocument cd = new ContentDocument(Id = docId, Title = baseName);
                        update as user cd;
                    }
                }
            }
            
            // Post-insert tasks (Employment, Education, etc)
            List<Resume_Parser_Mapping__mdt> mappings = getFieldMappings();
            Map<String, Object> parsedData = (Map<String, Object>) JSON.deserializeUntyped(parsedJsonStr);
            
            // Create Child Records Dynamically (Employment, Education, etc.)
            createDynamicChildRecords(parsedContact.Id, parsedData, mappings, keptObjects, addNewOnlyObjects);

            // ─── NEW: Create Job Applicant record if jobId was provided ──────────
            if (String.isNotBlank(jobId) && action != 'Skip' && action != 'Ignore') {
                createJobApplicantRecord(parsedContact.Id, jobId, parsedContact.AccountId);
            }

            if(String.isNotBlank(logId)) {
                Resume_Parser_Log__c logUpd = new Resume_Parser_Log__c(Id = logId, Status__c = 'Completed', Candidate__c = parsedContact.Id, Result__c = 'Success! Contact ' + action.toLowerCase() + 'd.');
                if (fieldChangesJson != null) {
                    logUpd.Field_Changes_JSON__c = fieldChangesJson;
                }
                update as user logUpd;
            }
            return new Map<String, Object>{
                'status' => 'SUCCESS',
                'contactId' => parsedContact.Id,
                'logId' => logId,
                'hasFieldChanges' => fieldChangesJson != null
            };
            
        } catch (Exception e) {
            AuraHandledException err = new AuraHandledException('Failed to resolve duplicate: ' + e.getMessage());
            err.setMessage('Failed to resolve duplicate: ' + e.getMessage());
            throw err;
        }
    }

    // ─── Duplicate Update: Old vs New Preview & Change Log ───────────────────

    // Read-only: compares the existing candidate's current values (old) with the parsed resume values (new),
    // for Contact fields and for history objects (Employment, Education, ...) when parsedJsonStr is given.
    @AuraEnabled
    public static Map<String, Object> getDuplicateUpdatePreview(String parsedContactJson, Id duplicateContactId, String parsedJsonStr) {
        try {
            Contact parsedContact = new Contact();
            if (String.isNotBlank(parsedContactJson)) {
                Map<String, Object> rawMap = (Map<String, Object>) JSON.deserializeUntyped(parsedContactJson);
                rawMap.remove('attributes');
                parsedContact = (Contact) JSON.deserialize(JSON.serialize(rawMap), Contact.class);
            }

            List<Resume_Parser_Mapping__mdt> mappings = getFieldMappings();
            Map<String, Schema.SObjectField> contactFields = Schema.SObjectType.Contact.fields.getMap();
            List<Resume_Parser_Mapping__mdt> contactMappings = new List<Resume_Parser_Mapping__mdt>();
            Set<String> seen = new Set<String>();
            for (Resume_Parser_Mapping__mdt mdt : mappings) {
                if (mdt.Target_Object__c == 'Contact' && String.isNotBlank(mdt.Field_API_Name__c)
                        && contactFields.containsKey(mdt.Field_API_Name__c.toLowerCase())
                        && !seen.contains(mdt.Field_API_Name__c.toLowerCase())) {
                    seen.add(mdt.Field_API_Name__c.toLowerCase());
                    contactMappings.add(mdt);
                }
            }

            Set<String> fieldsToQuery = new Set<String>{'Id', 'Name'};
            for (Resume_Parser_Mapping__mdt mdt : contactMappings) {
                fieldsToQuery.add(mdt.Field_API_Name__c);
            }
            String q = 'SELECT ' + contactFieldList(fieldsToQuery) + ' FROM Contact WHERE Id = :duplicateContactId';
            List<SObject> dupRows = Database.queryWithBinds(
                q, new Map<String, Object>{ 'duplicateContactId' => duplicateContactId }, AccessLevel.USER_MODE);
            if (dupRows.isEmpty()) throw new AuraHandledException('The matching candidate no longer exists or you do not have access to it.');
            Contact existingContact = (Contact) dupRows[0];

            List<Map<String, Object>> fields = new List<Map<String, Object>>();
            for (Resume_Parser_Mapping__mdt mdt : contactMappings) {
                String fieldApi = mdt.Field_API_Name__c;
                Object newVal;
                try {
                    newVal = parsedContact.get(fieldApi);
                } catch (Exception e) {
                    newVal = null;
                }
                if (newVal == null || String.isBlank(String.valueOf(newVal))) continue;

                Object oldVal = existingContact.get(fieldApi);
                String oldStr = (oldVal == null || String.isBlank(String.valueOf(oldVal))) ? '' : String.valueOf(oldVal);
                String newStr = String.valueOf(newVal);

                String rule = 'Skip';
                if (mdt.Always_Update__c == true) {
                    rule = 'Always Update';
                } else if (mdt.Update_if_Empty__c == true) {
                    rule = 'Update if Empty';
                }

                fields.add(new Map<String, Object>{
                    'fieldApi'   => fieldApi,
                    'fieldLabel' => mdt.Label,
                    'oldValue'   => oldStr,
                    'newValue'   => newStr,
                    'rule'       => rule,
                    'isChanged'  => contactValuesDiffer(contactFields.get(fieldApi.toLowerCase()), oldStr, newStr)
                });
            }

            Map<String, Object> parsedData = null;
            if (String.isNotBlank(parsedJsonStr)) {
                try {
                    parsedData = (Map<String, Object>) JSON.deserializeUntyped(parsedJsonStr);
                } catch (Exception e) {
                    parsedData = null;
                }
            }
            List<Map<String, Object>> history = parsedData == null
                ? new List<Map<String, Object>>()
                : buildChildHistoryPreview(existingContact.Id, parsedData, mappings);

            return new Map<String, Object>{
                'contactId'   => existingContact.Id,
                'contactName' => existingContact.Name,
                'fields'      => fields,
                'history'     => history
            };
        } catch (Exception e) {
            AuraHandledException err = new AuraHandledException('Failed to load update preview: ' + e.getMessage());
            err.setMessage('Failed to load update preview: ' + e.getMessage());
            throw err;
        }
    }

    // Old vs new comparison for a Contact field: number fields compare numerically (so 25 and 25.0 are equal),
    // everything else compares as exact text.
    private static Boolean contactValuesDiffer(Schema.SObjectField field, String oldStr, String newStr) {
        oldStr = oldStr == null ? '' : oldStr;
        newStr = newStr == null ? '' : newStr;
        if (field != null && String.isNotBlank(oldStr) && String.isNotBlank(newStr)) {
            Schema.DisplayType t = field.getDescribe().getType();
            if (t == Schema.DisplayType.Double || t == Schema.DisplayType.Integer || t == Schema.DisplayType.Long
                    || t == Schema.DisplayType.Currency || t == Schema.DisplayType.Percent) {
                try {
                    return Decimal.valueOf(oldStr.trim()) != Decimal.valueOf(newStr.trim());
                } catch (Exception e) {
                    // Not numeric text: fall back to exact comparison
                }
            }
        }
        return !newStr.equals(oldStr);
    }

    // Returns the stored old -> new change log for a parser log (JSON array, or null).
    @AuraEnabled
    public static String getLogFieldChanges(Id logId) {
        if (logId == null) return null;
        List<Resume_Parser_Log__c> logs = [SELECT Field_Changes_JSON__c FROM Resume_Parser_Log__c WHERE Id = :logId WITH USER_MODE LIMIT 1];
        return logs.isEmpty() ? null : logs[0].Field_Changes_JSON__c;
    }

    // ─── History (child records) Old vs New ──────────────────────────────────

    private static final String HISTORY_RULE_PREFIX = 'object:';
    private static final String HISTORY_RULE_KEEP   = 'Keep existing';
    private static final String HISTORY_RULE_ADD_NEW = 'Add new only';

    private static final Set<String> HISTORY_PRIMARY_KEYS  = new Set<String>{'title', 'jobtitle', 'position', 'role', 'degree'};
    private static final Set<String> HISTORY_SECONDARY_KEYS = new Set<String>{'company', 'employer', 'institution', 'school', 'university', 'organization'};
    private static final Set<String> HISTORY_START_KEYS     = new Set<String>{'startdate', 'startyear'};
    private static final Set<String> HISTORY_END_KEYS       = new Set<String>{'enddate', 'endyear'};
    private static final Set<String> HISTORY_CURRENT_KEYS   = new Set<String>{'iscurrent'};

    // For every configured history object (Employment, Education, ...) compares the candidate's existing
    // records (old) with the list parsed from the resume (new). Each record gets a status: New / Removed / Same / Changed.
    public static List<Map<String, Object>> buildChildHistoryPreview(Id contactId, Map<String, Object> parsedData, List<Resume_Parser_Mapping__mdt> mappings) {
        List<Map<String, Object>> result = new List<Map<String, Object>>();
        if (contactId == null || mappings == null) return result;
        if (parsedData == null) parsedData = new Map<String, Object>();

        String ns = '';
        if (HomeResumeParserController.class.getName().contains('.')) {
            ns = HomeResumeParserController.class.getName().substringBefore('.') + '__';
        }

        Map<String, List<Resume_Parser_Mapping__mdt>> mdtsByObject = new Map<String, List<Resume_Parser_Mapping__mdt>>();
        Map<String, String> arrayKeyByObject = new Map<String, String>();
        Map<String, String> lookupByObject = new Map<String, String>();
        for (Resume_Parser_Mapping__mdt mdt : mappings) {
            if (String.isBlank(mdt.Target_Object__c) || mdt.Target_Object__c == 'Contact') continue;
            if (String.isNotBlank(mdt.JSON_Array_Key__c)) arrayKeyByObject.put(mdt.Target_Object__c, mdt.JSON_Array_Key__c);
            if (String.isNotBlank(mdt.Parent_Lookup_Field__c)) lookupByObject.put(mdt.Target_Object__c, mdt.Parent_Lookup_Field__c);
            if (String.isNotBlank(mdt.Field_API_Name__c)) {
                if (!mdtsByObject.containsKey(mdt.Target_Object__c)) mdtsByObject.put(mdt.Target_Object__c, new List<Resume_Parser_Mapping__mdt>());
                mdtsByObject.get(mdt.Target_Object__c).add(mdt);
            }
        }

        for (String objName : arrayKeyByObject.keySet()) {
            String arrayKey = arrayKeyByObject.get(objName);
            String lookupField = lookupByObject.get(objName);
            List<Resume_Parser_Mapping__mdt> objMdts = mdtsByObject.get(objName);
            if (String.isBlank(lookupField) || objMdts == null || objMdts.isEmpty()) continue;

            try {
                String objNs = resolveObjectName(objName, ns);
                Schema.SObjectType sType = Schema.getGlobalDescribe().get(objNs.toLowerCase());
                if (sType == null) continue;
                Schema.DescribeSObjectResult objDescribe = sType.getDescribe();
                Map<String, Schema.SObjectField> fieldMap = objDescribe.fields.getMap();

                // Keep only mappings whose field exists on the object, sorted by label for a stable detail order
                List<Resume_Parser_Mapping__mdt> validMdts = new List<Resume_Parser_Mapping__mdt>();
                Set<String> queryFields = new Set<String>{'Id'};
                List<String> sortedLabels = new List<String>();
                Map<String, Resume_Parser_Mapping__mdt> mdtByLabel = new Map<String, Resume_Parser_Mapping__mdt>();
                for (Resume_Parser_Mapping__mdt mdt : objMdts) {
                    String resolved = resolveFieldName(mdt.Field_API_Name__c, ns, sType);
                    if (!fieldMap.containsKey(resolved.toLowerCase()) || mdtByLabel.containsKey(mdt.Label + mdt.Field_API_Name__c)) continue;
                    queryFields.add(fieldMap.get(resolved.toLowerCase()).getDescribe().getName());
                    sortedLabels.add(mdt.Label + mdt.Field_API_Name__c);
                    mdtByLabel.put(mdt.Label + mdt.Field_API_Name__c, mdt);
                }
                sortedLabels.sort();
                for (String l : sortedLabels) validMdts.add(mdtByLabel.get(l));
                if (validMdts.isEmpty()) continue;

                // Old: existing child records of the candidate (object / field names come from the describe)
                String lookupNs = describedFieldName(sType, resolveFieldName(lookupField, ns, sType));
                if (lookupNs == null) continue;
                String q = 'SELECT ' + String.join(new List<String>(queryFields), ', ') + ' FROM ' + describedObjectName(sType)
                         + ' WHERE ' + lookupNs + ' = :contactId ORDER BY CreatedDate ASC LIMIT 200';
                List<Map<String, Object>> oldRecords = new List<Map<String, Object>>();
                for (SObject rec : Database.queryWithBinds(q, new Map<String, Object>{ 'contactId' => contactId }, AccessLevel.USER_MODE)) {
                    oldRecords.add(historyRecordView(rec, validMdts, ns, sType));
                }

                // New: records that would be created from the resume (same value conversion as the insert)
                Object rawList = parsedData.get(arrayKey);
                if (rawList == null && arrayKey == 'educationHistory') rawList = parsedData.get('education');
                else if (rawList == null && arrayKey == 'education') rawList = parsedData.get('educationHistory');
                List<Map<String, Object>> newRecords = new List<Map<String, Object>>();
                if (rawList instanceof List<Object>) {
                    for (Object itemObj : (List<Object>) rawList) {
                        if (!(itemObj instanceof Map<String, Object>)) continue;
                        SObject tmp = sType.newSObject();
                        for (Resume_Parser_Mapping__mdt mdt : validMdts) {
                            Object val = childFieldValue(mdt, (Map<String, Object>) itemObj);
                            if (val != null) {
                                try { tmp.put(resolveFieldName(mdt.Field_API_Name__c, ns, sType), val); } catch (Exception e) {}
                            }
                        }
                        newRecords.add(historyRecordView(tmp, validMdts, ns, sType));
                    }
                }

                // Statuses
                Map<String, String> oldFull = new Map<String, String>();
                Map<String, String> newFull = new Map<String, String>();
                for (Map<String, Object> r : oldRecords) oldFull.put((String) r.get('matchKey'), (String) r.get('fullKey'));
                for (Map<String, Object> r : newRecords) newFull.put((String) r.get('matchKey'), (String) r.get('fullKey'));
                Boolean isChanged = oldRecords.size() != newRecords.size();
                for (Map<String, Object> r : newRecords) {
                    String mk = (String) r.get('matchKey');
                    String status = !oldFull.containsKey(mk) ? 'New' : (oldFull.get(mk) == (String) r.get('fullKey') ? 'Same' : 'Changed');
                    r.put('status', status);
                    if (status != 'Same') isChanged = true;
                }
                for (Map<String, Object> r : oldRecords) {
                    String mk = (String) r.get('matchKey');
                    String status = !newFull.containsKey(mk) ? 'Removed' : (newFull.get(mk) == (String) r.get('fullKey') ? 'Same' : 'Changed');
                    r.put('status', status);
                    if (status != 'Same') isChanged = true;
                }

                result.add(new Map<String, Object>{
                    'objectName' => objName,
                    'label'      => objDescribe.getLabelPlural(),
                    'oldRecords' => oldRecords,
                    'newRecords' => newRecords,
                    'isChanged'  => isChanged,
                    'rule'       => 'Replace'
                });
            } catch (Exception e) {
                System.debug('History preview failed for ' + objName + ': ' + e.getMessage());
            }
        }
        return result;
    }

    // One history record as {summary, details[{label, value}], matchKey, fullKey}.
    private static Map<String, Object> historyRecordView(SObject rec, List<Resume_Parser_Mapping__mdt> mdts, String ns, Schema.SObjectType sType) {
        String primary = '', secondary = '', startVal = '', endVal = '';
        Boolean isCurrent = false;
        List<Map<String, String>> details = new List<Map<String, String>>();
        List<String> fullParts = new List<String>();

        for (Resume_Parser_Mapping__mdt mdt : mdts) {
            Object raw;
            try { raw = rec.get(resolveFieldName(mdt.Field_API_Name__c, ns, sType)); } catch (Exception e) { raw = null; }
            String nodeKey = String.isBlank(mdt.JSON_Node_Path__c) ? '' : mdt.JSON_Node_Path__c.toLowerCase();

            if (HISTORY_CURRENT_KEYS.contains(nodeKey)) {
                isCurrent = raw instanceof Boolean && (Boolean) raw;
            }
            String display = historyDisplayValue(raw);
            if (String.isBlank(display)) continue;

            if (HISTORY_PRIMARY_KEYS.contains(nodeKey) && String.isBlank(primary)) primary = display;
            else if (HISTORY_SECONDARY_KEYS.contains(nodeKey) && String.isBlank(secondary)) secondary = display;
            else if (HISTORY_START_KEYS.contains(nodeKey) && String.isBlank(startVal)) startVal = display;
            else if (HISTORY_END_KEYS.contains(nodeKey) && String.isBlank(endVal)) endVal = display;

            String label = mdt.Label.contains(' - ') ? mdt.Label.substringAfter(' - ') : mdt.Label;
            details.add(new Map<String, String>{'label' => label, 'value' => display});
            fullParts.add(label + '=' + display);
        }

        List<String> parts = new List<String>();
        if (String.isNotBlank(primary)) parts.add(primary);
        if (String.isNotBlank(secondary)) parts.add(secondary);
        String endText = String.isNotBlank(endVal) ? endVal : (isCurrent ? 'Present' : '');
        if (String.isNotBlank(startVal) || String.isNotBlank(endText)) {
            parts.add((String.isNotBlank(startVal) ? startVal : '?') + ' – ' + (String.isNotBlank(endText) ? endText : '?'));
        }
        if (parts.isEmpty()) {
            for (Integer i = 0; i < details.size() && i < 2; i++) parts.add(details[i].get('value'));
        }
        String summary = parts.isEmpty() ? '(empty record)' : String.join(parts, ' · ');

        String matchKey = (primary + '|' + secondary + '|' + startVal).toLowerCase().replaceAll('\\s+', ' ').trim();
        if (matchKey == '||') matchKey = summary.toLowerCase();

        return new Map<String, Object>{
            'summary'  => summary,
            'details'  => details,
            'matchKey' => matchKey,
            'fullKey'  => String.join(fullParts, '|').toLowerCase()
        };
    }

    private static String historyDisplayValue(Object raw) {
        if (raw == null) return '';
        if (raw instanceof Boolean) return (Boolean) raw ? 'Yes' : '';
        if (raw instanceof Date) return ((Date) raw).format();
        if (raw instanceof Datetime) return ((Datetime) raw).format();
        String s = String.valueOf(raw);
        if (s.contains('<')) {
            s = s.replaceAll('(?i)<li>', '• ').replaceAll('(?i)</li>', '\n').replaceAll('<[^>]+>', '').unescapeHtml4();
        }
        return s.trim();
    }

    // Change-log form of the history preview: only objects that were replaced (or had entries added) and actually changed.
    // For "Add new only" the old side is kept as-is and the new side lists just the added entries.
    private static List<Map<String, Object>> historyChangesForLog(List<Map<String, Object>> preview, Set<String> keptObjects, Set<String> addNewOnlyObjects) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        for (Map<String, Object> h : preview) {
            String objName = (String) h.get('objectName');
            if (keptObjects.contains(objName) || h.get('isChanged') != true) continue;
            List<Map<String, Object>> oldRecs = (List<Map<String, Object>>) h.get('oldRecords');
            List<Map<String, Object>> newRecs = (List<Map<String, Object>>) h.get('newRecords');
            if (addNewOnlyObjects.contains(objName)) {
                List<Map<String, Object>> added = new List<Map<String, Object>>();
                for (Map<String, Object> r : newRecs) {
                    if (String.valueOf(r.get('status')) == 'New') added.add(r);
                }
                if (added.isEmpty()) continue;
                out.add(new Map<String, Object>{
                    'label'      => h.get('label'),
                    'rule'       => HISTORY_RULE_ADD_NEW,
                    'oldRecords' => stripHistoryKeys(oldRecs, 'Same'),
                    'newRecords' => stripHistoryKeys(added, null)
                });
            } else {
                out.add(new Map<String, Object>{
                    'label'      => h.get('label'),
                    'rule'       => 'Replace',
                    'oldRecords' => stripHistoryKeys(oldRecs, null),
                    'newRecords' => stripHistoryKeys(newRecs, null)
                });
            }
        }
        return out;
    }

    // statusOverride: when set, replaces every record's status (e.g. 'Same' for records that were kept).
    private static List<Map<String, Object>> stripHistoryKeys(List<Map<String, Object>> records, String statusOverride) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        for (Map<String, Object> r : records) {
            out.add(new Map<String, Object>{
                'summary' => r.get('summary'),
                'details' => r.get('details'),
                'status'  => statusOverride != null ? statusOverride : r.get('status')
            });
        }
        return out;
    }

    // Appends one {contactId, contactName, updatedOn, changes[], historyChanges[]} entry to the log's existing change history.
    // historyChanges holds the old vs new Employment / Education lists that were replaced.
    private static String appendFieldChanges(String logId, Id contactId, List<Map<String, String>> changes, List<Map<String, Object>> historyChanges) {
        List<Object> history = new List<Object>();
        List<Resume_Parser_Log__c> logs = [SELECT Field_Changes_JSON__c FROM Resume_Parser_Log__c WHERE Id = :logId WITH USER_MODE LIMIT 1];
        if (!logs.isEmpty() && String.isNotBlank(logs[0].Field_Changes_JSON__c)) {
            try {
                history = (List<Object>) JSON.deserializeUntyped(logs[0].Field_Changes_JSON__c);
            } catch (Exception e) {
                history = new List<Object>();
            }
        }
        List<Contact> cons = [SELECT Name FROM Contact WHERE Id = :contactId WITH USER_MODE LIMIT 1];
        history.add(new Map<String, Object>{
            'contactId'   => contactId,
            'contactName' => cons.isEmpty() ? '' : cons[0].Name,
            'updatedOn'      => System.now(),
            'changes'        => changes,
            'historyChanges' => historyChanges
        });
        String result = JSON.serialize(history);
        // Keep within the Long Text Area limit by dropping the oldest entries (keeps the JSON valid)
        while (result.length() > 131072 && history.size() > 1) {
            history.remove(0);
            result = JSON.serialize(history);
        }
        return result;
    }

    // ─── Public: Create Dynamic Child Records ────────────────────────────────
    
    private static String resolveObjectName(String objName, String ns) {
        if (String.isBlank(objName)) return objName;
        Boolean hasNs = objName.indexOf('__') != -1 && objName.indexOf('__') != objName.lastIndexOf('__');
        if (hasNs) return objName;
        
        Map<String, Schema.SObjectType> gd = Schema.getGlobalDescribe();
        if (String.isNotBlank(ns) && gd.containsKey((ns + objName).toLowerCase())) {
            return ns + objName;
        }
        if (gd.containsKey(objName.toLowerCase())) {
            return objName;
        }
        return objName;
    }

    private static String resolveFieldName(String fieldName, String ns, Schema.SObjectType sObjType) {
        if (String.isBlank(fieldName) || sObjType == null) return fieldName;
        Boolean hasNs = fieldName.indexOf('__') != -1 && fieldName.indexOf('__') != fieldName.lastIndexOf('__');
        if (hasNs) return fieldName;
        
        Map<String, Schema.SObjectField> fieldMap = sObjType.getDescribe().fields.getMap();
        // Return the name Salesforce reports for the field: inside the managed package the describe map also
        // accepts the package prefix for a subscriber's own field, so a looked-up name is not safe to use.
        Schema.SObjectField f = String.isNotBlank(ns) ? fieldMap.get((ns + fieldName).toLowerCase()) : null;
        if (f == null) f = fieldMap.get(fieldName.toLowerCase());
        return f != null ? f.getDescribe().getLocalName() : fieldName;
    }

    // ─── Query-building helpers: identifiers only ever come from the Schema describe ──

    /** API name of an object, as reported by its describe. */
    private static String describedObjectName(Schema.SObjectType sObjType) {
        return sObjType.getDescribe().getName();
    }

    /** Describe API name of a field on the object, or null when the object has no such field. */
    private static String describedFieldName(Schema.SObjectType sObjType, String fieldName) {
        if (sObjType == null || String.isBlank(fieldName)) return null;
        Schema.SObjectField field = sObjType.getDescribe().fields.getMap().get(fieldName.trim());
        return field == null ? null : field.getDescribe().getName();
    }

    /** Comma-separated SELECT list of the given names that are real Contact fields (unknown names are dropped). */
    private static String contactFieldList(Set<String> fieldNames) {
        Map<String, Schema.SObjectField> contactFields = Contact.SObjectType.getDescribe().fields.getMap();
        Map<String, String> byLowerName = new Map<String, String>();
        for (String name : fieldNames) {
            if (String.isBlank(name)) continue;
            Schema.SObjectField field = contactFields.get(name.trim());
            if (field == null) continue;
            String apiName = field.getDescribe().getName();
            byLowerName.put(apiName.toLowerCase(), apiName);
        }
        if (byLowerName.isEmpty()) byLowerName.put('id', 'Id');
        return String.join(byLowerName.values(), ', ');
    }

    public static void createDynamicChildRecords(Id contactId, Map<String, Object> parsedData, List<Resume_Parser_Mapping__mdt> mappings) {
        createDynamicChildRecords(contactId, parsedData, mappings, null);
    }

    public static void createDynamicChildRecords(Id contactId, Map<String, Object> parsedData, List<Resume_Parser_Mapping__mdt> mappings, Set<String> skipObjects) {
        createDynamicChildRecords(contactId, parsedData, mappings, skipObjects, null);
    }

    // skipObjects: child objects (e.g. 'Employment__c') the user chose to "Keep existing" — neither deleted nor re-created.
    // addNewOnlyObjects: child objects set to "Add new only" — existing records are kept and only resume entries
    // that don't already exist (same match as the review: title + company/institution + start date) are inserted.
    public static void createDynamicChildRecords(Id contactId, Map<String, Object> parsedData, List<Resume_Parser_Mapping__mdt> mappings, Set<String> skipObjects, Set<String> addNewOnlyObjects) {
        if (skipObjects == null) skipObjects = new Set<String>();
        if (addNewOnlyObjects == null) addNewOnlyObjects = new Set<String>();
        RuleBasedResumeParser.addDerivedFields(parsedData); // education[].eduEndDate / eduCity / eduState etc.
        String ns = '';
        if (HomeResumeParserController.class.getName().contains('.')) {
            ns = HomeResumeParserController.class.getName().substringBefore('.') + '__';
        }

        // Positions (among the resume's history items) of entries that are new for each "Add new only" object
        Map<String, Set<Integer>> newIndexesByObject = new Map<String, Set<Integer>>();
        if (!addNewOnlyObjects.isEmpty()) {
            for (Map<String, Object> h : buildChildHistoryPreview(contactId, parsedData, mappings)) {
                String objName = (String) h.get('objectName');
                if (!addNewOnlyObjects.contains(objName)) continue;
                Set<Integer> idx = new Set<Integer>();
                List<Map<String, Object>> newRecs = (List<Map<String, Object>>) h.get('newRecords');
                for (Integer i = 0; i < newRecs.size(); i++) {
                    if (String.valueOf(newRecs[i].get('status')) == 'New') idx.add(i);
                }
                newIndexesByObject.put(objName, idx);
            }
        }

        // 1. CLEANUP OLD RECORDS FIRST
        Set<String> objectsToDelete = new Set<String>();
        for (Resume_Parser_Mapping__mdt mdt : mappings) {
            if (String.isNotBlank(mdt.Target_Object__c) && mdt.Target_Object__c != 'Contact'
                    && !skipObjects.contains(mdt.Target_Object__c) && !addNewOnlyObjects.contains(mdt.Target_Object__c)) {
                objectsToDelete.add(mdt.Target_Object__c);
            }
        }
        
        for (String objName : objectsToDelete) {
            try {
                String lookupField = 'Candidate__c';
                for (Resume_Parser_Mapping__mdt mdt : mappings) {
                    if (mdt.Target_Object__c == objName) {
                        try {
                            String f = (String)mdt.get('Parent_Lookup_Field__c');
                            if (String.isNotBlank(f)) lookupField = f;
                        } catch(Exception e) {}
                    }
                }
                
                String objNs = resolveObjectName(objName, ns);
                Schema.SObjectType sType = Schema.getGlobalDescribe().get(objNs.toLowerCase());
                if (sType == null) continue;
                String fldNs = describedFieldName(sType, resolveFieldName(lookupField, ns, sType));
                if (fldNs == null) continue;

                List<SObject> oldRecords = Database.queryWithBinds(
                    'SELECT Id FROM ' + describedObjectName(sType) + ' WHERE ' + fldNs + ' = :contactId',
                    new Map<String, Object>{ 'contactId' => contactId }, AccessLevel.USER_MODE);
                delete as user oldRecords;
            } catch (Exception e) {
                System.debug('Failed to delete old child records for ' + objName + ': ' + e.getMessage());
            }
        }

        // 2. FIND UNIQUE TARGET OBJECTS AND THEIR CONFIG
        Map<String, String> objToArrayMap = new Map<String, String>();
        Map<String, String> objToLookupMap = new Map<String, String>();
        
        for (Resume_Parser_Mapping__mdt mdt : mappings) {
            if (String.isNotBlank(mdt.Target_Object__c) && mdt.Target_Object__c != 'Contact') {
                try {
                    String arrKey = (String)mdt.get('JSON_Array_Key__c');
                    if (String.isNotBlank(arrKey)) {
                        objToArrayMap.put(mdt.Target_Object__c, arrKey);
                    }
                    
                    String lkpFld = (String)mdt.get('Parent_Lookup_Field__c');
                    if (String.isNotBlank(lkpFld)) {
                        objToLookupMap.put(mdt.Target_Object__c, lkpFld);
                    }
                } catch (Exception e) {}
            }
        }
        
        // 3. LOOP OVER EACH CONFIGURED CHILD OBJECT AND INSERT
        for (String targetObjName : objToArrayMap.keySet()) {
            if (skipObjects.contains(targetObjName)) continue;
            String arrayKey = objToArrayMap.get(targetObjName);
            String lookupField = objToLookupMap.get(targetObjName);
            
            if (String.isBlank(arrayKey) || String.isBlank(lookupField)) continue;
            
            Object rawList = parsedData.get(arrayKey);
            if (rawList == null && arrayKey == 'educationHistory' && parsedData.containsKey('education')) {
                rawList = parsedData.get('education');
            } else if (rawList == null && arrayKey == 'education' && parsedData.containsKey('educationHistory')) {
                rawList = parsedData.get('educationHistory');
            }
            
            if (rawList == null || !(rawList instanceof List<Object>)) continue;
            
            List<Object> recordsList = (List<Object>) rawList;
            if (recordsList.isEmpty()) continue;
            
            String typeKey = targetObjName.toLowerCase();
            Schema.SObjectType type = Schema.getGlobalDescribe().get(typeKey);
            if (type == null && !typeKey.contains('__')) {
                for (String key : Schema.getGlobalDescribe().keySet()) {
                    if (key.endsWith(typeKey)) {
                        type = Schema.getGlobalDescribe().get(key);
                        break;
                    }
                }
            }
            if (type == null) continue;
            
            List<SObject> toInsert = new List<SObject>();
            Integer order = 1;
            Boolean addNewOnly = addNewOnlyObjects.contains(targetObjName);
            Set<Integer> allowedIndexes = newIndexesByObject.containsKey(targetObjName)
                ? newIndexesByObject.get(targetObjName) : new Set<Integer>();
            Integer itemIndex = -1;

            for (Object itemObj : recordsList) {
                if (!(itemObj instanceof Map<String, Object>)) continue;
                itemIndex++;
                if (addNewOnly && !allowedIndexes.contains(itemIndex)) continue;
                Map<String, Object> item = (Map<String, Object>) itemObj;

                SObject child = type.newSObject();
                try {
                    String fldNs = resolveFieldName(lookupField, ns, type);
                    child.put(fldNs, contactId);
                    
                    String sortNs = 'Sort_Order__c';
                    sortNs = resolveFieldName(sortNs, ns, type);
                    child.put(sortNs, order++);
                } catch(Exception e) {
                    System.debug('Failed to set lookup/sort order on ' + targetObjName + ': ' + e.getMessage());
                }
                
                for (Resume_Parser_Mapping__mdt mdt : mappings) {
                    if (mdt.Target_Object__c == targetObjName && String.isNotBlank(mdt.Field_API_Name__c)) {
                        Object val = childFieldValue(mdt, item);
                        if (val != null) {
                            try { child.put(mdt.Field_API_Name__c, val); }
                            catch (Exception e) {}
                        }
                    }
                }
                toInsert.add(child);
            }

            if (!toInsert.isEmpty()) {
                try { insert as user toInsert; }
                catch (Exception e) { System.debug('Insert error for ' + targetObjName + ': ' + e.getMessage()); }
            }
        }
    }

    // Converts one parsed JSON history item value into the value stored on the child record field.
    private static Object childFieldValue(Resume_Parser_Mapping__mdt mdt, Map<String, Object> item) {
        Object val = getNestedValue(item, mdt.JSON_Node_Path__c);

        if (mdt.JSON_Node_Path__c == 'responsibilities' || mdt.JSON_Node_Path__c == 'description') {
            if (val instanceof List<Object>) {
                List<String> liList = new List<String>();
                for(Object o : (List<Object>)val) {
                    if(o != null && String.isNotBlank(String.valueOf(o))) {
                        String clean = String.valueOf(o).replaceAll('^\\s*[\u2022\u2023\u25E6\u2043\u2219\\-\\*]\\s*', '');
                        liList.add('<li>' + clean + '</li>');
                    }
                }
                return liList.isEmpty() ? null : '<ul>' + String.join(liList, '') + '</ul>';
            } else if (val instanceof String) {
                String strVal = (String)val;
                List<String> liList = new List<String>();
                for(String line : strVal.split('\n')) {
                    if(String.isNotBlank(line.trim())) {
                        String clean = line.trim().replaceAll('^\\s*[\u2022\u2023\u25E6\u2043\u2219\\-\\*]\\s*', '');
                        liList.add('<li>' + clean + '</li>');
                    }
                }
                return liList.isEmpty() ? null : '<ul>' + String.join(liList, '') + '</ul>';
            }
        }
        return formatValueForSObject(val);
    }

    // ─── Public: Save file to Contact ────────────────────────────────────────

    public static void saveFileToContact(Id contactId, Id logId, String base64Data, String mimeType, String fileName) {
        try {
            // If we are saving directly to a Contact, dynamically rename the file
            if (contactId != null && String.valueOf(contactId).startsWith('003')) {
                List<Contact> contacts = [SELECT FirstName, LastName FROM Contact WHERE Id = :contactId WITH USER_MODE LIMIT 1];
                if (!contacts.isEmpty()) {
                    Contact c = contacts[0];
                    String fName = String.isNotBlank(c.FirstName) ? c.FirstName : '';
                    String lName = String.isNotBlank(c.LastName) ? c.LastName : 'Unknown';

                    String ext = '';
                    if (String.isNotBlank(fileName) && fileName.contains('.')) {
                        ext = '.' + fileName.substringAfterLast('.');
                    }
                    
                    String baseName = 'RSPB_' + fName + (String.isNotBlank(fName) ? '_' : '') + lName + '_Resume';
                    baseName = baseName.replaceAll('\\s+', '_').replaceAll('[^a-zA-Z0-9_-]', '');
                    fileName = baseName + ext;
                }
            }
            
            String safeName = String.isNotBlank(fileName)
                ? fileName.replaceAll('[^a-zA-Z0-9 ._-]', '_') : 'Resume.pdf';
            ContentVersion cv = new ContentVersion();
            cv.Title          = safeName;
            cv.PathOnClient   = safeName;
            cv.VersionData    = EncodingUtil.base64Decode(base64Data);
            cv.FirstPublishLocationId = contactId;
            cv.IsMajorVersion = true;
            insert as user cv;

            if(logId != null) {
                ContentVersion inserted = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE LIMIT 1];
                ContentDocumentLink cdl = new ContentDocumentLink();
                cdl.ContentDocumentId = inserted.ContentDocumentId;
                cdl.LinkedEntityId    = logId;
                cdl.ShareType         = 'V';
                cdl.Visibility        = 'AllUsers';
                insert as user cdl;
            }
        } catch (Exception e) {
            System.debug('File save error: ' + e.getMessage());
        }
    }

    // ─── Private: Helpers ─────────────────────────────────────────────────────

    private static String getFileType(String fileName, String mimeType) {
        if (fileName == null) return 'Other';
        String lower = fileName.toLowerCase();
        if (lower.endsWith('.pdf')) return 'PDF';
        if (lower.endsWith('.docx')) return 'DOCX';
        if (lower.endsWith('.doc')) return 'DOC';
        return 'Other';
    }

    @AuraEnabled
    public static List<Contact> getLiveDuplicateContacts(List<Id> contactIds) {
if (contactIds == null || contactIds.isEmpty()) return new List<Contact>();
        
        Resume_Parser_Settings__c settings = Resume_Parser_Settings__c.getInstance();
        Set<String> fieldsToQuery = new Set<String>{'Id', 'Name', 'Email', 'Phone'};
        
        if (String.isNotBlank(settings?.Duplicate_Table_Columns__c)) {
            List<String> tableCols = settings.Duplicate_Table_Columns__c.split(',');
            for (String col : tableCols) {
                if (String.isNotBlank(col)) {
                    fieldsToQuery.add(col.trim());
                }
            }
        }

        // Column names come from settings: only real Contact fields (from describe) reach the query
        String query = 'SELECT ' + contactFieldList(fieldsToQuery) + ' FROM Contact WHERE Id IN :contactIds LIMIT 1000';
        return Database.queryWithBinds(query, new Map<String, Object>{ 'contactIds' => contactIds }, AccessLevel.USER_MODE);
    }
    
    // ─── Contact Quick Action Methods ─────────────────────────────────────────

    @AuraEnabled
    public static Map<String, Object> parseResumeForContact(
        String fileBase64,
        String mimeType,
        String fileName,
        String extractedText,
        Id contactId
    ) {
        List<Resume_Parser_Mapping__mdt> mappings = getFieldMappings();

        String text          = RuleBasedResumeParser.resolveText(fileBase64, mimeType, fileName, extractedText);
        String parsedJsonStr = RuleBasedResumeParser.parseOrThrow(text);
        String keyUsed       = PARSER_LABEL;

        Contact newContact = new Contact();
        try {
            Map<String, Object> dataObj = (Map<String, Object>) JSON.deserializeUntyped(parsedJsonStr);
            RuleBasedResumeParser.addDerivedFields(dataObj);
            for (Resume_Parser_Mapping__mdt mdt : mappings) {
                if (mdt.Target_Object__c == 'Contact' && String.isNotBlank(mdt.Field_API_Name__c)) {
                    Object val = getNestedValue(dataObj, mdt.JSON_Node_Path__c);
                    val = formatValueForSObject(val);
                    if (val != null && String.isNotBlank(String.valueOf(val))) {
                        newContact.put(mdt.Field_API_Name__c, val);
                    }
                }
            }
        } catch (Exception e) {
            throw new AuraHandledException('Failed to map JSON to Contact: ' + e.getMessage());
        }

        Set<String> fieldsToQuery = new Set<String>{'Id'};
        for (Resume_Parser_Mapping__mdt mdt : mappings) {
            if (mdt.Target_Object__c == 'Contact' && String.isNotBlank(mdt.Field_API_Name__c)) {
                fieldsToQuery.add(mdt.Field_API_Name__c);
            }
        }
        
        String q = 'SELECT ' + contactFieldList(fieldsToQuery) + ' FROM Contact WHERE Id = :contactId';
        List<SObject> contactRows = Database.queryWithBinds(
            q, new Map<String, Object>{ 'contactId' => contactId }, AccessLevel.USER_MODE);
        if (contactRows.isEmpty()) throw new AuraHandledException('This candidate no longer exists or you do not have access to it.');
        Contact existingContact = (Contact) contactRows[0];

        List<Map<String, String>> mappedFields = new List<Map<String, String>>();
        
        for (Resume_Parser_Mapping__mdt mdt : mappings) {
            if (mdt.Target_Object__c == 'Contact' && String.isNotBlank(mdt.Field_API_Name__c)) {
                Object newVal = newContact.get(mdt.Field_API_Name__c);
                Object oldVal = existingContact.get(mdt.Field_API_Name__c);
                if (newVal != null && String.isNotBlank(String.valueOf(newVal))) {
                    String reason = 'Skip';
                    if (mdt.Always_Update__c) {
                        reason = 'Always Update';
                    } else if (mdt.Update_if_Empty__c && oldVal == null) {
                        reason = 'Update if Empty';
                    }

                    Map<String, String> fieldMap = new Map<String, String>();
                    fieldMap.put('fieldApi', mdt.Field_API_Name__c);
                    fieldMap.put('fieldLabel', mdt.Label);
                    fieldMap.put('oldValue', oldVal == null || String.isBlank(String.valueOf(oldVal)) ? '—' : String.valueOf(oldVal));
                    fieldMap.put('newValue', String.isBlank(String.valueOf(newVal)) ? '—' : String.valueOf(newVal));
                    fieldMap.put('reason', reason);
                    mappedFields.add(fieldMap);
                }
            }
        }

        Map<String, Object> resultJson = new Map<String, Object>();
        resultJson.put('parsedJsonStr', parsedJsonStr);
        resultJson.put('keyUsed', keyUsed);
        
        return new Map<String, Object>{
            'status' => 'SUCCESS',
            'parsedJsonStr' => JSON.serialize(resultJson),
            'mappedFields' => mappedFields
        };
    }

    @AuraEnabled
    public static String applyContactUpdates(
        Id contactId,
        String parsedJsonStr,
        String fileBase64,
        String fileName,
        String mimeType,
        String fieldRulesJson,
        Id existingContentDocId
    ) {
try {
            Map<String, Object> fieldRules = new Map<String, Object>();
            if (String.isNotBlank(fieldRulesJson)) {
                fieldRules = (Map<String, Object>) JSON.deserializeUntyped(fieldRulesJson);
            }
            List<Resume_Parser_Mapping__mdt> mappings = getFieldMappings();
            Map<String, Object> wrapperObj = (Map<String, Object>) JSON.deserializeUntyped(parsedJsonStr);
            String rawParsedJson = (String) wrapperObj.get('parsedJsonStr');
            
            Map<String, Object> dataObj = (Map<String, Object>) JSON.deserializeUntyped(rawParsedJson);
            
            Set<String> fieldsToQuery = new Set<String>{'Id', 'AccountId'};
            for (Resume_Parser_Mapping__mdt mdt : mappings) {
                if (mdt.Target_Object__c == 'Contact' && String.isNotBlank(mdt.Field_API_Name__c)) {
                    fieldsToQuery.add(mdt.Field_API_Name__c);
                }
            }
            String q = 'SELECT ' + contactFieldList(fieldsToQuery) + ' FROM Contact WHERE Id = :contactId';
            Contact existingContact = (Contact) Database.queryWithBinds(
                q, new Map<String, Object>{ 'contactId' => contactId }, AccessLevel.USER_MODE)[0];
            Contact contactToUpdate = new Contact(Id = contactId);
            
            for (Resume_Parser_Mapping__mdt mdt : mappings) {
                if (mdt.Target_Object__c == 'Contact' && String.isNotBlank(mdt.Field_API_Name__c)) {
                    String rule = (String) fieldRules.get(mdt.Field_API_Name__c);
                    
                    if (rule == 'Skip') {
                        continue;
                    }
                    
                    Object newVal = getNestedValue(dataObj, mdt.JSON_Node_Path__c);
                    newVal = formatValueForSObject(newVal);
                    Object oldVal = existingContact.get(mdt.Field_API_Name__c);
                    
                    if (newVal != null && String.isNotBlank(String.valueOf(newVal))) {
                        Boolean shouldUpdate = false;
                        if (rule == 'Always Update') {
                            shouldUpdate = true;
                        } else if (rule == 'Update if Empty' && oldVal == null) {
                            shouldUpdate = true;
                        } else if (rule == null) {
                            // Fallback to MDT logic if no override exists
                            if (mdt.Always_Update__c || (mdt.Update_if_Empty__c && oldVal == null)) {
                                shouldUpdate = true;
                            }
                        }
                        
                        if (shouldUpdate) {
                            contactToUpdate.put(mdt.Field_API_Name__c, newVal);
                        }
                    }
                }
            }
            
            update as user contactToUpdate;
            createDynamicChildRecords(contactId, dataObj, mappings);
            
            Resume_Parser_Log__c log = new Resume_Parser_Log__c(
                Status__c = 'Completed',
                Candidate__c = contactId,
                Result__c = 'Contact updated via Quick Action.',
                File_Name__c = fileName,
                Mime_Type__c = mimeType,
                Account__c = existingContact.AccountId,
                Parsed_JSON__c = rawParsedJson
            );
            insert as user log;
            
            if (String.isNotBlank(existingContentDocId)) {
                // Just link the existing file to the new log
                ContentDocumentLink cdl = new ContentDocumentLink();
                cdl.ContentDocumentId = existingContentDocId;
                cdl.LinkedEntityId = log.Id;
                cdl.ShareType = 'V';
                insert as user cdl;
            } else if (String.isNotBlank(fileBase64)) {
                saveFileToContact(contactId, log.Id, fileBase64, mimeType, fileName);
            }
            
            return 'SUCCESS';
        } catch (Exception e) {
            throw new AuraHandledException('Error applying updates: ' + e.getMessage());
        }
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getContactFiles(Id contactId) {
List<Map<String, String>> files = new List<Map<String, String>>();
        List<ContentDocumentLink> links = [
            SELECT ContentDocumentId, ContentDocument.Title, ContentDocument.FileType, ContentDocument.ContentSize 
            FROM ContentDocumentLink 
            WHERE LinkedEntityId = :contactId
            AND ContentDocument.FileType IN ('PDF', 'WORD_X', 'PNG', 'JPG', 'JPEG')
            WITH USER_MODE
            ORDER BY ContentDocument.CreatedDate DESC
            LIMIT 10
        ];
        for(ContentDocumentLink link : links) {
            Map<String, String> m = new Map<String, String>();
            m.put('id', link.ContentDocumentId);
            m.put('title', link.ContentDocument.Title);
            m.put('fileType', link.ContentDocument.FileType);
            m.put('size', String.valueOf(link.ContentDocument.ContentSize));
            files.add(m);
        }
        return files;
    }

    @AuraEnabled
    public static Map<String, String> getExistingFileData(Id contentDocumentId) {
        ContentVersion cv = [SELECT VersionData, Title, FileExtension FROM ContentVersion WHERE ContentDocumentId = :contentDocumentId AND IsLatest = true WITH USER_MODE LIMIT 1];
        
        Map<String, String> result = new Map<String, String>();
        result.put('base64', EncodingUtil.base64Encode(cv.VersionData));
        
        String ext = cv.FileExtension != null ? cv.FileExtension.toLowerCase() : '';
        String mime = 'application/octet-stream';
        if (ext == 'pdf') mime = 'application/pdf';
        else if (ext == 'doc') mime = 'application/msword';
        else if (ext == 'docx') mime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
        else if (ext == 'png') mime = 'image/png';
        else if (ext == 'jpg' || ext == 'jpeg') mime = 'image/jpeg';
        else if (ext == 'txt') mime = 'text/plain';
        result.put('mimeType', mime);
        
        String fileName = cv.Title;
        if (String.isNotBlank(ext) && !fileName.toLowerCase().endsWith('.' + ext)) {
            fileName += '.' + ext;
        }
        result.put('fileName', fileName);
        
        return result;
    }

    // ─── Helper: Create Job Applicant record dynamically via MDT config ──────
    private static void createJobApplicantRecord(Id contactId, String jobId, Id accountId) {
        try {
            List<Resume_Parser_Form_Field__mdt> settings = getJobFormFieldSettings();
            if (settings.isEmpty() || String.isBlank(settings[0].Target_Object__c)) return;

            String jobTargetObject = settings[0].Target_Object__c;
            String jobTargetField  = settings[0].Target_Field__c;

            Schema.SObjectType jobAppType = Schema.getGlobalDescribe().get(jobTargetObject);
            if (jobAppType == null) return;

            // Find the Contact and Account lookup fields on the Job Applicant object dynamically
            String contactLookupField = null;
            String accountLookupField = null;
            for (Schema.SObjectField f : jobAppType.getDescribe().fields.getMap().values()) {
                Schema.DescribeFieldResult fd = f.getDescribe();
                if (fd.getType() == Schema.DisplayType.Reference) {
                    for (Schema.SObjectType ref : fd.getReferenceTo()) {
                        String refName = ref.getDescribe().getName();
                        if (refName == 'Contact' && contactLookupField == null) {
                            contactLookupField = fd.getName();
                        } else if (refName == 'Account' && accountLookupField == null) {
                            accountLookupField = fd.getName();
                        }
                    }
                }
                if (contactLookupField != null && accountLookupField != null) break;
            }

            if (String.isBlank(contactLookupField)) {
                System.debug('No Contact lookup field found on ' + jobTargetObject);
                return;
            }

            // The Job field named in metadata must exist on the object (names below come from the describe)
            String jobFieldName = describedFieldName(jobAppType, jobTargetField);
            if (jobFieldName == null) {
                System.debug('Job field ' + jobTargetField + ' not found on ' + jobTargetObject);
                return;
            }

            // Check for duplicate Job Applicant (values are bind variables)
            String existQuery = 'SELECT Id FROM ' + describedObjectName(jobAppType)
                + ' WHERE ' + contactLookupField + ' = :contactId'
                + ' AND '  + jobFieldName + ' = :jobId LIMIT 1';
            List<SObject> existing = Database.queryWithBinds(
                existQuery, new Map<String, Object>{ 'contactId' => contactId, 'jobId' => jobId }, AccessLevel.USER_MODE);
            if (!existing.isEmpty()) {
                System.debug('Job Applicant already exists for this contact and job.');
                return;
            }

            SObject jobApp = jobAppType.newSObject();
            jobApp.put(contactLookupField, contactId);
            jobApp.put(jobFieldName, jobId);
            if (accountId != null && accountLookupField != null) {
                jobApp.put(accountLookupField, accountId);
            }
            insert as user jobApp;
        } catch (Exception e) {
            System.debug('Error creating Job Applicant record: ' + e.getMessage());
        }
    }

}