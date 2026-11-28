public with sharing class SubmissionTemplateController {

    public class StageWrapper {
        @AuraEnabled public String  stageKey;
        @AuraEnabled public Integer stageIndex;
        @AuraEnabled public Boolean isRequired;
        @AuraEnabled public Boolean isActive;
        @AuraEnabled public Integer documentCount;
    }

    public class ConfigWrapper {
        @AuraEnabled public String  stageKey;
        @AuraEnabled public String  label;
        @AuraEnabled public String  iconName;
        @AuraEnabled public Boolean isDefaultRequired;
        @AuraEnabled public Boolean showCountControl;
    }

    @TestVisible
    private static Id mockSubmissionTemplateRtId;

    private static Id submissionTemplateRtId() {
        if (mockSubmissionTemplateRtId != null) return mockSubmissionTemplateRtId;
        Map<String, Schema.RecordTypeInfo> rtInfos = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName();
        return rtInfos.containsKey('Submission_Template') ? rtInfos.get('Submission_Template').getRecordTypeId() : null;
    }

    /** Returns the describe-validated API name of a field on objName, or null when it does not exist. */
    private static String safeField(String objName, String fieldName) {
        if (String.isBlank(objName) || String.isBlank(fieldName) || !ResumeStudioConfig.isObjectAvailable(objName)) return null;
        return ResumeStudioConfig.getSafeField(objName, fieldName);
    }

    /**
     * Builds the hierarchy-chain query (record, parent, grandparent template lookups). All identifiers are
     * describe-validated by the caller; escaping is defence in depth only. The Id is bound from the
     * caller's local directCustomHierarchyId (bind variables resolve at the Database.query call site).
     */
    private static String buildHierarchyQuery(String objName, String permField, String tempField, String parentField, String parentRel) {
        Boolean hasTemp = String.isNotBlank(tempField);
        List<String> cols = new List<String>{ 'Name', permField };
        if (hasTemp) cols.add(tempField);
        if (String.isNotBlank(parentField)) {
            cols.add(parentField);
            cols.add(parentRel + '.Name');
            cols.add(parentRel + '.' + permField);
            if (hasTemp) cols.add(parentRel + '.' + tempField);
            cols.add(parentRel + '.' + parentField);
            cols.add(parentRel + '.' + parentRel + '.Name');
            cols.add(parentRel + '.' + parentRel + '.' + permField);
            if (hasTemp) cols.add(parentRel + '.' + parentRel + '.' + tempField);
        }
        String qCols = String.escapeSingleQuotes(String.join(cols, ', '));
        String qObj  = String.escapeSingleQuotes(objName);
        return 'SELECT ' + qCols + ' FROM ' + qObj + ' WHERE Id = :directCustomHierarchyId LIMIT 1';
    }

    /** Relationship path for a validated lookup field (Foo__c -> Foo__r, ParentId -> Parent). */
    private static String relationshipFor(String lookupField) {
        if (String.isBlank(lookupField)) return '';
        return lookupField.endsWithIgnoreCase('__c') ? lookupField.replaceAll('(?i)__c$', '__r') : lookupField.replaceAll('(?i)Id$', '');
    }

    // ── 1. Get all stage configs from Custom Metadata (The Palette) ──────────
    @AuraEnabled(cacheable=true)
    public static List<ConfigWrapper> getAllStageConfigs() {
        List<ConfigWrapper> results = new List<ConfigWrapper>();
        for (Candidate_Stage_Config__mdt c : [
            SELECT DeveloperName, Stage_Label__c, Icon_Name__c, Is_Default_Required__c, Show_Count_Control__c
            FROM Candidate_Stage_Config__mdt
            WITH USER_MODE
            ORDER BY Stage_Label__c ASC LIMIT 1000
        ]) {
            ConfigWrapper w     = new ConfigWrapper();
            w.stageKey          = c.DeveloperName;
            w.label             = c.Stage_Label__c;
            w.iconName          = c.Icon_Name__c;
            w.isDefaultRequired = (c.Is_Default_Required__c == true);
            w.showCountControl  = (c.Show_Count_Control__c == true);
            results.add(w);
        }
        return results;
    }

    public class JobTemplateResult {
        @AuraEnabled public List<StageWrapper> stages;
        @AuraEnabled public Boolean            isInherited;
        @AuraEnabled public String             inheritedFromId;
        @AuraEnabled public String             inheritedFromName;
        @AuraEnabled public String             templateName;
        @AuraEnabled public String             defaultAttachmentMode;
    }

    // ── 2. Get submission template for a Job ────────────────────────────────────────
    // Priority: Job template → Account lookup → Parent lookup → Grandparent lookup
    //           → Legacy Account__c fallbacks at each level
    @AuraEnabled(cacheable=false)
    public static JobTemplateResult getSubmissionTemplate(Id jobId) {
        JobTemplateResult response = new JobTemplateResult();
        response.stages = new List<StageWrapper>();
        response.isInherited = false;

        if (jobId == null) throw new AuraHandledException('Job ID is required.');

        String rawJson = null;

        // Step 1: Query Job record to get Account and Template Lookup
        String sObjName = Candidate_Submission__c.SObjectType.getDescribe().getName();
        String jobFieldName = ResumeStudioConfig.getSafeField(sObjName, 'Job__c');
        Boolean hasJobField = String.isNotBlank(jobFieldName);
        String jobObjName   = ResumeStudioConfig.getJobObjectName();
        Boolean hasJobObj   = ResumeStudioConfig.isObjectAvailable(jobObjName);
        // Configured field names are re-validated against the Job object's describe before use in SOQL
        String tmplLookup   = safeField(jobObjName, ResumeStudioConfig.getJobTemplateLookupName());
        Boolean hasTmplLookup = String.isNotBlank(tmplLookup);
        String jobTypeFld   = safeField(jobObjName, ResumeStudioConfig.getJobTypeField());
        String customHierarchyLookup = safeField(jobObjName, ResumeStudioConfig.getJobSubmissionHierarchyField());
        Boolean hasCustomHierarchyLookup = String.isNotBlank(customHierarchyLookup);

        Id directAccountId = null;
        Id directCustomHierarchyId = null;
        Id jobTmplId = null;
        String jobTypeStr = '';

        if (hasJobObj) {
            String accField = safeField(jobObjName, ResumeStudioConfig.getJobAccountLookup());
            String jobSoql = 'SELECT Id';
            if (String.isNotBlank(accField)) jobSoql += ', ' + accField;
            if (hasCustomHierarchyLookup) jobSoql += ', ' + customHierarchyLookup;
            if (hasTmplLookup) jobSoql += ', ' + tmplLookup;
            if (String.isNotBlank(jobTypeFld)) jobSoql += ', ' + jobTypeFld;
            jobSoql += ' FROM ' + jobObjName + ' WHERE Id = :jobId LIMIT 1';

            List<SObject> jobs = Database.query(jobSoql, AccessLevel.USER_MODE);
            if (!jobs.isEmpty()) {
                if (String.isNotBlank(accField)) directAccountId = (Id) jobs[0].get(accField);
                if (hasCustomHierarchyLookup) directCustomHierarchyId = (Id) jobs[0].get(customHierarchyLookup);
                if (hasTmplLookup) jobTmplId = (Id) jobs[0].get(tmplLookup);
                if (String.isNotBlank(jobTypeFld)) {
                    Object jtObj = jobs[0].get(jobTypeFld);
                    if (jtObj != null) jobTypeStr = String.valueOf(jtObj);
                }
            }
        }

        Boolean isPermanent = isPermanentJobType(jobTypeStr);
        Boolean hasTempFld = ResumeStudioConfig.getSafeField('Account', 'Temporary_Submission_Template__c') != null;

        // 1A. Check Job direct lookup
        if (jobTmplId != null) {
            Candidate_Submission__c tmpl = getTemplateRecordById(jobTmplId);
            if (tmpl != null && String.isNotBlank(tmpl.Stage_Config_JSON__c)) {
                rawJson = tmpl.Stage_Config_JSON__c;
                response.templateName = tmpl.Template_Name__c;
                response.defaultAttachmentMode = tmpl.Default_Attachment_Mode__c;
                response.isInherited = false;
            }
        }

        // 1B. Check Job override (child-to-parent)
        if (rawJson == null && hasJobField) {
            String templateRtName = 'Submission_Template';
            String qJobField = String.escapeSingleQuotes(jobFieldName);
            String tmplSoql = 'SELECT Stage_Config_JSON__c, Template_Name__c, Default_Attachment_Mode__c FROM Candidate_Submission__c WHERE RecordType.DeveloperName = :templateRtName AND '
                + qJobField + ' = :jobId LIMIT 1';
            List<Candidate_Submission__c> jobTemplates = (List<Candidate_Submission__c>) Database.query(tmplSoql, AccessLevel.USER_MODE);
            if (!jobTemplates.isEmpty() && String.isNotBlank(jobTemplates[0].Stage_Config_JSON__c)) {
                rawJson = jobTemplates[0].Stage_Config_JSON__c;
                response.templateName = jobTemplates[0].Template_Name__c;
                response.defaultAttachmentMode = jobTemplates[0].Default_Attachment_Mode__c;
                response.isInherited = false;
            }
        }

        // Step 1C: Walk custom object chain
        String customObjName = ResumeStudioConfig.getSubmissionHierarchyObject();
        // Object and field names come from configuration; each is validated against the describe before use in SOQL
        String permField = safeField(customObjName, ResumeStudioConfig.getCustomSubmissionTemplateField());
        if (rawJson == null && directCustomHierarchyId != null && String.isNotBlank(permField)) {
            String parentField = safeField(customObjName, ResumeStudioConfig.getSubmissionHierarchyParentField());
            Boolean hasParent = String.isNotBlank(parentField);
            String parentRel = relationshipFor(parentField);
            String tempField = safeField(customObjName, ResumeStudioConfig.getCustomTempSubmissionTemplateField());

            String customQuery = buildHierarchyQuery(customObjName, permField, tempField, parentField, parentRel);

            List<SObject> customChain = Database.query(customQuery, AccessLevel.USER_MODE);

            if (!customChain.isEmpty()) {
                SObject customRecord = customChain[0];
                
                Id customTmplId = resolveCustomTemplateId(customRecord, isPermanent, permField, tempField);
                if (customTmplId != null) {
                    Candidate_Submission__c tmpl = getTemplateRecordById(customTmplId);
                    if (tmpl != null && tmpl.Stage_Config_JSON__c != null) {
                        rawJson = tmpl.Stage_Config_JSON__c;
                        response.isInherited = true;
                        response.inheritedFromId = customRecord.Id;
                        response.inheritedFromName = (String)customRecord.get('Name');
                        response.defaultAttachmentMode = tmpl.Default_Attachment_Mode__c;
                        response.templateName = tmpl.Template_Name__c;
                    }
                }

                if (rawJson == null && hasParent) {
                    SObject parentRecord = customRecord.getSObject(parentRel);
                    if (parentRecord != null) {
                        Id parentTmplId = resolveCustomTemplateId(parentRecord, isPermanent, permField, tempField);
                        if (parentTmplId != null) {
                            Candidate_Submission__c tmpl = getTemplateRecordById(parentTmplId);
                            if (tmpl != null && tmpl.Stage_Config_JSON__c != null) {
                                rawJson = tmpl.Stage_Config_JSON__c;
                                response.isInherited = true;
                                response.inheritedFromId = parentRecord.Id;
                                response.inheritedFromName = (String)parentRecord.get('Name');
                                response.defaultAttachmentMode = tmpl.Default_Attachment_Mode__c;
                                response.templateName = tmpl.Template_Name__c;
                            }
                        }
                    }
                }

                if (rawJson == null && hasParent) {
                    SObject parentRecord = customRecord.getSObject(parentRel);
                    if (parentRecord != null) {
                        SObject grandparentRecord = parentRecord.getSObject(parentRel);
                        if (grandparentRecord != null) {
                            Id grandparentTmplId = resolveCustomTemplateId(grandparentRecord, isPermanent, permField, tempField);
                            if (grandparentTmplId != null) {
                                Candidate_Submission__c tmpl = getTemplateRecordById(grandparentTmplId);
                                if (tmpl != null && tmpl.Stage_Config_JSON__c != null) {
                                    rawJson = tmpl.Stage_Config_JSON__c;
                                    response.isInherited = true;
                                    response.inheritedFromId = grandparentRecord.Id;
                                    response.inheritedFromName = (String)grandparentRecord.get('Name');
                                    response.defaultAttachmentMode = tmpl.Default_Attachment_Mode__c;
                                    response.templateName = tmpl.Template_Name__c;
                                }
                            }
                        }
                    }
                }
            }
        }

        // Step 2: Walk account chain
        if (rawJson == null && directAccountId != null) {
            String accQuery = 'SELECT Name, Submission_Template__c';
            if (hasTempFld) accQuery += ', Temporary_Submission_Template__c';
            accQuery += ', ParentId, Parent.Name, Parent.Submission_Template__c';
            if (hasTempFld) accQuery += ', Parent.Temporary_Submission_Template__c';
            accQuery += ', Parent.ParentId, Parent.Parent.Name, Parent.Parent.Submission_Template__c';
            if (hasTempFld) accQuery += ', Parent.Parent.Temporary_Submission_Template__c';
            accQuery += ' FROM Account WHERE Id = :directAccountId LIMIT 1';

            List<Account> chain = (List<Account>) Database.query(accQuery, AccessLevel.USER_MODE);

            if (!chain.isEmpty()) {
                Account acct = chain[0];

                Id acctTmplId = resolveAccountTemplateId(acct, isPermanent, hasTempFld);
                if (acctTmplId != null) {
                    Candidate_Submission__c tmpl = getTemplateRecordById(acctTmplId);
                    if (tmpl != null && tmpl.Stage_Config_JSON__c != null) {
                        rawJson = tmpl.Stage_Config_JSON__c;
                        response.isInherited = true;
                        response.inheritedFromId = acct.Id;
                        response.inheritedFromName = acct.Name;
                        response.defaultAttachmentMode = tmpl.Default_Attachment_Mode__c;
                    }
                }
                if (rawJson == null) {
                    Candidate_Submission__c tmpl = getTemplateRecordForAccount(directAccountId);
                    if (tmpl != null && tmpl.Stage_Config_JSON__c != null) {
                        rawJson = tmpl.Stage_Config_JSON__c;
                        response.isInherited = true;
                        response.inheritedFromId = acct.Id;
                        response.inheritedFromName = acct.Name;
                        response.defaultAttachmentMode = tmpl.Default_Attachment_Mode__c;
                    }
                }

                if (rawJson == null && acct.ParentId != null) {
                    Id parentTmplId = resolveAccountTemplateId(acct.Parent, isPermanent, hasTempFld);
                    if (parentTmplId != null) {
                        Candidate_Submission__c tmpl = getTemplateRecordById(parentTmplId);
                        if (tmpl != null && tmpl.Stage_Config_JSON__c != null) {
                            rawJson = tmpl.Stage_Config_JSON__c;
                            response.isInherited = true;
                            response.inheritedFromId = acct.ParentId;
                            response.inheritedFromName = acct.Parent.Name;
                            response.defaultAttachmentMode = tmpl.Default_Attachment_Mode__c;
                        }
                    }
                }
                if (rawJson == null && acct.ParentId != null) {
                    Candidate_Submission__c tmpl = getTemplateRecordForAccount(acct.ParentId);
                    if (tmpl != null && tmpl.Stage_Config_JSON__c != null) {
                        rawJson = tmpl.Stage_Config_JSON__c;
                        response.isInherited = true;
                        response.inheritedFromId = acct.ParentId;
                        response.inheritedFromName = acct.Parent.Name;
                        response.defaultAttachmentMode = tmpl.Default_Attachment_Mode__c;
                    }
                }

                if (rawJson == null && acct.ParentId != null && acct.Parent.ParentId != null) {
                    Id grandparentTmplId = resolveAccountTemplateId(acct.Parent.Parent, isPermanent, hasTempFld);
                    if (grandparentTmplId != null) {
                        Candidate_Submission__c tmpl = getTemplateRecordById(grandparentTmplId);
                        if (tmpl != null && tmpl.Stage_Config_JSON__c != null) {
                            rawJson = tmpl.Stage_Config_JSON__c;
                            response.isInherited = true;
                            response.inheritedFromId = acct.Parent.ParentId;
                            response.inheritedFromName = acct.Parent.Parent.Name;
                            response.defaultAttachmentMode = tmpl.Default_Attachment_Mode__c;
                        }
                    }
                }
                if (rawJson == null && acct.ParentId != null && acct.Parent.ParentId != null) {
                    Candidate_Submission__c tmpl = getTemplateRecordForAccount(acct.Parent.ParentId);
                    if (tmpl != null && tmpl.Stage_Config_JSON__c != null) {
                        rawJson = tmpl.Stage_Config_JSON__c;
                        response.isInherited = true;
                        response.inheritedFromId = acct.Parent.ParentId;
                        response.inheritedFromName = acct.Parent.Parent.Name;
                        response.defaultAttachmentMode = tmpl.Default_Attachment_Mode__c;
                    }
                }
            }
        }

        if (String.isBlank(rawJson)) return response;

        rawJson = decodeHtml(rawJson);
        List<StageWrapper> stages = (List<StageWrapper>) JSON.deserialize(rawJson, List<StageWrapper>.class);
        Set<String> validKeys = getValidMdtKeys();
        validKeys.add('Review');
        List<StageWrapper> result = new List<StageWrapper>();
        for (StageWrapper w : stages) {
            if (validKeys.contains(w.stageKey)) result.add(w);
        }
        response.stages = result;
        return response;
    }

    @AuraEnabled
    public static void deleteSubmissionTemplate(Id jobId) {
        if (jobId == null) throw new AuraHandledException('Job ID is required.');
        String sObjName = Candidate_Submission__c.SObjectType.getDescribe().getName();
        String jobFieldName = ResumeStudioConfig.getSafeField(sObjName, 'Job__c');
        Boolean hasJobField = String.isNotBlank(jobFieldName);
        if (!hasJobField) return;

        String templateRtName = 'Submission_Template';
        String qJobField = String.escapeSingleQuotes(jobFieldName);
        String tmplSoql = 'SELECT Id FROM Candidate_Submission__c WHERE RecordType.DeveloperName = :templateRtName AND ' + qJobField + ' = :jobId';
        List<Candidate_Submission__c> jobTemplates = (List<Candidate_Submission__c>) Database.query(tmplSoql, AccessLevel.USER_MODE);
        if (!jobTemplates.isEmpty()) {
            delete as user jobTemplates;
        }
    }


    // ── 3. Save submission template for a Job ────────────────────────────────
    @AuraEnabled
    public static void saveSubmissionTemplate(Id jobId, String stagesJson, String templateName, String defaultAttachmentMode) {
        if (jobId == null)              throw new AuraHandledException('Job ID is required.');
        if (String.isBlank(stagesJson)) throw new AuraHandledException('Stage configuration is required.');

        String sObjName = Candidate_Submission__c.SObjectType.getDescribe().getName();
        String jobFieldName = ResumeStudioConfig.getSafeField(sObjName, 'Job__c');
        Boolean hasJobFld   = String.isNotBlank(jobFieldName);
        String jobObjName   = ResumeStudioConfig.getJobObjectName();
        Boolean hasJobObject = ResumeStudioConfig.isObjectAvailable(jobObjName);
        String tmplLookup   = safeField(jobObjName, ResumeStudioConfig.getJobTemplateLookupName());
        Boolean hasTmplLookup = String.isNotBlank(tmplLookup);

        String cleanJson = decodeHtml(stagesJson);
        try {
            JSON.deserialize(cleanJson, List<StageWrapper>.class);

            Id accountId = null;
            SObject jobRecordToUpdate = null;

            if (hasJobObject) {
                String accField = safeField(jobObjName, ResumeStudioConfig.getJobAccountLookup());
                String jobSoql = 'SELECT Id';
                if (String.isNotBlank(accField)) jobSoql += ', ' + accField;
                if (hasTmplLookup) jobSoql += ', ' + tmplLookup;
                jobSoql += ' FROM ' + jobObjName + ' WHERE Id = :jobId LIMIT 1';
                
                List<SObject> jobs = Database.query(jobSoql, AccessLevel.USER_MODE);
                if (!jobs.isEmpty()) {
                    jobRecordToUpdate = jobs[0];
                    if (String.isNotBlank(accField)) accountId = (Id) jobs[0].get(accField);
                }
            }

            Candidate_Submission__c record;

            // If user provides a name AND the Job has a lookup field, we save it as a shared template
            if (String.isNotBlank(templateName) && hasTmplLookup) {
                Id existingTmplId = (Id) jobRecordToUpdate.get(tmplLookup);
                if (existingTmplId != null) {
                    record = new Candidate_Submission__c(Id = existingTmplId);
                } else {
                    record = new Candidate_Submission__c(
                        RecordTypeId = submissionTemplateRtId(),
                        Account__c   = accountId
                    );
                }
                record.Template_Name__c = templateName;
            } else {
                // Legacy override mode (no lookup or no name)
                String templateRtName = 'Submission_Template';
                String existSoql = 'SELECT Id FROM Candidate_Submission__c WHERE RecordType.DeveloperName = :templateRtName';
                if (hasJobFld) {
                    existSoql += ' AND ' + String.escapeSingleQuotes(jobFieldName) + ' = :jobId';
                }
                existSoql += ' LIMIT 1';
                List<Candidate_Submission__c> existing = (List<Candidate_Submission__c>) Database.query(existSoql, AccessLevel.USER_MODE);
                
                record = existing.isEmpty()
                    ? new Candidate_Submission__c(
                        RecordTypeId = submissionTemplateRtId(),
                        Account__c   = accountId
                      )
                    : existing[0];
                
                if (hasJobFld) record.put(jobFieldName, jobId);
                if (String.isNotBlank(templateName)) record.Template_Name__c = templateName;
            }

            record.Stage_Config_JSON__c = cleanJson;
            if (String.isNotBlank(defaultAttachmentMode)) {
                record.Default_Attachment_Mode__c = defaultAttachmentMode;
            }
            record.Apply_To_Jobs__c     = false;

            upsert as user record;

            // Update Job lookup if applicable
            if (String.isNotBlank(templateName) && hasTmplLookup && jobRecordToUpdate != null) {
                if (jobRecordToUpdate.get(tmplLookup) != record.Id) {
                    jobRecordToUpdate.put(tmplLookup, record.Id);
                    update as user jobRecordToUpdate;
                }
            }

        } catch (Exception e) {
            throw new AuraHandledException('Failed to save template: ' + e.getMessage());
        }
    }

    // Returns Candidate_Submission__c for a given account, or null if none exists
    private static Candidate_Submission__c getTemplateRecordForAccount(Id accountId) {
        String sObjName = Candidate_Submission__c.SObjectType.getDescribe().getName();
        String jobFieldName = ResumeStudioConfig.getSafeField(sObjName, 'Job__c');
        Boolean hasJobFld   = String.isNotBlank(jobFieldName);
        String templateRtName = 'Submission_Template';
        String query = 'SELECT Stage_Config_JSON__c, Default_Attachment_Mode__c FROM Candidate_Submission__c WHERE RecordType.DeveloperName = :templateRtName AND Account__c = :accountId';
        if (hasJobFld) query += ' AND ' + String.escapeSingleQuotes(jobFieldName) + ' = null';
        query += ' LIMIT 1';
        List<Candidate_Submission__c> recs = Database.query(query, AccessLevel.USER_MODE);
        return (!recs.isEmpty()) ? recs[0] : null;
    }

    private static Candidate_Submission__c getTemplateRecordById(Id templateId) {
        if (templateId == null) return null;
        List<Candidate_Submission__c> recs = [
            SELECT Stage_Config_JSON__c, Template_Name__c, Default_Attachment_Mode__c
            FROM   Candidate_Submission__c
            WHERE  Id = :templateId
              AND  RecordType.DeveloperName = 'Submission_Template'
            WITH   USER_MODE
            LIMIT 1
        ];
        return recs.isEmpty() ? null : recs[0];
    }

    private static String getTemplateJsonById(Id templateId) {
        Candidate_Submission__c tmpl = getTemplateRecordById(templateId);
        return tmpl != null ? tmpl.Stage_Config_JSON__c : null;
    }

    private static Set<String> getValidMdtKeys() {
        Set<String> keys = new Set<String>();
        for (Candidate_Stage_Config__mdt mdt : [SELECT DeveloperName FROM Candidate_Stage_Config__mdt WITH USER_MODE LIMIT 1000]) {
            keys.add(mdt.DeveloperName);
        }
        return keys;
    }

    private static String decodeHtml(String raw) {
        if (String.isBlank(raw)) return raw;
        return raw.replace('&quot;', '"')
                  .replace('&#39;',  '\'')
                  .replace('&amp;',  '&')
                  .replace('&lt;',   '<')
                  .replace('&gt;',   '>');
    }

    private static Boolean isPermanentJobType(String jobType) {
        if (String.isBlank(jobType)) return true;
        String jt = jobType.trim().toLowerCase();
        return ResumeStudioConfig.getPermanentJobTypes().contains(jt);
    }

    private static Id resolveAccountTemplateId(Account acc, Boolean isPermanent, Boolean hasTempFld) {
        if (acc == null) return null;
        Id primaryId  = isPermanent ? acc.Submission_Template__c
                                    : (hasTempFld ? (Id)acc.get('Temporary_Submission_Template__c') : null);
        Id fallbackId = isPermanent ? (hasTempFld ? (Id)acc.get('Temporary_Submission_Template__c') : null)
                                    : acc.Submission_Template__c;
        if (primaryId != null)  return primaryId;
        if (fallbackId != null) return fallbackId;
        return null;
    }

    private static Id resolveCustomTemplateId(SObject record, Boolean isPermanent, String permField, String tempField) {
        if (record == null) return null;
        Id primaryId = null;
        Id fallbackId = null;
        if (isPermanent) {
            primaryId = (Id)record.get(permField);
            if (String.isNotBlank(tempField)) fallbackId = (Id)record.get(tempField);
        } else {
            if (String.isNotBlank(tempField)) primaryId = (Id)record.get(tempField);
            fallbackId = (Id)record.get(permField);
        }
        if (primaryId != null) return primaryId;
        if (fallbackId != null) return fallbackId;
        return null;
    }
}