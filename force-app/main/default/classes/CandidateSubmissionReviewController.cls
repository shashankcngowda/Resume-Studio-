public with sharing class CandidateSubmissionReviewController {

    @TestVisible
    private static final String STATUS_CLIENT_RECRUITER = 'Submitted to Client Recruiter';

    // Resolve a field name from the schema map, trying bare name and RSPB__ prefix
    private static String resolveField(Map<String, Schema.SObjectField> fieldMap, String fieldName) {
        String lower = fieldName.toLowerCase();
        if (fieldMap.containsKey(lower)) {
            return fieldMap.get(lower).getDescribe().getName();
        }
        String namespaced = 'rspb__' + lower;
        if (fieldMap.containsKey(namespaced)) {
            return fieldMap.get(namespaced).getDescribe().getName();
        }
        return null;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Get Review Button configurations from Custom Metadata
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=true)
    public static Map<String, Boolean> getReviewButtonConfigs() {
        Map<String, Boolean> configs = new Map<String, Boolean>();
        // Default values if no records are found
        configs.put('Open_Wizard', true);
        configs.put('Submit_to_AM', true);
        configs.put('Needs_Resubmit', true);
        configs.put('Reject', true);
        configs.put('Submit_to_Client', true);
        
        try {
            for (Submission_Review_Button__mdt btn : [SELECT DeveloperName, Is_Active__c FROM Submission_Review_Button__mdt WITH USER_MODE LIMIT 1000]) {
                configs.put(btn.DeveloperName, btn.Is_Active__c);
            }
        } catch (Exception e) {
            System.debug('Error fetching Submission_Review_Button__mdt: ' + e.getMessage());
        }
        
        return configs;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Get submission header context (Candidate, Account, Job, Account Manager)
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static Map<String, String> getSubmissionContext(Id submissionId) {
        if (submissionId == null) throw new AuraHandledException('Submission ID is required.');

        // Get the actual API name of the object (e.g. RSPB__Candidate_Submission__c)
        String objApiName = Schema.SObjectType.Candidate_Submission__c.getName();
        Map<String, Schema.SObjectField> fieldMap = Schema.SObjectType.Candidate_Submission__c.fields.getMap();

        Boolean hasJobField = fieldMap.containsKey('job__c') || fieldMap.containsKey('rspb__job__c');
        String jaLookupName = ResumeStudioConfig.getJobApplicantLookupName();
        Boolean hasJaField = jaLookupName != null && fieldMap.containsKey(jaLookupName.toLowerCase());

        // Resolve field API names directly from schema
        String candidateField = resolveField(fieldMap, 'Candidate__c');
        String candidateRel = candidateField != null ? candidateField.replace('__c', '__r') : null;
        String accountField = resolveField(fieldMap, 'Account__c');
        String accountRel = accountField != null ? accountField.replace('__c', '__r') : null;
        String amField = resolveField(fieldMap, 'Account_Manager__c');
        String amRel = amField != null ? amField.replace('__c', '__r') : null;
        String jobField = resolveField(fieldMap, 'Job__c');
        String jobRel = jobField != null ? jobField.replace('__c', '__r') : null;
        String approvalField = resolveField(fieldMap, 'Approval_Status__c');
        String reviewerField = resolveField(fieldMap, 'Reviewer_Comments__c');

        // Build dynamic SOQL
        List<String> selectFields = new List<String>{ 'Id', 'Name', 'CreatedDate' };
        if (candidateField != null) { selectFields.add(candidateField); selectFields.add(candidateRel + '.Name'); }
        if (accountField != null) selectFields.add(accountRel + '.Name');
        if (amField != null) {
            selectFields.add(amRel + '.Name');
            selectFields.add(amRel + '.Email');
        }
        if (approvalField != null) selectFields.add(approvalField);
        if (reviewerField != null) selectFields.add(reviewerField);
        if (hasJobField && jobRel != null) selectFields.add(jobRel + '.Name');
        if (hasJaField) selectFields.add(jaLookupName);

        String soql = 'SELECT ' + String.join(selectFields, ', ')
            + ' FROM ' + objApiName + ' WHERE Id = :submissionId LIMIT 1';
        SObject sub = Database.queryWithBinds(soql, new Map<String, Object>{ 'submissionId' => submissionId }, AccessLevel.USER_MODE)[0];

        Map<String, String> ctx = new Map<String, String>();
        ctx.put('submissionName',     sub.get('Name') != null ? String.valueOf(sub.get('Name')) : '');
        ctx.put('createdDate',        sub.get('CreatedDate') != null ? String.valueOf(sub.get('CreatedDate')) : '');
        ctx.put('candidateId',        candidateField != null && sub.get(candidateField) != null ? String.valueOf(sub.get(candidateField)) : '');
        ctx.put('approvalStatus',     approvalField != null && sub.get(approvalField) != null ? String.valueOf(sub.get(approvalField)) : '');
        ctx.put('reviewerComments',   reviewerField != null && sub.get(reviewerField) != null ? String.valueOf(sub.get(reviewerField)) : '');

        ctx.put('candidateName',      candidateRel != null && sub.getSObject(candidateRel) != null ? (String) sub.getSObject(candidateRel).get('Name') : '');
        ctx.put('accountName',        accountRel != null && sub.getSObject(accountRel) != null ? (String) sub.getSObject(accountRel).get('Name') : '');
        ctx.put('accountManagerName', amRel != null && sub.getSObject(amRel) != null ? (String) sub.getSObject(amRel).get('Name') : '');
        ctx.put('accountManagerEmail',amRel != null && sub.getSObject(amRel) != null && sub.getSObject(amRel).get('Email') != null ? (String) sub.getSObject(amRel).get('Email') : '');

        String jobName = '';
        if (hasJobField && jobRel != null && sub.getSObject(jobRel) != null) {
            SObject jobRef = sub.getSObject(jobRel);
            jobName = jobRef.get('Name') != null ? String.valueOf(jobRef.get('Name')) : '';
        }
        ctx.put('jobName', jobName);
        
        String jaId = '';
        if (hasJaField && sub.get(jaLookupName) != null) {
            jaId = String.valueOf(sub.get(jaLookupName));
        }
        ctx.put('jobApplicantId', jaId);
        
        return ctx;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Get dynamic stage completion status driven by Candidate_Stage_Config__mdt
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static List<Map<String, Object>> getSubmissionStageStatus(Id submissionId) {
        if (submissionId == null) {
            throw new AuraHandledException('Submission ID is required.');
        }

        // ── 1. Find the job and account for this submission ─────────────────
        String objApiName = Schema.SObjectType.Candidate_Submission__c.getName();
        Map<String, Schema.SObjectField> fieldMap = Schema.SObjectType.Candidate_Submission__c.fields.getMap();
        Boolean hasJobField  = fieldMap.containsKey('job__c') || fieldMap.containsKey('rspb__job__c');
        String jaLookupName  = ResumeStudioConfig.getJobApplicantLookupName();
        String jaRelName     = jaLookupName != null && jaLookupName.endsWithIgnoreCase('__c') ? jaLookupName.substring(0, jaLookupName.length() - 3) + '__r' : jaLookupName;
        Boolean hasJaField   = jaLookupName != null && fieldMap.containsKey(jaLookupName.toLowerCase());
        String jaAccField    = hasJaField ? ResumeStudioConfig.getSafeField(ResumeStudioConfig.getJobApplicantObjectName(), 'Account__c') : null;
        String jaJobField    = hasJaField ? ResumeStudioConfig.getSafeField(ResumeStudioConfig.getJobApplicantObjectName(), 'Job__c') : null;
        String jobObjName    = ResumeStudioConfig.getJobObjectName();
        Boolean hasJobObj    = ResumeStudioConfig.isObjectAvailable(jobObjName);

        String candidateField = resolveField(fieldMap, 'Candidate__c');
        String candidateRel = candidateField != null ? candidateField.replace('__c', '__r') : null;
        String accountField = resolveField(fieldMap, 'Account__c');
        String jobField = resolveField(fieldMap, 'Job__c');
        String stageConfigField = resolveField(fieldMap, 'Stage_Config_JSON__c');
        String docSelectionField = resolveField(fieldMap, 'Document_Selection_JSON__c');

        List<String> subFields = new List<String>{ 'Id' };
        if (accountField != null) subFields.add(accountField);
        if (candidateRel != null) subFields.add(candidateRel + '.AccountId');
        if (hasJobField && jobField != null) subFields.add(jobField);
        if (hasJaField) subFields.add(jaLookupName);
        if (jaAccField != null) subFields.add(jaRelName + '.' + jaAccField);
        if (jaJobField != null) subFields.add(jaRelName + '.' + jaJobField);
        if (stageConfigField != null) subFields.add(stageConfigField);
        if (docSelectionField != null) subFields.add(docSelectionField);

        String subSoql = 'SELECT ' + String.join(subFields, ', ')
            + ' FROM ' + objApiName + ' WHERE Id = :submissionId LIMIT 1';
        SObject subRecord = Database.queryWithBinds(subSoql, new Map<String, Object>{ 'submissionId' => submissionId }, AccessLevel.USER_MODE)[0];

        Id jobId = hasJobField && jobField != null ? (Id) subRecord.get(jobField) : null;
        if (jobId == null && hasJaField) {
            try {
                SObject jaRef = subRecord.getSObject(jaRelName);
                if (jaRef != null && hasJobObj && jaJobField != null && jaRef.get(jaJobField) != null) {
                    jobId = (Id) jaRef.get(jaJobField);
                }
            } catch (Exception e) {
                System.debug('Error fetching jaRef: ' + e.getMessage());
            }
        }

        Id accountId = accountField != null ? (Id) subRecord.get(accountField) : null;
        if (accountId == null && hasJaField) {
            try {
                SObject jaRef = subRecord.getSObject(jaRelName);
                if (jaRef != null && jaAccField != null && jaRef.get(jaAccField) != null) {
                    accountId = (Id) jaRef.get(jaAccField);
                }
            } catch (Exception e) {
                System.debug('Error fetching jaRef: ' + e.getMessage());
            }
        }
        if (accountId == null && candidateRel != null && subRecord.getSObject(candidateRel) != null) {
            SObject candRef = subRecord.getSObject(candidateRel);
            if (candRef.get('AccountId') != null) {
                accountId = (Id) candRef.get('AccountId');
            }
        }

        // ── 2. Load ALL MDT stage configs ────────────────────────────────────
        List<Candidate_Stage_Config__mdt> allMdtStages = [
            SELECT DeveloperName, Stage_Key__c, Stage_Label__c, Icon_Name__c,
                   Submission_Field_API_Name__c, Stage_Order__c
            FROM Candidate_Stage_Config__mdt
            WITH USER_MODE
            ORDER BY Stage_Order__c ASC LIMIT 1000
        ];
        Map<String, Candidate_Stage_Config__mdt> mdtByKey = new Map<String, Candidate_Stage_Config__mdt>();
        for (Candidate_Stage_Config__mdt mdt : allMdtStages) {
            mdtByKey.put(mdt.DeveloperName, mdt);
            if (String.isNotBlank(mdt.Stage_Key__c)) mdtByKey.put(mdt.Stage_Key__c, mdt);
        }

        // ── 3. Determine which stages to show ────────────────────────────────
        List<Candidate_Stage_Config__mdt> stagesToShow = new List<Candidate_Stage_Config__mdt>();
        
        CandidateSubmissionController.TemplateContext tmplCtx = null;
        
        // 1. Try to get the selectedTemplateId from the submission's saved draft state
        if (docSelectionField != null) {
            String savedSelection = (String) subRecord.get(docSelectionField);
            if (String.isNotBlank(savedSelection)) {
                try {
                    Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(savedSelection);
                    if (parsed.containsKey('selectedTemplateId') && parsed.get('selectedTemplateId') != null) {
                        String templateId = (String) parsed.get('selectedTemplateId');
                        
                        // Query the template record to get its configured stages
                        List<Candidate_Submission__c> templates = [
                            SELECT Stage_Config_JSON__c FROM Candidate_Submission__c 
                            WHERE Id = :templateId WITH USER_MODE LIMIT 1
                        ];
                        if (!templates.isEmpty() && String.isNotBlank(templates[0].Stage_Config_JSON__c)) {
                            String rawTmplJson = templates[0].Stage_Config_JSON__c;
                            rawTmplJson = rawTmplJson.replace('&quot;', '"').replace('&#39;', '\'').replace('&amp;', '&').replace('&lt;', '<').replace('&gt;', '>');
                            List<CandidateSubmissionController.SubmissionStageWrapper> savedStages = (List<CandidateSubmissionController.SubmissionStageWrapper>) JSON.deserialize(rawTmplJson, List<CandidateSubmissionController.SubmissionStageWrapper>.class);
                            tmplCtx = new CandidateSubmissionController.TemplateContext();
                            tmplCtx.stages = savedStages;
                        }
                    }
                } catch (Exception e) {
                    System.debug('Error parsing Document_Selection_JSON__c for selectedTemplateId: ' + e.getMessage());
                }
            }
        }
        
        // 2. Fallback to Stage_Config_JSON__c on the submission record if available
        if ((tmplCtx == null || tmplCtx.stages == null || tmplCtx.stages.isEmpty()) && stageConfigField != null) {
            String savedConfig = (String) subRecord.get(stageConfigField);
            if (String.isNotBlank(savedConfig)) {
                try {
                    String rawSavedJson = savedConfig.replace('&quot;', '"').replace('&#39;', '\'').replace('&amp;', '&').replace('&lt;', '<').replace('&gt;', '>');
                    List<CandidateSubmissionController.SubmissionStageWrapper> savedStages = (List<CandidateSubmissionController.SubmissionStageWrapper>) JSON.deserialize(rawSavedJson, List<CandidateSubmissionController.SubmissionStageWrapper>.class);
                    tmplCtx = new CandidateSubmissionController.TemplateContext();
                    tmplCtx.stages = savedStages;
                } catch (Exception e) {
                    System.debug('Error parsing Stage_Config_JSON__c: ' + e.getMessage());
                }
            }
        }

        // 3. Fallback to default Job/Account logic
        if (tmplCtx == null || tmplCtx.stages == null || tmplCtx.stages.isEmpty()) {
            tmplCtx = CandidateSubmissionController.getSubmissionTemplateContext(jobId, accountId);
        }
        
        if (tmplCtx != null && tmplCtx.stages != null && !tmplCtx.stages.isEmpty()) {
            for (CandidateSubmissionController.SubmissionStageWrapper wrapper : tmplCtx.stages) {
                if (wrapper.isActive && wrapper.stageKey != 'Review') {
                    Candidate_Stage_Config__mdt mdt = mdtByKey.get(wrapper.stageKey);
                    if (mdt != null) {
                        stagesToShow.add(mdt);
                    }
                }
            }
        }

        if (stagesToShow.isEmpty()) {
            for (Candidate_Stage_Config__mdt mdt : allMdtStages) {
                if (mdt.DeveloperName != 'Review') {
                    if (mdt.Stage_Key__c != null && mdt.Stage_Key__c.containsIgnoreCase('Skill')) {
                        continue;
                    }
                    stagesToShow.add(mdt);
                }
            }
        }

        // ── 4. Build field set for dynamic SOQL ──────────────────────────────
        Set<String> fieldSet = new Set<String>();
        // fieldMap already declared above
        
        List<String> rawFields = new List<String>();
        for (Candidate_Stage_Config__mdt mdt : stagesToShow) {
            if (String.isNotBlank(mdt.Submission_Field_API_Name__c)) {
                rawFields.add(mdt.Submission_Field_API_Name__c);
            }
        }
        Map<String, String> safeFieldMap = ResumeStudioConfig.getSafeFieldMap(Candidate_Submission__c.sObjectType.getDescribe().getName(), rawFields);
        
        for (Candidate_Stage_Config__mdt mdt : stagesToShow) {
            if (String.isNotBlank(mdt.Submission_Field_API_Name__c)) {
                String safeField = safeFieldMap.get(mdt.Submission_Field_API_Name__c);
                if (safeField != null && fieldMap.containsKey(safeField.toLowerCase())) {
                    fieldSet.add(safeField);
                    // Update in memory so sub.get() uses the exact resolved field name later
                    mdt.Submission_Field_API_Name__c = safeField;
                }
            }
        }

        Candidate_Submission__c sub = new Candidate_Submission__c();
        String soql = 'SELECT Document_Selection_JSON__c';
        if (!fieldSet.isEmpty()) {
            soql += ', ' + String.join(new List<String>(fieldSet), ', ');
        }
        soql += ' FROM Candidate_Submission__c WHERE Id = :submissionId LIMIT 1';
        List<Candidate_Submission__c> subs = Database.queryWithBinds(soql, new Map<String, Object>{ 'submissionId' => submissionId }, AccessLevel.USER_MODE);
        if (!subs.isEmpty()) sub = subs[0];

        Map<String, Object> docMap = new Map<String, Object>();
        Map<String, Object> stageStatusMap = new Map<String, Object>();
        if (sub != null && String.isNotBlank(sub.Document_Selection_JSON__c)) {
            try {
                Map<String, Object> parsedJson = (Map<String, Object>) JSON.deserializeUntyped(sub.Document_Selection_JSON__c);
                if (parsedJson.containsKey('documents') && parsedJson.get('documents') != null) {
                    Map<String, Object> docs = (Map<String, Object>) parsedJson.get('documents');
                    for (String k : docs.keySet()) {
                        docMap.put(k, docs.get(k));
                    }
                }
                if (parsedJson.containsKey('stageStatus') && parsedJson.get('stageStatus') != null) {
                    Map<String, Object> statuses = (Map<String, Object>) parsedJson.get('stageStatus');
                    for (String k : statuses.keySet()) {
                        stageStatusMap.put(k, statuses.get(k));
                    }
                }
            } catch (Exception e) {
                System.debug('Error parsing Document_Selection_JSON__c: ' + e.getMessage());
            }
        }

        List<Map<String, Object>> result = new List<Map<String, Object>>();
        for (Candidate_Stage_Config__mdt mdt : stagesToShow) {
            Boolean completed = false;
            String stageKey = mdt.Stage_Key__c != null ? mdt.Stage_Key__c : mdt.DeveloperName;

            if (docMap.containsKey(stageKey) && docMap.get(stageKey) != null && String.isNotBlank(String.valueOf(docMap.get(stageKey)))) {
                completed = true;
            } else {
                String apiName = String.isNotBlank(mdt.Submission_Field_API_Name__c) ? mdt.Submission_Field_API_Name__c : (stageKey.endsWith('__c') ? stageKey : stageKey + '__c');
                
                if (stageStatusMap.containsKey(apiName)) {
                    Object statusVal = stageStatusMap.get(apiName);
                    if (statusVal instanceof Boolean && (Boolean)statusVal == true) {
                        completed = true;
                    } else if (statusVal instanceof String && String.valueOf(statusVal) == 'Completed') {
                        completed = true;
                    }
                } else if (String.isNotBlank(mdt.Submission_Field_API_Name__c)) {
                    Object fieldVal = null;
                    try {
                        fieldVal = sub.get(mdt.Submission_Field_API_Name__c);
                    } catch (Exception e) {}
                    
                    if (fieldVal instanceof Boolean && (Boolean)fieldVal == true) {
                        completed = true;
                    } else if (fieldVal instanceof String && String.valueOf(fieldVal) == 'Completed') {
                        completed = true;
                    }
                }
            }

            Map<String, Object> entry = new Map<String, Object>();
            entry.put('stageKey', stageKey);
            entry.put('stageLabel', mdt.Stage_Label__c);
            entry.put('iconName', mdt.Icon_Name__c != null ? mdt.Icon_Name__c : 'utility:file');
            entry.put('completed', completed);
            result.add(entry);
        }

        return result;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Get all related ContentDocuments for a submission to display previews
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static List<Map<String, String>> getSubmissionDocuments(Id submissionId) {
        if (submissionId == null) return new List<Map<String, String>>();
        List<ContentDocumentLink> links = [
            SELECT ContentDocument.Id, ContentDocument.Title, ContentDocument.FileType
            FROM ContentDocumentLink
            WHERE LinkedEntityId = :submissionId
            WITH USER_MODE
            ORDER BY ContentDocument.CreatedDate DESC
        ];
        List<Map<String, String>> docs = new List<Map<String, String>>();
        for (ContentDocumentLink link : links) {
            docs.add(new Map<String, String>{
                'id'    => link.ContentDocument.Id,
                'title' => link.ContentDocument.Title,
                'type'  => link.ContentDocument.FileType
            });
        }
        return docs;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Default Email Recipient logic
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static Map<String, Object> getEmailDefaults(Id recordId, String action) {
        Map<String, Object> defaults = new Map<String, Object>();
        if (recordId == null) return defaults;

        String objApiName = Schema.SObjectType.Candidate_Submission__c.getName();
        Map<String, Schema.SObjectField> fieldMap = Schema.SObjectType.Candidate_Submission__c.fields.getMap();
        
        String amField = resolveField(fieldMap, 'Account_Manager__c');
        String amRel = amField != null ? amField.replace('__c', '__r') : null;
        
        String jaField = ResumeStudioConfig.getSafeField(objApiName, ResumeStudioConfig.getJobApplicantLookupName());
        String candidateField = resolveField(fieldMap, 'Candidate__c');

        List<String> selectFields = new List<String>{ 'Id' };
        if (amField != null) selectFields.add(amRel + '.Email, ' + amRel + '.Name');
        if (jaField != null) selectFields.add(jaField);
        if (candidateField != null) selectFields.add(candidateField);

        String soql = 'SELECT ' + String.join(selectFields, ', ') + ' FROM ' + objApiName + ' WHERE Id = :recordId LIMIT 1';
        SObject sub = Database.queryWithBinds(soql, new Map<String, Object>{ 'recordId' => recordId }, AccessLevel.USER_MODE)[0];

        List<Map<String, String>> toRecipients = new List<Map<String, String>>();
        
        if (action == 'Submitted to Account manager' || action == 'Submit to AM') {
            if (amField != null && sub.getSObject(amRel) != null && String.isNotBlank((String) sub.getSObject(amRel).get('Email'))) {
                toRecipients.add(new Map<String, String>{
                    'name' => (String) sub.getSObject(amRel).get('Name'),
                    'email' => (String) sub.getSObject(amRel).get('Email'),
                    'isAutoFill' => 'true'
                });
            } else {
                // Fallback to Job Applicant -> Account Manager
                if (jaField != null && sub.get(jaField) != null) {
                    Id jobAppId = (Id) sub.get(jaField);
                    String jobApplicantObjName = ResumeStudioConfig.getJobApplicantObjectName();
                    String jaAmField = ResumeStudioConfig.getSafeField(jobApplicantObjName, ResumeStudioConfig.getJobApplicantAccountManagerField());
                    
                    if (jaAmField != null) {
                        String amRelJa = jaAmField.endsWith('__c') ? jaAmField.replace('__c', '__r') : jaAmField;
                        if (amRelJa.endsWith('Id')) amRelJa = amRelJa.substring(0, amRelJa.length() - 2);
                        
                        String jaSoql = 'SELECT ' + jaAmField + ', ' + amRelJa + '.Name, ' + amRelJa + '.Email FROM ' + jobApplicantObjName + ' WHERE Id = :jobAppId LIMIT 1';
                        try {
                            SObject jaRecord = Database.queryWithBinds(jaSoql, new Map<String, Object>{ 'jobAppId' => jobAppId }, AccessLevel.USER_MODE)[0];
                            SObject amRecord = jaRecord.getSObject(amRelJa);
                            if (amRecord != null && String.isNotBlank((String) amRecord.get('Email'))) {
                                toRecipients.add(new Map<String, String>{
                                    'name' => (String) amRecord.get('Name'),
                                    'email' => (String) amRecord.get('Email'),
                                    'isAutoFill' => 'true'
                                });
                            }
                        } catch (Exception e) {}
                    }
                }
                
                // Fallback to Contact if still empty
                if (toRecipients.isEmpty() && candidateField != null && sub.get(candidateField) != null) {
                    Id candidateId = (Id) sub.get(candidateField);
                    String contactAmField = ResumeStudioConfig.getSafeField('Contact', ResumeStudioConfig.getJobApplicantAccountManagerField());
                    if (contactAmField != null) {
                        String cRel = contactAmField.endsWith('__c') ? contactAmField.replace('__c', '__r') : contactAmField;
                        if (cRel.endsWith('Id')) cRel = cRel.substring(0, cRel.length() - 2);
                        String cSoql = 'SELECT ' + contactAmField + ', ' + cRel + '.Name, ' + cRel + '.Email FROM Contact WHERE Id = :candidateId LIMIT 1';
                        try {
                            SObject cRecord = Database.queryWithBinds(cSoql, new Map<String, Object>{ 'candidateId' => candidateId }, AccessLevel.USER_MODE)[0];
                            SObject amRecord = cRecord.getSObject(cRel);
                            if (amRecord != null && String.isNotBlank((String) amRecord.get('Email'))) {
                                toRecipients.add(new Map<String, String>{
                                    'name' => (String) amRecord.get('Name'),
                                    'email' => (String) amRecord.get('Email'),
                                    'isAutoFill' => 'true'
                                });
                            }
                        } catch (Exception e) {}
                    }
                }
            }
        } else if (action == 'Approved' || action == 'Submit to Client') {
            if (jaField != null && sub.get(jaField) != null) {
                Id jobAppId = (Id) sub.get(jaField);
                String jobApplicantObjName = ResumeStudioConfig.getJobApplicantObjectName();
                String jaHmField = ResumeStudioConfig.getSafeField(jobApplicantObjName, ResumeStudioConfig.getJobApplicantHiringManagerField());
                
                if (jaHmField != null) {
                    String hmRel = jaHmField.endsWith('__c') ? jaHmField.replace('__c', '__r') : jaHmField;
                    if (hmRel.endsWith('Id')) hmRel = hmRel.substring(0, hmRel.length() - 2);
                    
                    String jaSoql = 'SELECT ' + jaHmField + ', ' + hmRel + '.Name, ' + hmRel + '.Email FROM ' + jobApplicantObjName + ' WHERE Id = :jobAppId LIMIT 1';
                    try {
                        SObject jaRecord = Database.queryWithBinds(jaSoql, new Map<String, Object>{ 'jobAppId' => jobAppId }, AccessLevel.USER_MODE)[0];
                        SObject hmRecord = jaRecord.getSObject(hmRel);
                        if (hmRecord != null && String.isNotBlank((String) hmRecord.get('Email'))) {
                            toRecipients.add(new Map<String, String>{
                                'name' => (String) hmRecord.get('Name'),
                                'email' => (String) hmRecord.get('Email'),
                                'isAutoFill' => 'true'
                            });
                        }
                    } catch (Exception e) {
                        System.debug('Error querying Hiring Manager from Job Applicant: ' + e.getMessage());
                    }
                }
            }
        }

        defaults.put('to', toRecipients);
        defaults.put('cc', new List<Map<String, String>>());
        defaults.put('bcc', new List<Map<String, String>>());
        return defaults;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Email Template Folders
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static List<Map<String, String>> getEmailTemplateFolders() {
        List<Map<String, String>> result = new List<Map<String, String>>();
        
        // Only return folders containing 'RSP' in the name
        for (Folder f : [SELECT Id, Name FROM Folder WHERE Type = 'Email' AND Name LIKE '%RSP%' WITH USER_MODE ORDER BY Name ASC]) {
            result.add(new Map<String, String>{ 'id' => f.Id, 'name' => f.Name });
        }
        
        return result;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Email Templates By Folder
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static List<EmailTemplate> getEmailTemplatesByFolder(Id folderId) {
        return [SELECT Id, Name FROM EmailTemplate WHERE FolderId = :folderId AND isActive = true WITH USER_MODE ORDER BY Name ASC];
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Default Template For Action
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static Map<String, String> getDefaultTemplateForAction(Id recordId, String action) {
        // You can add logic here to map specific templates based on action ('Approved', 'Rejected', etc)
        // For now, return null so the LWC doesn't crash
        return null;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Render Email Template
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static Map<String, String> renderEmailTemplate(Id recordId, Id templateId) {
        Boolean hasJobField = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('job__c');
        Boolean hasJobApplicantField = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('job_applicant__c');
        String soql = 'SELECT Candidate__c, Name, Candidate__r.Name, Candidate__r.FirstName,'
            + ' Approval_Status__c, Reviewer_Comments__c'
            + (hasJobField ? ', Job__r.Name' : '')
            + (hasJobApplicantField ? ', Job_Applicant__c' : '')
            + ' FROM Candidate_Submission__c WHERE Id = :recordId LIMIT 1';
        Candidate_Submission__c sub = (Candidate_Submission__c) Database.queryWithBinds(soql, new Map<String, Object>{ 'recordId' => recordId }, AccessLevel.USER_MODE)[0];
        Id whoId = sub.Candidate__c;
        Id whatIdToUse = recordId;
        if (hasJobApplicantField && sub.get('Job_Applicant__c') != null) {
            whatIdToUse = (Id)sub.get('Job_Applicant__c');
        }
        
        String jobName = '';
        String accountName = '';
        if (hasJobField && sub.getSObject('Job__r') != null) {
            jobName = sub.getSObject('Job__r').get('Name') != null ? String.valueOf(sub.getSObject('Job__r').get('Name')) : '';
        }
        
        Messaging.SingleEmailMessage email;
        try {
            // Render the email with candidate as WhoId and submission (or job applicant) as WhatId
            email = Messaging.renderStoredEmailTemplate(templateId, whoId, whatIdToUse);
        } catch (Exception e) {
            // Fallback: if whatIdToUse (e.g., Job_Applicant__c) failed because the template 
            // is strictly bound to Candidate_Submission__c, try rendering with the submission recordId instead.
            if (whatIdToUse != recordId) {
                try {
                    email = Messaging.renderStoredEmailTemplate(templateId, whoId, recordId);
                } catch (Exception e2) {
                    throw new AuraHandledException('Failed to render template: ' + e2.getMessage());
                }
            } else {
                throw new AuraHandledException('Failed to render template: ' + e.getMessage());
            }
        }
        
        String subject = email.getSubject();
        String body = email.getHtmlBody() != null ? email.getHtmlBody() : email.getPlainTextBody();
        
        // Fallback for Lightning HML syntax in Classic templates that didn't resolve
        if (body != null) {
            body = body.replace('{{{Candidate_Submission__c.Candidate__r.Name}}}', sub.Candidate__r?.Name != null ? sub.Candidate__r.Name : '');
            body = body.replace('{{{Candidate_Submission__c.Job__r.Name}}}', jobName);
            
            // Fallback for Job_Applicant__c templates used with Candidate_Submission__c
            String candName = sub.Candidate__r?.Name != null ? sub.Candidate__r.Name : '';
            body = body.replace('{!Job_Applicant__c.Account_job__c}', accountName);
            body = body.replace('{!Job_Applicant__c.Candidate__c}', candName);
            body = body.replace('{{{Job_Applicant__c.Account_job__c}}}', accountName);
            body = body.replace('{{{Job_Applicant__c.Candidate__c}}}', candName);
            
            // Support for generic classic syntax
            body = body.replace('{!Candidate_Submission__c.Candidate__r.Name}', candName);
            body = body.replace('{!Candidate_Submission__c.Job__r.Name}', jobName);

            body = body.replace('{{{Candidate_Submission__c.Name}}}', sub.Name != null ? sub.Name : '');
            body = body.replace('{{{Candidate_Submission__c.Approval_Status__c}}}', sub.Approval_Status__c != null ? sub.Approval_Status__c : '');
            body = body.replace('{{{Candidate_Submission__c.Reviewer_Comments__c}}}', sub.Reviewer_Comments__c != null ? sub.Reviewer_Comments__c : '');
            body = body.replace('{{{Recipient.FirstName}}}', sub.Candidate__r?.FirstName != null ? sub.Candidate__r.FirstName : '');
            body = body.replace('{{{Contact.FirstName}}}', sub.Candidate__r?.FirstName != null ? sub.Candidate__r.FirstName : '');
        }
        if (subject != null) {
            subject = subject.replace('{{{Candidate_Submission__c.Name}}}', sub.Name != null ? sub.Name : '');
        }
        
        Map<String, String> result = new Map<String, String>();
        result.put('subject', subject);
        result.put('body', body);
        return result;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Search Contacts for Email Recipients
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static List<Map<String, String>> searchContacts(String searchTerm) {
        List<Map<String, String>> results = new List<Map<String, String>>();
        if (String.isBlank(searchTerm) || searchTerm.length() < 2) return results;
        String searchKey = '%' + searchTerm + '%';
        for (User u : [SELECT Id, Name, Email FROM User WHERE (Name LIKE :searchKey OR Email LIKE :searchKey) AND Email != null AND IsActive = true WITH USER_MODE LIMIT 10]) {
            results.add(new Map<String, String>{ 'Id' => u.Id, 'Name' => u.Name, 'Email' => u.Email });
        }
        return results;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Build email context matching submission details and update status
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static Map<String, Object> sendEmailAndUpdateStatus(
        Id recordId, 
        String status, 
        String comments, 
        String toAddress, 
        String ccAddress, 
        String bccAddress, 
        String subject, 
        String body
    ) {
        Map<String, Object> result = new Map<String, Object>();
        if (recordId == null || recordId.getSObjectType() != Candidate_Submission__c.SObjectType
            || !Schema.sObjectType.Candidate_Submission__c.isAccessible()
            || !Schema.sObjectType.Candidate_Submission__c.isUpdateable()) {
            throw new AuraHandledException('You do not have permission to update this submission.');
        }
        // Validate every recipient before anything is sent or logged
        List<String> toList  = RspStudioUtils.parseEmailList(toAddress);
        List<String> ccList  = RspStudioUtils.parseEmailList(ccAddress);
        List<String> bccList = RspStudioUtils.parseEmailList(bccAddress);
        toAddress  = RspStudioUtils.joinEmailList(toList);
        ccAddress  = RspStudioUtils.joinEmailList(ccList);
        bccAddress = RspStudioUtils.joinEmailList(bccList);
        Savepoint sp = Database.setSavepoint();

        try {
            Boolean hasJobFld = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('job__c');
            String jaField = ResumeStudioConfig.getSafeField(Candidate_Submission__c.sObjectType.getDescribe().getName(), ResumeStudioConfig.getJobApplicantLookupName());
            String recruiterField = null;
            // Use the configured recruiter field first; fall back to auto-detection below when not set
            if (jaField != null && String.isNotBlank(ResumeStudioConfig.getSettings().Job_App_Recruiter_Field__c)) {
                recruiterField = ResumeStudioConfig.getJobApplicantRecruiterField();
            }
            if (jaField != null && recruiterField == null) {
                try {
                    Schema.DescribeFieldResult jaFieldDesc = Candidate_Submission__c.sObjectType.getDescribe().fields.getMap().get(jaField.toLowerCase()).getDescribe();
                    if (jaFieldDesc.getReferenceTo().size() > 0) {
                        Map<String, Schema.SObjectField> jaFields = jaFieldDesc.getReferenceTo()[0].getDescribe().fields.getMap();
                        if (jaFields.containsKey('recruiter__c')) {
                            recruiterField = jaFields.get('recruiter__c').getDescribe().getName();
                        } else if (jaFields.containsKey('avtrrt__recruiter__c')) {
                            recruiterField = jaFields.get('avtrrt__recruiter__c').getDescribe().getName();
                        } else if (jaFields.containsKey('rspb__recruiter__c')) {
                            recruiterField = jaFields.get('rspb__recruiter__c').getDescribe().getName();
                        }
                    }
                    if (recruiterField != null && recruiterField.toLowerCase().startsWith('rspb__')) {
                        recruiterField = recruiterField.substring(6);
                    }
                } catch (Exception e) {
                    System.debug('Error detecting recruiter field: ' + e.getMessage());
                }
            }
            String sendSoql = 'SELECT Id, Account_Manager__r.Email, Approval_Status__c'
                + (hasJobFld ? ', Job__r.Id' : '');
            if (jaField != null) {
                sendSoql += ', ' + jaField;
                if (recruiterField != null) {
                    String jaRel = jaField.endsWith('__c') ? jaField.replace('__c', '__r') : jaField;
                    if (jaRel.endsWith('Id')) jaRel = jaRel.substring(0, jaRel.length() - 2);
                    String recRel = recruiterField.endsWith('__c') ? recruiterField.replace('__c', '__r') : recruiterField;
                    if (recRel.endsWith('Id')) recRel = recRel.substring(0, recRel.length() - 2);
                    sendSoql += ', ' + jaRel + '.' + recRel + '.Name, ' + jaRel + '.' + recRel + '.Email';
                }
            }
            sendSoql += ' FROM Candidate_Submission__c WHERE Id = :recordId LIMIT 1';
            Candidate_Submission__c sub = (Candidate_Submission__c) Database.queryWithBinds(sendSoql, new Map<String, Object>{ 'recordId' => recordId }, AccessLevel.USER_MODE)[0];

            // Only attach files if the new status is "Approved" (Submit to Client) or "Submitted to Account manager" or "Submitted" or "Pending AM Approval"
            List<Id> docIds = new List<Id>();
            Set<Id> attachmentIds = new Set<Id>();
            List<Attachment> emailAtts = new List<Attachment>();

            if (status == 'Approved' || status == 'Submitted to Account manager' || status == 'Submitted' || status == 'Pending AM Approval' || status == 'Resubmitted to Account Manager' || status == STATUS_CLIENT_RECRUITER) {
                List<Map<String, String>> emailAttsInfo = getEmailAttachments(recordId, null, null, null);
                Set<Id> cvIds = new Set<Id>();

                for (Map<String, String> info : emailAttsInfo) {
                    String attId = info.get('id');
                    if (String.isNotBlank(attId)) {
                        if (attId.startsWith('068')) {
                            cvIds.add((Id)attId);
                        } else if (attId.startsWith('00P')) {
                            attachmentIds.add((Id)attId);
                        }
                    }
                }

                if (!cvIds.isEmpty()) {
                    docIds.addAll(cvIds);
                }

                if (!attachmentIds.isEmpty()) {
                    emailAtts = [SELECT Name, Body FROM Attachment WHERE Id IN :attachmentIds WITH USER_MODE];
                }
            }

            String fromAddress = UserInfo.getUserEmail();
            String fromName = UserInfo.getName();
            if (jaField != null && recruiterField != null && sub.get(jaField) != null) {
                String jaRel = jaField.endsWith('__c') ? jaField.replace('__c', '__r') : jaField;
                if (jaRel.endsWith('Id')) jaRel = jaRel.substring(0, jaRel.length() - 2);
                String recRel = recruiterField.endsWith('__c') ? recruiterField.replace('__c', '__r') : recruiterField;
                if (recRel.endsWith('Id')) recRel = recRel.substring(0, recRel.length() - 2);
                
                SObject jaRecord = sub.getSObject(jaRel);
                if (jaRecord != null) {
                    SObject recruiterRecord = jaRecord.getSObject(recRel);
                    if (recruiterRecord != null) {
                        if (String.isNotBlank((String)recruiterRecord.get('Email'))) {
                            fromAddress = (String)recruiterRecord.get('Email');
                        }
                        if (String.isNotBlank((String)recruiterRecord.get('Name'))) {
                            fromName = (String)recruiterRecord.get('Name');
                        }
                    }
                }
            }

            // Only send if there are recipients
            if (String.isNotBlank(toAddress) || String.isNotBlank(ccAddress) || String.isNotBlank(bccAddress)) {
                // 'Pending AM Approval' is only logged; every other status is also sent
                Boolean sendEmail = status != 'Pending AM Approval';

                // Log the email as an activity on the Candidate Submission
                try {
                    if (!Schema.sObjectType.EmailMessage.isCreateable()) {
                        throw new AuraHandledException('You do not have permission to log emails.');
                    }
                    List<EmailMessage> emailsToInsert = new List<EmailMessage>();

                    EmailMessage em = new EmailMessage();
                    em.RelatedToId = recordId;
                    em.Subject = subject;
                    em.HtmlBody = body;
                    em.TextBody = body != null ? body.stripHtmlTags() : '';
                    em.ToAddress = toAddress;
                    em.CcAddress = ccAddress;
                    em.BccAddress = bccAddress;
                    em.FromAddress = fromAddress;
                    em.FromName = fromName;
                    em.Status = '5'; // Draft until RspEmailSendJob has sent it
                    em.MessageDate = Datetime.now();
                    
                    emailsToInsert.add(em);
                    
                    EmailMessage emJa = null;
                    if (jaField != null && sub.get(jaField) != null
                        && canReadJobApplicant((Id) sub.get(jaField))) {
                        emJa = em.clone(false, true, false, false);
                        emJa.RelatedToId = (Id)sub.get(jaField);
                        emailsToInsert.add(emJa);
                    }
                    
                    insert as user emailsToInsert;

                    try {
                        List<String> allEmails = new List<String>();
                        if (String.isNotBlank(fromAddress)) allEmails.add(fromAddress);
                        if (String.isNotBlank(toAddress)) allEmails.addAll(toAddress.split('[,;]'));
                        if (String.isNotBlank(ccAddress)) allEmails.addAll(ccAddress.split('[,;]'));
                        if (String.isNotBlank(bccAddress)) allEmails.addAll(bccAddress.split('[,;]'));
                        
                        Set<String> cleanEmails = new Set<String>();
                        for (String e : allEmails) {
                            if (String.isNotBlank(e)) cleanEmails.add(e.trim());
                        }
                        
                        Map<String, Id> emailToUserId = new Map<String, Id>();
                        for (User u : [SELECT Id, Email FROM User WHERE Email IN :cleanEmails AND IsActive = true WITH USER_MODE]) {
                            emailToUserId.put(u.Email, u.Id);
                        }
                        
                        List<EmailMessageRelation> relations = new List<EmailMessageRelation>();
                        for (EmailMessage insertedEm : emailsToInsert) {
                            if (String.isNotBlank(fromAddress) && emailToUserId.containsKey(fromAddress.trim())) {
                                relations.add(new EmailMessageRelation(
                                    EmailMessageId = insertedEm.Id,
                                    RelationId = emailToUserId.get(fromAddress.trim()),
                                    RelationType = 'FromAddress'
                                ));
                            }
                            if (String.isNotBlank(toAddress)) {
                                for (String e : toAddress.split('[,;]')) {
                                    if (String.isNotBlank(e) && emailToUserId.containsKey(e.trim())) {
                                        relations.add(new EmailMessageRelation(
                                            EmailMessageId = insertedEm.Id,
                                            RelationId = emailToUserId.get(e.trim()),
                                            RelationType = 'ToAddress'
                                        ));
                                    }
                                }
                            }
                            if (String.isNotBlank(ccAddress)) {
                                for (String e : ccAddress.split('[,;]')) {
                                    if (String.isNotBlank(e) && emailToUserId.containsKey(e.trim())) {
                                        relations.add(new EmailMessageRelation(
                                            EmailMessageId = insertedEm.Id,
                                            RelationId = emailToUserId.get(e.trim()),
                                            RelationType = 'CcAddress'
                                        ));
                                    }
                                }
                            }
                        }
                        if (!relations.isEmpty() && Schema.sObjectType.EmailMessageRelation.isCreateable()) {
                            insert as user Security.stripInaccessible(AccessType.CREATABLE, relations).getRecords();
                        }
                    } catch (Exception relEx) {
                        System.debug('Failed to insert EmailMessageRelations: ' + relEx.getMessage());
                    }
                    
                    // Classic attachments that were emailed are logged on the email as Files
                    // (one ContentVersion per attachment), linked below like the other files
                    Set<Id> versionIdsToLink = new Set<Id>(docIds);
                    if (!emailAtts.isEmpty() && Schema.sObjectType.ContentVersion.isCreateable()) {
                        List<ContentVersion> loggedCopies = new List<ContentVersion>();
                        for (Attachment att : emailAtts) {
                            String attName = String.isNotBlank(att.Name) ? att.Name : 'Attachment';
                            loggedCopies.add(new ContentVersion(
                                Title        = attName,
                                PathOnClient = attName,
                                VersionData  = att.Body
                            ));
                        }
                        insert as user loggedCopies;
                        for (ContentVersion copy : loggedCopies) {
                            versionIdsToLink.add(copy.Id);
                        }
                    }

                    List<ContentDocumentLink> cdls = new List<ContentDocumentLink>();
                    if (!versionIdsToLink.isEmpty()) {
                        for (ContentVersion cv : [SELECT ContentDocumentId FROM ContentVersion WHERE Id IN :versionIdsToLink WITH USER_MODE]) {
                            cdls.add(new ContentDocumentLink(
                                LinkedEntityId = em.Id,
                                ContentDocumentId = cv.ContentDocumentId,
                                ShareType = 'V',
                                Visibility = 'AllUsers'
                            ));
                            if (emJa != null) {
                                cdls.add(new ContentDocumentLink(
                                    LinkedEntityId = emJa.Id,
                                    ContentDocumentId = cv.ContentDocumentId,
                                    ShareType = 'V',
                                    Visibility = 'AllUsers'
                                ));
                            }
                        }
                    }
                    if (!cdls.isEmpty() && Schema.sObjectType.ContentDocumentLink.isCreateable()) {
                        insert as user Security.stripInaccessible(AccessType.CREATABLE, cdls).getRecords();
                    }

                    if (sendEmail) {
                        Set<Id> loggedCopyIds = new Set<Id>{ em.Id };
                        if (emJa != null) loggedCopyIds.add(emJa.Id);
                        System.enqueueJob(new RspEmailSendJob(em.Id, loggedCopyIds));
                    }
                } catch (Exception ex) {
                    if (sendEmail) {
                        throw new AuraHandledException('The email could not be sent: ' + ex.getMessage());
                    }
                    System.debug('Failed to log EmailMessage: ' + ex.getMessage());
                }
            }

            sub.Approval_Status__c = status;
            sub.Reviewer_Comments__c = comments;
            update as user sub;

            result.put('success', true);
            result.put('message', status == 'Pending AM Approval'
                ? 'Email saved and status updated successfully.'
                : 'Status updated. The email is being sent and is logged on the submission.');
            return result;
        } catch (Exception e) {
            Database.rollback(sp);
            throw new AuraHandledException('Error sending email: ' + e.getMessage());
        }
    }

    // Object-level read access to a Job Applicant record. The Job Applicant object is configurable, so
    // access is confirmed with a USER_MODE query (enforces the user's object permission and record sharing).
    private static Boolean canReadJobApplicant(Id jobAppId) {
        if (jobAppId == null) return false;
        try {
            String objName = ResumeStudioConfig.getJobApplicantObjectName();
            List<SObject> rows = Database.queryWithBinds(
                'SELECT Id FROM ' + objName + ' WHERE Id = :jobAppId LIMIT 1',
                new Map<String, Object>{ 'jobAppId' => jobAppId }, AccessLevel.USER_MODE);
            return !rows.isEmpty();
        } catch (Exception e) {
            return false;
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Fallback update Submission Status (in case email is skipped)
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static void updateSubmissionStatus(Id recordId, String status, String comments) {
        Candidate_Submission__c sub = new Candidate_Submission__c(Id = recordId, Approval_Status__c = status, Reviewer_Comments__c = comments);
        update as user sub;
    }

    // ─────────────────────────────────────────────────────────────────────────────────
    // Fetch Attachments to Display in Modal
    // ─────────────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getEmailAttachments(Id recordId, Boolean isCombineEnabled, String mergedDocIdStr, List<String> individualDocIdsStr) {
        List<Map<String, String>> result = new List<Map<String, String>>();
        
        Set<Id> individualDocIds = new Set<Id>();
        Boolean hasUiState = false;
        Boolean hasJson = false;

        if (isCombineEnabled != null) {
            hasUiState = true;
            if (individualDocIdsStr != null) {
                for (String idStr : individualDocIdsStr) {
                    if (String.isNotBlank(idStr)) {
                        try { individualDocIds.add((Id)idStr); } catch(Exception e) {}
                    }
                }
            }
        } else {
            Candidate_Submission__c sub = [SELECT Id, Document_Selection_JSON__c FROM Candidate_Submission__c WHERE Id = :recordId WITH USER_MODE LIMIT 1];
            isCombineEnabled = false;
            
            if (String.isNotBlank(sub.Document_Selection_JSON__c)) {
                hasJson = true;
                try {
                    Map<String, Object> jsonMap = (Map<String, Object>) JSON.deserializeUntyped(sub.Document_Selection_JSON__c);
                    if (jsonMap.containsKey('isCombineEnabled') && jsonMap.get('isCombineEnabled') != null) {
                        isCombineEnabled = (Boolean) jsonMap.get('isCombineEnabled');
                    }
                    if (jsonMap.containsKey('finalMergedAttachmentId') && jsonMap.get('finalMergedAttachmentId') != null) {
                        mergedDocIdStr = (String) jsonMap.get('finalMergedAttachmentId');
                    }
                    if (jsonMap.containsKey('finalIndividualDocIds') && jsonMap.get('finalIndividualDocIds') != null) {
                        List<Object> rawIds = (List<Object>) jsonMap.get('finalIndividualDocIds');
                        for (Object o : rawIds) {
                            if (o != null) {
                                try { individualDocIds.add((Id)String.valueOf(o)); } catch(Exception ex) {}
                            }
                        }
                    }
                } catch (Exception e) {}
            }
        }
        
        Set<Id> cdIdsToQuery = new Set<Id>();
        Set<Id> attIdsToQuery = new Set<Id>();
        
        if (hasUiState) {
            // UI state provides EXACTLY what needs to be queried, regardless of whether they are linked to recordId yet
            if (isCombineEnabled) {
                if (String.isNotBlank(mergedDocIdStr)) {
                    if (mergedDocIdStr.startsWith('069')) cdIdsToQuery.add((Id)mergedDocIdStr);
                    else if (mergedDocIdStr.startsWith('00P')) attIdsToQuery.add((Id)mergedDocIdStr);
                }
            } else {
                for (Id docId : individualDocIds) {
                    String docIdStr = String.valueOf(docId);
                    if (docIdStr.startsWith('069')) cdIdsToQuery.add(docId);
                    else if (docIdStr.startsWith('00P')) attIdsToQuery.add(docId);
                }
            }
        } else {
            // Fallback: Check what's actually linked to the Candidate_Submission__c record right now
            List<ContentDocumentLink> links = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :recordId WITH USER_MODE];
            for (ContentDocumentLink link : links) {
                cdIdsToQuery.add(link.ContentDocumentId);
            }
            for (Attachment att : [SELECT Id FROM Attachment WHERE ParentId = :recordId WITH USER_MODE]) {
                attIdsToQuery.add(att.Id);
            }
        }
        
        if (!cdIdsToQuery.isEmpty()) {
            for (ContentVersion cv : [SELECT Id, ContentDocumentId, ContentDocument.Title, ContentDocument.FileExtension FROM ContentVersion WHERE ContentDocumentId IN :cdIdsToQuery AND IsLatest = true WITH USER_MODE]) {
                Boolean shouldInclude = false;
                if (hasUiState) {
                    shouldInclude = true; // We specifically asked for these IDs
                } else {
                    // Fallback filtering logic
                    if (!hasJson) {
                        shouldInclude = true;
                    } else if (isCombineEnabled) {
                        if (String.isNotBlank(mergedDocIdStr) && String.valueOf(cv.ContentDocumentId) == mergedDocIdStr) {
                            shouldInclude = true;
                        }
                    } else {
                        if (individualDocIds.contains(cv.ContentDocumentId)) {
                            shouldInclude = true;
                        }
                    }
                }
                
                if (shouldInclude) {
                    Map<String, String> attMap = new Map<String, String>();
                    attMap.put('id', cv.Id);
                    String ext = String.isNotBlank(cv.ContentDocument.FileExtension) ? '.' + cv.ContentDocument.FileExtension : '';
                    String title = cv.ContentDocument.Title;
                    if (String.isNotBlank(ext) && !title.toLowerCase().endsWith(ext.toLowerCase())) {
                        title += ext;
                    }
                    attMap.put('name', title);
                    result.add(attMap);
                }
            }
        }
        
        if (!attIdsToQuery.isEmpty()) {
            for (Attachment att : [SELECT Id, Name FROM Attachment WHERE Id IN :attIdsToQuery WITH USER_MODE]) {
                Boolean shouldInclude = false;
                if (hasUiState) {
                    shouldInclude = true;
                } else {
                    if (!hasJson) {
                        shouldInclude = true;
                    } else if (isCombineEnabled) {
                        if (String.isNotBlank(mergedDocIdStr) && String.valueOf(att.Id) == mergedDocIdStr) {
                            shouldInclude = true;
                        }
                    } else {
                        if (individualDocIds.contains(att.Id)) {
                            shouldInclude = true;
                        }
                    }
                }
                
                if (shouldInclude) {
                    Map<String, String> attMap = new Map<String, String>();
                    attMap.put('id', att.Id);
                    attMap.put('name', att.Name);
                    result.add(attMap);
                }
            }
        }
        
        return result;
    }
}