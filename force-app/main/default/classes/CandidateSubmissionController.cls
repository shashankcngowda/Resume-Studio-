/**
 * Security model: all SOQL runs WITH USER_MODE / AccessLevel.USER_MODE and all DML runs "as user",
 * so object, field and sharing access of the running user are enforced. In dynamic SOQL, record
 * values are always bind variables; object/field names come from Schema describe
 * (ResumeStudioConfig.getSafeField / resolveObjectName) or admin metadata, never from request input,
 * and are additionally passed through String.escapeSingleQuotes (a no-op for valid API names).
 */
public with sharing class CandidateSubmissionController {

    // ─────────────────────────────────────────────────────────────────────────
    // 1. Get initial context data AND submission template stages
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static InitData getInitialData(Id recordId, String objectName) {
return getInitialDataWithJobApplicant(recordId, objectName, null);
    }

    @AuraEnabled
    public static InitData getInitialDataWithJobApplicant(Id recordId, String objectName, Id specificJobAppId) {
InitData data = new InitData();

        if (recordId != null && String.isBlank(objectName)) {
            objectName = recordId.getSObjectType().getDescribe().getName();
        }

        Id jobId = null;

        String jobApplicantObjName = ResumeStudioConfig.getJobApplicantObjectName();
        String jobApplicantLookupName = ResumeStudioConfig.getJobApplicantLookupName();

        if (objectName == 'Contact') {
            data.candidateId = recordId;
            data.jobApplicantId = specificJobAppId;
            
            // Check if there is a Job Applicant lookup on Contact
            String contactJobAppLookup = ResumeStudioConfig.getSafeField('Contact', jobApplicantLookupName);
            
            String queryStr = 'SELECT AccountId';
            if (contactJobAppLookup != null) {
                queryStr += ', ' + String.escapeSingleQuotes(contactJobAppLookup);
            }
            queryStr += ' FROM Contact WHERE Id = :recordId LIMIT 1';
            
            List<Contact> contacts = Database.query(queryStr, AccessLevel.USER_MODE);
            if (contacts.isEmpty()) {
                throw new AuraHandledException('Invalid Contact ID or Contact does not exist.');
            }
            Contact c = contacts[0];
            data.accountId = c.AccountId;
            
            if (contactJobAppLookup != null && c.get(contactJobAppLookup) != null && data.jobApplicantId == null) {
                data.jobApplicantId = (Id) c.get(contactJobAppLookup);
            }

        } else if (objectName == jobApplicantObjName || objectName == jobApplicantLookupName) {
            if (!ResumeStudioConfig.isObjectAvailable(jobApplicantObjName)) {
                throw new AuraHandledException(jobApplicantObjName + ' is not available in this org.');
            }
            data.jobApplicantId = recordId;
        } else {
            throw new AuraHandledException(
                'Unsupported object type: ' + objectName + '. Must be Contact or ' + jobApplicantObjName + '.'
            );
        }

        // If we have a jobApplicantId (either from being on the record, or from a Contact lookup), fetch its details
        if (data.jobApplicantId != null && ResumeStudioConfig.isObjectAvailable(jobApplicantObjName)) {
            String jaAccField = ResumeStudioConfig.getJobApplicantAccountLookup();
            String jaJobField = ResumeStudioConfig.getSafeField(jobApplicantObjName, 'Job__c');
            RSP_Field_Mapping__mdt m = RspLayoutController.getMapping();
            String configuredCandField = (m != null && String.isNotBlank(m.Job_Applicant_Candidate_Field__c)) ? m.Job_Applicant_Candidate_Field__c : 'Candidate__c';
            String jaCandField = ResumeStudioConfig.getSafeField(jobApplicantObjName, configuredCandField);
            if (jaCandField == null) jaCandField = configuredCandField;
            
            String jaAmField = ResumeStudioConfig.getSafeField(jobApplicantObjName, ResumeStudioConfig.getJobApplicantAccountManagerField());
            String jaHmField = ResumeStudioConfig.getSafeField(jobApplicantObjName, ResumeStudioConfig.getJobApplicantHiringManagerField());
            String jaCrField = ResumeStudioConfig.getSafeField(jobApplicantObjName, ResumeStudioConfig.getJobApplicantClientRecruiterField());
            String crRel = null;
            if (jaCrField != null) {
                crRel = jaCrField.endsWith('__c') ? jaCrField.replace('__c', '__r') : jaCrField;
                if (crRel.endsWith('Id')) crRel = crRel.substring(0, crRel.length() - 2);
            }

            String jaSelect = 'SELECT Id';
            if (jaCandField != null) jaSelect += ', ' + String.escapeSingleQuotes(jaCandField);
            if (jaAccField != null) jaSelect += ', ' + String.escapeSingleQuotes(jaAccField);
            if (jaJobField != null) jaSelect += ', ' + String.escapeSingleQuotes(jaJobField);
            if (jaAmField != null) {
                String amRel = jaAmField.endsWith('__c') ? jaAmField.replace('__c', '__r') : jaAmField;
                if (amRel.endsWith('Id')) amRel = amRel.substring(0, amRel.length() - 2);
                jaSelect += ', ' + String.escapeSingleQuotes(jaAmField) + ', ' + String.escapeSingleQuotes(amRel) + '.Name, '
                    + String.escapeSingleQuotes(amRel) + '.Email';
            }
            if (jaHmField != null) {
                String hmRel = jaHmField.endsWith('__c') ? jaHmField.replace('__c', '__r') : jaHmField;
                if (hmRel.endsWith('Id')) hmRel = hmRel.substring(0, hmRel.length() - 2);
                jaSelect += ', ' + String.escapeSingleQuotes(jaHmField) + ', ' + String.escapeSingleQuotes(hmRel) + '.Name, '
                    + String.escapeSingleQuotes(hmRel) + '.Email';
            }
            // Skip if the Client Recruiter is configured to the same field as Account/Hiring Manager (already selected)
            if (jaCrField != null && !jaCrField.equalsIgnoreCase(jaAmField) && !jaCrField.equalsIgnoreCase(jaHmField)) {
                jaSelect += ', ' + String.escapeSingleQuotes(jaCrField) + ', ' + String.escapeSingleQuotes(crRel) + '.Name, '
                    + String.escapeSingleQuotes(crRel) + '.Email';
            }

            Id jId = data.jobApplicantId;
            List<SObject> applicants = Database.query(
                jaSelect + ' FROM ' + String.escapeSingleQuotes(jobApplicantObjName) + ' WHERE Id = :jId LIMIT 1',
                AccessLevel.USER_MODE
            );
            if (!applicants.isEmpty()) {
                SObject ja = applicants[0];
                if (data.candidateId == null) {
                    if (ja.get(jaCandField) == null) {
                        throw new AuraHandledException('Job Applicant is missing required Candidate (Contact) lookup.');
                    }
                    data.candidateId = (Id) ja.get(jaCandField);
                }
                
                // Only override account if it was null (e.g. if we started from Job Applicant directly)
                if (data.accountId == null && jaAccField != null) {
                    data.accountId = (Id) ja.get(jaAccField);
                }
                if (jaJobField != null) jobId = (Id) ja.get(jaJobField);
                
                if (jaAmField != null && ja.get(jaAmField) != null) {
                    data.jobApplicantAccountManagerId = (Id) ja.get(jaAmField);
                    String amRel = jaAmField.endsWith('__c') ? jaAmField.replace('__c', '__r') : jaAmField;
                    if (amRel.endsWith('Id')) amRel = amRel.substring(0, amRel.length() - 2);
                    SObject relObj = ja.getSObject(amRel);
                    if (relObj != null) {
                        data.jobApplicantAccountManagerName = (String) relObj.get('Name');
                        data.jobApplicantAccountManagerEmail = (String) relObj.get('Email');
                    }
                }
                
                if (jaHmField != null && ja.get(jaHmField) != null) {
                    data.jobApplicantHiringManagerId = (Id) ja.get(jaHmField);
                    String hmRel = jaHmField.endsWith('__c') ? jaHmField.replace('__c', '__r') : jaHmField;
                    if (hmRel.endsWith('Id')) hmRel = hmRel.substring(0, hmRel.length() - 2);
                    SObject relObj = ja.getSObject(hmRel);
                    if (relObj != null) {
                        data.jobApplicantHiringManagerName = (String) relObj.get('Name');
                        data.jobApplicantHiringManagerEmail = (String) relObj.get('Email');
                    }
                }

                if (jaCrField != null && ja.get(jaCrField) != null) {
                    data.jobApplicantClientRecruiterId = (Id) ja.get(jaCrField);
                    SObject relObj = ja.getSObject(crRel);
                    if (relObj != null) {
                        data.jobApplicantClientRecruiterName = (String) relObj.get('Name');
                        data.jobApplicantClientRecruiterEmail = (String) relObj.get('Email');
                    }
                }
            }
        }

        // Fetch account from Job if still null
        if (data.accountId == null && jobId != null) {
            String jobObjName = ResumeStudioConfig.getJobObjectName();
            String jobAccField = ResumeStudioConfig.getJobAccountLookup();
            if (jobAccField != null && ResumeStudioConfig.isObjectAvailable(jobObjName)) {
                String jobQ = 'SELECT ' + String.escapeSingleQuotes(jobAccField) + ' FROM ' + String.escapeSingleQuotes(jobObjName) + ' WHERE Id = :jobId LIMIT 1';
                List<SObject> jList = Database.query(jobQ, AccessLevel.USER_MODE);
                if (!jList.isEmpty() && jList[0].get(jobAccField) != null) {
                    data.accountId = (Id) jList[0].get(jobAccField);
                }
            }
        }

        // If Account Manager is still missing (e.g. not populated on Job Applicant), try falling back to Contact
        if (data.jobApplicantAccountManagerId == null && data.candidateId != null) {
            String contactAmField = ResumeStudioConfig.getSafeField('Contact', ResumeStudioConfig.getJobApplicantAccountManagerField());
            if (contactAmField != null) {
                String cSelect = 'SELECT Id, ' + String.escapeSingleQuotes(contactAmField);
                String cRel = contactAmField.endsWith('__c') ? contactAmField.replace('__c', '__r') : contactAmField;
                if (cRel.endsWith('Id')) cRel = cRel.substring(0, cRel.length() - 2);
                cSelect += ', ' + String.escapeSingleQuotes(cRel) + '.Name, ' + String.escapeSingleQuotes(cRel) + '.Email FROM Contact WHERE Id = :fallbackCandidateId LIMIT 1';
                Id fallbackCandidateId = data.candidateId;
                try {
                    List<SObject> clist = Database.query(cSelect, AccessLevel.USER_MODE);
                    if (!clist.isEmpty() && clist[0].get(contactAmField) != null) {
                        data.jobApplicantAccountManagerId = (Id) clist[0].get(contactAmField);
                        SObject relObj = clist[0].getSObject(cRel);
                        if (relObj != null) {
                            try { data.jobApplicantAccountManagerName = (String) relObj.get('Name'); } catch(Exception ex) {}
                            try { data.jobApplicantAccountManagerEmail = (String) relObj.get('Email'); } catch(Exception ex) {}
                        }
                    }
                } catch (Exception e) {
                    System.debug('Failed to fetch fallback Account Manager from Contact: ' + e.getMessage());
                }
            }
        }

        if (jobId != null || data.accountId != null) {
            TemplateContext tmplCtx = getSubmissionTemplateContext(jobId, data.accountId);
            data.submissionStages = tmplCtx.stages;
            data.defaultAttachmentMode = tmplCtx.defaultAttachmentMode;
        } else {
            data.submissionStages = getDefaultStages();
        }

        // Fetch Last_Resume_Template__c from Contact
        if (data.candidateId != null) {
            try {
                String safeTemplateField = ResumeStudioConfig.getSafeField('Contact', 'Last_Resume_Template__c');
                if (String.isNotBlank(safeTemplateField)) {
                    Id candidateId = data.candidateId;
                    String templateQuery = 'SELECT ' + String.escapeSingleQuotes(safeTemplateField) + ' FROM Contact WHERE Id = :candidateId LIMIT 1';
                    List<Contact> candList = Database.query(templateQuery, AccessLevel.USER_MODE);
                    if (!candList.isEmpty() && candList[0].get(safeTemplateField) != null) {
                        data.lastResumeTemplateId = (String) candList[0].get(safeTemplateField);
                    }
                }
            } catch (Exception e) {
                System.debug('Failed to fetch Last_Resume_Template__c: ' + e.getMessage());
            }
        }

        if (data.jobApplicantId != null) {
            try {
                String subObjName = String.valueOf(Candidate_Submission__c.SObjectType);
                String rawJaLookupName = ResumeStudioConfig.getJobApplicantLookupName();
                String jaLookupName = ResumeStudioConfig.getSafeField(subObjName, rawJaLookupName);
                if (jaLookupName == null) jaLookupName = rawJaLookupName;

                Id countJobApplicantId = data.jobApplicantId;
                String jaCountQuery = 'SELECT Count() FROM Candidate_Submission__c WHERE ' + String.escapeSingleQuotes(jaLookupName) + ' = :countJobApplicantId AND Approval_Status__c != null AND Approval_Status__c != \'Draft\' LIMIT 1';
                Integer existingCount = Database.countQuery(jaCountQuery, AccessLevel.USER_MODE);
                data.hasExistingSubmission = (existingCount > 0);
            } catch (Exception e) {
                System.debug('Failed to check existing submissions: ' + e.getMessage());
            }
        }

        // =====================================================================
        // Protocol Text Logic
        // =====================================================================
        Resume_Studio_Object_Config__mdt settings = ResumeStudioConfig.getSettings();
        if (settings != null && settings.Enable_Protocol_Display__c == true && data.accountId != null) {
            String jobType = '';
            String jobObjNameForType = ResumeStudioConfig.getJobObjectName();
            if (jobId != null && ResumeStudioConfig.isObjectAvailable(jobObjNameForType)) {
                String jobTypeFld = ResumeStudioConfig.getJobTypeField();
                if (jobTypeFld != null) {
                    String jobQuery = 'SELECT ' + String.escapeSingleQuotes(jobTypeFld) + ' FROM ' + String.escapeSingleQuotes(jobObjNameForType) + ' WHERE Id = :jobId LIMIT 1';
                    List<SObject> jobRecs = Database.query(jobQuery, AccessLevel.USER_MODE);
                    if (!jobRecs.isEmpty()) {
                        Object jtVal = jobRecs[0].get(jobTypeFld);
                        if (jtVal != null) jobType = String.valueOf(jtVal);
                    }
                }
            }

            Boolean isTemp = false;
            if (String.isNotBlank(jobType)) {
                List<String> tempTypes = ResumeStudioConfig.getTemporaryJobTypes();
                if (tempTypes.contains(jobType.toLowerCase())) {
                    isTemp = true;
                }
            }

            String tempField = String.isNotBlank(settings.Account_Temp_Protocol_Field__c) ? settings.Account_Temp_Protocol_Field__c : 'Submission_Protocol_Temp__c';
            String permField = String.isNotBlank(settings.Account_Perm_Protocol_Field__c) ? settings.Account_Perm_Protocol_Field__c : 'Submission_Protocol_Perm__c';
            
            // Namespace resolving
            tempField = ResumeStudioConfig.getSafeField('Account', tempField);
            permField = ResumeStudioConfig.getSafeField('Account', permField);
            
            String accQuery = 'SELECT Id';
            if (tempField != null) accQuery += ', ' + String.escapeSingleQuotes(tempField);
            if (permField != null) accQuery += ', ' + String.escapeSingleQuotes(permField);
            Id protocolAccountId = data.accountId;
            accQuery += ' FROM Account WHERE Id = :protocolAccountId LIMIT 1';

            try {
                List<Account> accounts = Database.query(accQuery, AccessLevel.USER_MODE);
                if (!accounts.isEmpty()) {
                    if (isTemp && tempField != null) {
                        data.protocolText = (String) accounts[0].get(tempField);
                    } else if (!isTemp && permField != null) {
                        data.protocolText = (String) accounts[0].get(permField);
                    }
                }
            } catch(Exception e) {
                System.debug('Error querying protocol fields: ' + e.getMessage());
            }
        }

        return data;
    }

    @AuraEnabled(cacheable=true)
    public static List<Map<String, Object>> getReviewButtons() {
List<Map<String, Object>> result = new List<Map<String, Object>>();
        try {
            for (Resume_Studio_Button_Config__mdt btn : [
                SELECT Label__c, Event_Name__c, CSS_Class__c, Icon_Name__c, Button_API_Name__c
                FROM Resume_Studio_Button_Config__mdt 
                WHERE Is_Active__c = true 
                AND Button_API_Name__c IN ('Submit_to_AM', 'Submit_to_Client', 'Submit', 'Submit_to_AM_Approval', 'Submit_to_Client_Recruiter')
                WITH USER_MODE ORDER BY Display_Order__c ASC
            ]) {
                Map<String, Object> b = new Map<String, Object>();
                b.put('apiName',   btn.Button_API_Name__c);
                b.put('label',     btn.Label__c);
                b.put('cssClass',  btn.CSS_Class__c);
                b.put('icon',      btn.Icon_Name__c);
                b.put('event',     btn.Event_Name__c);
                result.add(b);
            }
        } catch (Exception e) {
            System.debug('[CandidateSubmissionController] getReviewButtons error: ' + e.getMessage());
        }
        return result;
    }

    // 1a. Get submission template stages from Job/Account Template JSON
    // ─────────────────────────────────────────────────────────────────────────
    public static TemplateContext getSubmissionTemplateContext(Id jobId, Id accountId) {
        TemplateContext ctx = new TemplateContext();
        ctx.stages = new List<SubmissionStageWrapper>();
        
        // Load MDT once for label/icon lookup
        List<Candidate_Stage_Config__mdt> mdtList = loadMdtStageList();
        Map<String, Candidate_Stage_Config__mdt> mdtMap = new Map<String, Candidate_Stage_Config__mdt>();
        for (Candidate_Stage_Config__mdt m : mdtList) {
            mdtMap.put(m.Stage_Key__c, m);
        }

        String rawJson = '';
        String defaultAttachmentMode = null;
        Boolean hasJobFld = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('job__c');
        Boolean hasTempFld = ResumeStudioConfig.getSafeField('Account', 'Temporary_Submission_Template__c') != null;

        // 1. Unified Template Resolution (Job -> Custom Object -> Account)
        if (jobId != null) {
            try {
                SubmissionTemplateController.JobTemplateResult res = SubmissionTemplateController.getSubmissionTemplate(jobId);
                if (res != null && res.stages != null && !res.stages.isEmpty()) {
                    List<SubmissionStageWrapper> unifiedStages = new List<SubmissionStageWrapper>();
                    for (SubmissionTemplateController.StageWrapper sw : res.stages) {
                        Candidate_Stage_Config__mdt mdt = mdtMap.get(sw.stageKey);
                        if (mdt == null) continue;
                        SubmissionStageWrapper stage = new SubmissionStageWrapper();
                        stage.stageKey               = sw.stageKey;
                        stage.stageIndex             = sw.stageIndex;
                        stage.isRequired             = sw.isRequired;
                        stage.isActive               = sw.isActive;
                        stage.documentCount          = sw.documentCount;
                        stage.label                  = String.isNotBlank(mdt.Stage_Label__c) ? mdt.Stage_Label__c : sw.stageKey;
                        stage.iconName               = String.isNotBlank(mdt.Icon_Name__c) ? mdt.Icon_Name__c : 'utility:settings';
                        stage.lwcComponentName       = mdt.LWC_Component_Name__c;
                        stage.submissionFieldApiName = mdt.Submission_Field_API_Name__c;
                        stage.saveButtonLabel        = mdt.Save_Button_Label__c;
                        stage.flowApiName            = mdt.Flow_API_Name__c;
                        stage.mergeReferences        = mdt.Merge_References__c;
                        unifiedStages.add(stage);
                    }
                    ctx.stages = unifiedStages;
                    ctx.defaultAttachmentMode = res.defaultAttachmentMode;
                    return ctx;
                }
            } catch (Exception e) {
                System.debug('Error getting unified submission template: ' + e.getMessage());
            }
        }

        // 1B. Try Job-level template fallback (if unified fails or we only have accountId)
        if (jobId != null && hasJobFld) {
            List<Candidate_Submission__c> templates = (List<Candidate_Submission__c>) Database.query(
                'SELECT Stage_Config_JSON__c, Default_Attachment_Mode__c FROM Candidate_Submission__c'
                + ' WHERE RecordType.DeveloperName = \'Submission_Template\' AND Job__c = :jobId LIMIT 1',
                AccessLevel.USER_MODE
            );
            if (!templates.isEmpty() && String.isNotBlank(templates[0].Stage_Config_JSON__c)) {
                rawJson = templates[0].Stage_Config_JSON__c;
                defaultAttachmentMode = templates[0].Default_Attachment_Mode__c;
            }
        }

        // 2. Account template — pick Permanent or Temporary based on Job_Type__c
        if (String.isBlank(rawJson) && accountId != null) {
            // Determine which template type is needed from the Job record
            String jobType = '';
            String jobObjNameForType = ResumeStudioConfig.getJobObjectName();
            if (jobId != null && ResumeStudioConfig.isObjectAvailable(jobObjNameForType)) {
                String jobAccFld = ResumeStudioConfig.getJobAccountLookup();
                String jobTypeFld = ResumeStudioConfig.getJobTypeField();
                if (jobTypeFld != null) {
                    List<SObject> jobRecs = Database.query(
                        'SELECT ' + String.escapeSingleQuotes(jobTypeFld)
                        + (String.isNotBlank(jobAccFld) ? ', ' + String.escapeSingleQuotes(jobAccFld) : '')
                        + ' FROM ' + String.escapeSingleQuotes(jobObjNameForType) + ' WHERE Id = :jobId LIMIT 1',
                        AccessLevel.USER_MODE
                    );
                    if (!jobRecs.isEmpty()) {
                        Object jtVal = jobRecs[0].get(jobTypeFld);
                        if (jtVal != null) jobType = String.valueOf(jtVal);
                    }
                }
            }

            Boolean isPermanent = isPermanentJobType(jobType);

            // Query Account with both lookup fields (+ parent chain)
            List<Account> accs;
            if (hasTempFld) {
                accs = (List<Account>) Database.query(
                    'SELECT Submission_Template__c, Temporary_Submission_Template__c,'
                    + ' ParentId, Parent.Submission_Template__c, Parent.Temporary_Submission_Template__c,'
                    + ' Parent.ParentId, Parent.Parent.Submission_Template__c, Parent.Parent.Temporary_Submission_Template__c'
                    + ' FROM Account WHERE Id = :accountId LIMIT 1',
                    AccessLevel.USER_MODE
                );
            } else {
                accs = (List<Account>) Database.query(
                    'SELECT Submission_Template__c,'
                    + ' ParentId, Parent.Submission_Template__c,'
                    + ' Parent.ParentId, Parent.Parent.Submission_Template__c'
                    + ' FROM Account WHERE Id = :accountId LIMIT 1',
                    AccessLevel.USER_MODE
                );
            }
            if (!accs.isEmpty()) {
                Account acc = accs[0];

                // Resolve primary and fallback template IDs per type + parent chain
                Id templateId = resolveAccountTemplateId(acc, isPermanent, hasTempFld);

                if (templateId != null) {
                    List<Candidate_Submission__c> lookupTemplates = [
                        SELECT Stage_Config_JSON__c, Default_Attachment_Mode__c FROM Candidate_Submission__c
                        WHERE Id = :templateId WITH USER_MODE LIMIT 1
                    ];
                    if (!lookupTemplates.isEmpty() && String.isNotBlank(lookupTemplates[0].Stage_Config_JSON__c)) {
                        rawJson = lookupTemplates[0].Stage_Config_JSON__c;
                        defaultAttachmentMode = lookupTemplates[0].Default_Attachment_Mode__c;
                    }
                }
            }
        }

        // 3. Legacy fallback: old Account__c field for accounts not yet migrated
        if (String.isBlank(rawJson) && accountId != null) {
            List<Candidate_Submission__c> accTemplates = (List<Candidate_Submission__c>) Database.query(
                'SELECT Stage_Config_JSON__c, Default_Attachment_Mode__c FROM Candidate_Submission__c'
                + ' WHERE RecordType.DeveloperName = \'Submission_Template\''
                + ' AND Account__c = :accountId'
                + (hasJobFld ? ' AND Job__c = null' : '')
                + ' LIMIT 1',
                AccessLevel.USER_MODE
            );
            if (!accTemplates.isEmpty() && String.isNotBlank(accTemplates[0].Stage_Config_JSON__c)) {
                rawJson = accTemplates[0].Stage_Config_JSON__c;
                defaultAttachmentMode = accTemplates[0].Default_Attachment_Mode__c;
            }
        }

        // 4. If still no template, try the Job's own Account (secondary fallback)
        String jobObjName = ResumeStudioConfig.getJobObjectName();
        if (String.isBlank(rawJson) && jobId != null && ResumeStudioConfig.isObjectAvailable(jobObjName)) {
            String accField = ResumeStudioConfig.getJobAccountLookup();
            String jtFld    = ResumeStudioConfig.getJobTypeField();
            List<SObject> jobs = Database.query(
                'SELECT ' + String.escapeSingleQuotes(accField)
                + (jtFld != null ? ', ' + String.escapeSingleQuotes(jtFld) : '')
                + ' FROM ' + String.escapeSingleQuotes(jobObjName) + ' WHERE Id = :jobId LIMIT 1',
                AccessLevel.USER_MODE
            );
            if (!jobs.isEmpty() && jobs[0].get(accField) != null && (Id) jobs[0].get(accField) != accountId) {
                Id jobAccountId = (Id) jobs[0].get(accField);
                String jobType2 = '';
                if (jtFld != null && jobs[0].get(jtFld) != null) jobType2 = String.valueOf(jobs[0].get(jtFld));
                Boolean isPermanent2 = isPermanentJobType(jobType2);

                List<Account> jobAccs;
                if (hasTempFld) {
                    jobAccs = (List<Account>) Database.query(
                        'SELECT Submission_Template__c, Temporary_Submission_Template__c,'
                        + ' ParentId, Parent.Submission_Template__c, Parent.Temporary_Submission_Template__c'
                        + ' FROM Account WHERE Id = :jobAccountId LIMIT 1',
                        AccessLevel.USER_MODE
                    );
                } else {
                    jobAccs = (List<Account>) Database.query(
                        'SELECT Submission_Template__c, ParentId, Parent.Submission_Template__c'
                        + ' FROM Account WHERE Id = :jobAccountId LIMIT 1',
                        AccessLevel.USER_MODE
                    );
                }
                if (!jobAccs.isEmpty()) {
                    Id jobTemplateId = resolveAccountTemplateId(jobAccs[0], isPermanent2, hasTempFld);
                    if (jobTemplateId != null) {
                        List<Candidate_Submission__c> jobLookupTemplates = [
                            SELECT Stage_Config_JSON__c, Default_Attachment_Mode__c FROM Candidate_Submission__c
                            WHERE Id = :jobTemplateId WITH USER_MODE LIMIT 1
                        ];
                        if (!jobLookupTemplates.isEmpty() && String.isNotBlank(jobLookupTemplates[0].Stage_Config_JSON__c)) {
                            rawJson = jobLookupTemplates[0].Stage_Config_JSON__c;
                            defaultAttachmentMode = jobLookupTemplates[0].Default_Attachment_Mode__c;
                        }
                    }
                }
                if (String.isBlank(rawJson)) {
                    List<Candidate_Submission__c> jobAccTemplates = (List<Candidate_Submission__c>) Database.query(
                        'SELECT Stage_Config_JSON__c, Default_Attachment_Mode__c FROM Candidate_Submission__c'
                        + ' WHERE RecordType.DeveloperName = \'Submission_Template\''
                        + ' AND Account__c = :jobAccountId'
                        + (hasJobFld ? ' AND Job__c = null' : '')
                        + ' LIMIT 1',
                        AccessLevel.USER_MODE
                    );
                    if (!jobAccTemplates.isEmpty() && String.isNotBlank(jobAccTemplates[0].Stage_Config_JSON__c)) {
                        rawJson = jobAccTemplates[0].Stage_Config_JSON__c;
                        defaultAttachmentMode = jobAccTemplates[0].Default_Attachment_Mode__c;
                    }
                }
            }
        }

        List<SubmissionStageWrapper> stages = new List<SubmissionStageWrapper>();

        if (String.isNotBlank(rawJson)) {
            try {
                rawJson = rawJson.replace('&quot;', '"').replace('&#39;', '\'').replace('&amp;', '&').replace('&lt;', '<').replace('&gt;', '>');
                List<Object> parsed = (List<Object>) JSON.deserializeUntyped(rawJson);
                for (Object obj : parsed) {
                    Map<String, Object> stageMap = (Map<String, Object>) obj;
                    String key = (String) stageMap.get('stageKey');
                    
                    Object isActiveObj = stageMap.get('isActive');
                    Boolean isActive = isActiveObj instanceof Boolean ? (Boolean) isActiveObj : true;
                    
                    if (isActive && String.isNotBlank(key) && key != 'Review') {
                        Candidate_Stage_Config__mdt mdt = mdtMap.get(key);
                        if (mdt == null) continue;

                        Object isRequiredObj = stageMap.get('isRequired');
                        Boolean isRequired = isRequiredObj instanceof Boolean ? (Boolean) isRequiredObj : false;
                        
                        Object stageIndexObj = stageMap.get('stageIndex');
                        Integer stageIndex = stageIndexObj != null ? Integer.valueOf(stageIndexObj) : stages.size() + 1;

                        Object documentCountObj = stageMap.get('documentCount');
                        Integer documentCount = documentCountObj != null ? Integer.valueOf(documentCountObj) : 0;

                        SubmissionStageWrapper stage = new SubmissionStageWrapper();
                        stage.stageKey               = key;
                        stage.stageIndex             = stageIndex;
                        stage.isRequired             = isRequired;
                        stage.isActive               = isActive;
                        stage.documentCount          = documentCount;
                        stage.label                  = String.isNotBlank(mdt.Stage_Label__c) ? mdt.Stage_Label__c : key;
                        stage.iconName               = String.isNotBlank(mdt.Icon_Name__c) ? mdt.Icon_Name__c : 'utility:settings';
                        stage.lwcComponentName       = mdt.LWC_Component_Name__c;
                        stage.submissionFieldApiName = mdt.Submission_Field_API_Name__c;
                        stage.saveButtonLabel        = mdt.Save_Button_Label__c;
                        stage.flowApiName            = mdt.Flow_API_Name__c;
                        stage.mergeReferences        = mdt.Merge_References__c;
                        stages.add(stage);
                    }
                }
            } catch (Exception e) {
                System.debug('[Wizard] Error parsing Stage_Config_JSON__c: ' + e.getMessage());
            }
        }

        if (stages.isEmpty()) {
            // Fallback if no template json or parsing failed
            ctx.stages = buildStagesFromMdtList(mdtList);
        } else {
            ctx.stages = stages;
        }
        ctx.defaultAttachmentMode = defaultAttachmentMode;
        return ctx;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 1b. Default stages — fully driven by Candidate_Stage_Config__mdt
    //     (Filters out 'Skills Checklist' when opening from Contact without Job)
    // ─────────────────────────────────────────────────────────────────────────
    private static List<SubmissionStageWrapper> getDefaultStages() {
        List<Candidate_Stage_Config__mdt> mdtList = loadMdtStageList();
        
        List<Candidate_Stage_Config__mdt> filteredMdtList = new List<Candidate_Stage_Config__mdt>();
        for (Candidate_Stage_Config__mdt mdt : mdtList) {
            if (mdt.Stage_Key__c != null && mdt.Stage_Key__c.containsIgnoreCase('Skill')) {
                continue;
            }
            filteredMdtList.add(mdt);
        }

        List<SubmissionStageWrapper> stages = buildStagesFromMdtList(filteredMdtList);
        if (stages.isEmpty()) {
            stages = getHardcodedFallbackStages(); // only if MDT has zero records
        }
        return stages;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Helper: resolve the correct Account template ID based on Permanent/Temporary
    // Tries primary type first, falls back to the other type, then parent chain
    // ─────────────────────────────────────────────────────────────────────────
    private static Id resolveAccountTemplateId(Account acc, Boolean isPermanent, Boolean hasTempFld) {
        // Primary lookup fields
        Id primaryId  = isPermanent ? acc.Submission_Template__c
                                    : (hasTempFld ? acc.Temporary_Submission_Template__c : null);
        // Fallback lookup fields (other type)
        Id fallbackId = isPermanent ? (hasTempFld ? acc.Temporary_Submission_Template__c : null)
                                    : acc.Submission_Template__c;

        // Try own account primary type
        if (primaryId != null)  return primaryId;
        // Try own account fallback type
        if (fallbackId != null) return fallbackId;

        // Try parent primary type
        if (acc.Parent != null) {
            Id parentPrimaryId  = isPermanent ? acc.Parent.Submission_Template__c
                                              : (hasTempFld ? acc.Parent.Temporary_Submission_Template__c : null);
            Id parentFallbackId = isPermanent ? (hasTempFld ? acc.Parent.Temporary_Submission_Template__c : null)
                                              : acc.Parent.Submission_Template__c;
            if (parentPrimaryId  != null) return parentPrimaryId;
            if (parentFallbackId != null) return parentFallbackId;

            // Try grandparent
            if (acc.Parent.Parent != null) {
                Id gpPrimaryId  = isPermanent ? acc.Parent.Parent.Submission_Template__c
                                              : (hasTempFld ? acc.Parent.Parent.Temporary_Submission_Template__c : null);
                Id gpFallbackId = isPermanent ? (hasTempFld ? acc.Parent.Parent.Temporary_Submission_Template__c : null)
                                              : acc.Parent.Parent.Submission_Template__c;
                if (gpPrimaryId  != null) return gpPrimaryId;
                if (gpFallbackId != null) return gpFallbackId;
            }
        }
        return null;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Helper: classify Job_Type__c as Permanent or Temporary
    // Permanent: "Permanent Full Time", "Permanent Part Time"
    // Temporary: everything else (Contract, Per Diem, Temp To Perm, Part Time)
    // Blank/null → default to Permanent (backward compatible)
    // ─────────────────────────────────────────────────────────────────────────
    private static Boolean isPermanentJobType(String jobType) {
        if (String.isBlank(jobType)) return true;
        String jt = jobType.trim().toLowerCase();
        return ResumeStudioConfig.getPermanentJobTypes().contains(jt);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Helpers: MDT loading
    // ─────────────────────────────────────────────────────────────────────────
    private static List<Candidate_Stage_Config__mdt> loadMdtStageList() {
        return [
            SELECT Stage_Key__c, Stage_Label__c, Icon_Name__c,
                   Stage_Order__c, Is_Default_Required__c, LWC_Component_Name__c,
                   Submission_Field_API_Name__c, Show_Count_Control__c, Save_Button_Label__c, Flow_API_Name__c, Merge_References__c
            FROM Candidate_Stage_Config__mdt
            WITH USER_MODE ORDER BY Stage_Order__c ASC LIMIT 1000
        ];
    }

    private static List<SubmissionStageWrapper> buildStagesFromMdtList(
            List<Candidate_Stage_Config__mdt> mdtList) {
        List<SubmissionStageWrapper> stages = new List<SubmissionStageWrapper>();
        Integer idx = 0;
        for (Candidate_Stage_Config__mdt mdt : mdtList) {
            SubmissionStageWrapper stage  = new SubmissionStageWrapper();
            stage.stageKey              = mdt.Stage_Key__c;
            stage.stageIndex            = ++idx;
            stage.isRequired            = mdt.Is_Default_Required__c;
            stage.isActive              = true;
            stage.label                 = mdt.Stage_Label__c;
            stage.iconName              = mdt.Icon_Name__c;
            stage.lwcComponentName      = mdt.LWC_Component_Name__c;
            stage.submissionFieldApiName = mdt.Submission_Field_API_Name__c;
            stage.saveButtonLabel       = mdt.Save_Button_Label__c;
            stage.flowApiName           = mdt.Flow_API_Name__c;
            stage.mergeReferences       = mdt.Merge_References__c;
            stages.add(stage);
        }
        return stages;
    }

    // Emergency hardcoded fallback — only if MDT has zero records at all
    private static List<SubmissionStageWrapper> getHardcodedFallbackStages() {
        List<List<String>> rows = new List<List<String>>{
            new List<String>{ 'Resume',      'Resume',      'utility:user'     },
            new List<String>{ 'References',  'References',  'utility:people'   },
            new List<String>{ 'BLS_Card',    'BLS Card',    'utility:note'     },
            new List<String>{ 'ACLS_Card',   'ACLS Card',   'utility:favorite' },
            new List<String>{ 'Credentials', 'Credentials', 'utility:task'     }
        };
        List<SubmissionStageWrapper> stages = new List<SubmissionStageWrapper>();
        Integer idx = 0;
        for (List<String> row : rows) {
            SubmissionStageWrapper s = new SubmissionStageWrapper();
            s.stageKey   = row[0];
            s.label      = row[1];
            s.iconName   = row[2];
            s.stageIndex = ++idx;
            s.isRequired = (s.stageKey == 'Resume');
            s.isActive   = true;
            stages.add(s);
        }
        return stages;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 1c. Public: Get master stage config list from MDT (used by LWC directly)
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled(cacheable=true)
    public static List<StageConfigWrapper> getStageConfig() {
List<StageConfigWrapper> result = new List<StageConfigWrapper>();
        for (Candidate_Stage_Config__mdt mdt : [
            SELECT Stage_Key__c, Stage_Label__c, Icon_Name__c, Stage_Order__c,
                   Is_Default_Required__c, LWC_Component_Name__c, Submission_Field_API_Name__c,
                   Show_Count_Control__c, Save_Button_Label__c, Flow_API_Name__c
            FROM Candidate_Stage_Config__mdt
            WITH USER_MODE ORDER BY Stage_Order__c ASC LIMIT 1000
        ]) {
            StageConfigWrapper w       = new StageConfigWrapper();
            w.stageKey                 = mdt.Stage_Key__c;
            w.stageLabel               = mdt.Stage_Label__c;
            w.iconName                 = mdt.Icon_Name__c;
            w.stageOrder               = Integer.valueOf(mdt.Stage_Order__c);
            w.isDefaultRequired        = mdt.Is_Default_Required__c;
            w.lwcComponentName         = mdt.LWC_Component_Name__c;
            w.submissionFieldApiName   = mdt.Submission_Field_API_Name__c;
            w.showCountControl         = mdt.Show_Count_Control__c;
            w.saveButtonLabel          = mdt.Save_Button_Label__c;
            w.flowApiName              = mdt.Flow_API_Name__c;
            result.add(w);
        }
        return result;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 1c. Fetch License Questionnaire options from Custom Metadata
    //     Returns a plain wrapper (not raw CMT) so that field names are NOT
    //     namespace-prefixed in the subscriber org's LWC JavaScript context.
    //     cacheable=true so the LWC wire adapter caches results client-side.
    // ─────────────────────────────────────────────────────────────────────────
    public class LicenseQuestionWrapper {
        @AuraEnabled public String  questionLabel      { get; set; }
        @AuraEnabled public String  optionValue        { get; set; }
        @AuraEnabled public Boolean requiresAppliedDate { get; set; }
        @AuraEnabled public Boolean requiresBoardDate   { get; set; }
        @AuraEnabled public Boolean noUploadRequired    { get; set; }
        @AuraEnabled public Decimal displayOrder        { get; set; }
    }

    @AuraEnabled(cacheable=true)
    public static List<LicenseQuestionWrapper> getLicenseQuestions() {
        List<LicenseQuestionWrapper> result = new List<LicenseQuestionWrapper>();
        for (License_Question__mdt q : [
            SELECT Question_Label__c, Option_Value__c, Display_Order__c,
                   Requires_Applied_Date__c, Requires_Board_Date__c, No_Upload_Required__c
            FROM License_Question__mdt
            WHERE Is_Active__c = true
            WITH USER_MODE ORDER BY Display_Order__c ASC
        ]) {
            LicenseQuestionWrapper w = new LicenseQuestionWrapper();
            w.questionLabel       = q.Question_Label__c;
            w.optionValue         = q.Option_Value__c;
            w.requiresAppliedDate = q.Requires_Applied_Date__c;
            w.requiresBoardDate   = q.Requires_Board_Date__c;
            w.noUploadRequired    = q.No_Upload_Required__c;
            w.displayOrder        = q.Display_Order__c;
            result.add(w);
        }
        return result;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 2. Fetch documents (Files + classic Attachments)
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled

    public static List<DocumentWrapper> getCandidateDocuments(Id candidateId, Id jobApplicantId, Id submissionId) {
List<DocumentWrapper> docs = new List<DocumentWrapper>();

        Set<Id> entityIds = new Set<Id>();
        if (candidateId    != null) entityIds.add(candidateId);
        if (jobApplicantId != null) entityIds.add(jobApplicantId);
        // Draft persistence: also include submission record to fetch generated/intermediate files
        if (submissionId   != null) entityIds.add(submissionId);
        if (entityIds.isEmpty()) return docs;

        // Modern Files
        List<ContentDocumentLink> links = [
            SELECT ContentDocumentId,
                   ContentDocument.Title,
                   ContentDocument.FileExtension,
                   ContentDocument.LatestPublishedVersionId,
                   ContentDocument.ContentSize,
                   ContentDocument.CreatedDate,
                   ContentDocument.LastModifiedDate
            FROM ContentDocumentLink
            WHERE LinkedEntityId IN :entityIds
            WITH USER_MODE ORDER BY ContentDocument.CreatedDate DESC
        ];

        Set<Id> docIds = new Set<Id>();
        for (ContentDocumentLink link : links) {
            if (docIds.contains(link.ContentDocumentId)) continue;
            docIds.add(link.ContentDocumentId);
            DocumentWrapper dw   = new DocumentWrapper();
            dw.contentDocumentId = link.ContentDocumentId;
            dw.sourceType        = 'File';
            dw.title             = link.ContentDocument.Title;
            dw.extension         = link.ContentDocument.FileExtension != null
                                       ? link.ContentDocument.FileExtension.toLowerCase() : '';
            dw.latestVersionId   = link.ContentDocument.LatestPublishedVersionId;
            dw.contentSize       = link.ContentDocument.ContentSize;
            dw.createdDate       = link.ContentDocument.CreatedDate;
            dw.lastModifiedDate  = link.ContentDocument.LastModifiedDate;
            docs.add(dw);
        }

        // Classic Attachments
        List<Attachment> attachments = [
            SELECT Id, Name, ContentType, BodyLength, CreatedDate, LastModifiedDate
            FROM Attachment
            WHERE ParentId IN :entityIds
            WITH USER_MODE ORDER BY CreatedDate DESC
        ];

        for (Attachment att : attachments) {
            DocumentWrapper dw = new DocumentWrapper();
            dw.contentDocumentId = att.Id;
            dw.sourceType        = 'Attachment';

            String attName = att.Name != null ? att.Name : 'Attachment';
            String ext     = '';
            Integer dotIdx = attName.lastIndexOf('.');
            if (dotIdx > 0 && dotIdx < attName.length() - 1) {
                ext     = attName.substring(dotIdx + 1).toLowerCase();
                attName = attName.substring(0, dotIdx);
            } else {
                ext = contentTypeToExtension(att.ContentType);
            }

            dw.title            = attName;
            dw.extension        = ext;
            dw.contentSize      = att.BodyLength;
            dw.createdDate      = att.CreatedDate;
            dw.lastModifiedDate = att.LastModifiedDate;
            docs.add(dw);
        }

        return docs;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 2a. Fetch documents for references
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static List<DocumentWrapper> getReferenceDocuments(List<Id> referenceIds) {
List<DocumentWrapper> docs = new List<DocumentWrapper>();
        if (referenceIds == null || referenceIds.isEmpty()) return docs;

        Set<Id> entityIds = new Set<Id>(referenceIds);

        // Modern Files
        List<ContentDocumentLink> links = [
            SELECT ContentDocumentId,
                   ContentDocument.Title,
                   ContentDocument.FileExtension,
                   ContentDocument.LatestPublishedVersionId,
                   ContentDocument.ContentSize,
                   ContentDocument.CreatedDate,
                   ContentDocument.LastModifiedDate,
                   LinkedEntityId
            FROM ContentDocumentLink
            WHERE LinkedEntityId IN :entityIds
            WITH USER_MODE ORDER BY ContentDocument.CreatedDate DESC
        ];

        Set<Id> docIds = new Set<Id>();
        for (ContentDocumentLink link : links) {
            if (docIds.contains(link.ContentDocumentId)) continue;
            docIds.add(link.ContentDocumentId);
            DocumentWrapper dw   = new DocumentWrapper();
            dw.contentDocumentId = link.ContentDocumentId;
            dw.sourceType        = 'File';
            dw.title             = link.ContentDocument.Title;
            dw.extension         = link.ContentDocument.FileExtension != null
                                       ? link.ContentDocument.FileExtension.toLowerCase() : '';
            dw.latestVersionId   = link.ContentDocument.LatestPublishedVersionId;
            dw.contentSize       = link.ContentDocument.ContentSize;
            dw.createdDate       = link.ContentDocument.CreatedDate;
            dw.lastModifiedDate  = link.ContentDocument.LastModifiedDate;
            dw.linkedEntityId    = link.LinkedEntityId;
            docs.add(dw);
        }

        // Classic Attachments
        List<Attachment> attachments = [
            SELECT Id, Name, ContentType, BodyLength, CreatedDate, LastModifiedDate, ParentId
            FROM Attachment
            WHERE ParentId IN :entityIds
            WITH USER_MODE ORDER BY CreatedDate DESC
        ];

        for (Attachment att : attachments) {
            DocumentWrapper dw = new DocumentWrapper();
            dw.contentDocumentId = att.Id;
            dw.sourceType        = 'Attachment';

            String attName = att.Name != null ? att.Name : 'Attachment';
            String ext     = '';
            Integer dotIdx = attName.lastIndexOf('.');
            if (dotIdx > 0 && dotIdx < attName.length() - 1) {
                ext     = attName.substring(dotIdx + 1).toLowerCase();
                attName = attName.substring(0, dotIdx);
            } else {
                ext = contentTypeToExtension(att.ContentType);
            }

            dw.title            = attName;
            dw.extension        = ext;
            dw.contentSize      = att.BodyLength;
            dw.createdDate      = att.CreatedDate;
            dw.lastModifiedDate = att.LastModifiedDate;
            dw.linkedEntityId   = att.ParentId;
            docs.add(dw);
        }

        return docs;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 2a. Candidate references
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static List<CandidateReferenceWrapper> getCandidateReferences(Id candidateId, Id jobApplicantId) {
Id resolvedCandidateId = resolveCandidateId(candidateId, jobApplicantId);
        List<CandidateReferenceWrapper> rows = new List<CandidateReferenceWrapper>();
        
        String refObjName = ResumeStudioConfig.getCandidateReferenceObjectName();
        if (resolvedCandidateId == null || !ResumeStudioConfig.isObjectAvailable(refObjName)) return rows;

        List<String> targetFields = new List<String>{
            'Candidate__c',
            'Reference_First_Name__c', 'Reference_Last_Name__c', 'Reference_Email__c',
            'Length_Under_Supervision__c', 'Supervision_Start_Date__c', 'Supervision_End_Date__c', 'Under_Supervision_Current__c',
            'Candidate_Position_Title__c', 'Position_Start_Date__c', 'Position_End_Date__c', 'Position_Current__c',
            'Competence_Rating__c', 'Strengths__c', 'Challenges__c', 'Would_Rehire__c', 'Notes__c',
            'Generated_Reference_File_Id__c'
        };

        Map<String, String> fMap = ResumeStudioConfig.getSafeFieldMap(refObjName, targetFields);
        if (fMap.isEmpty()) return rows;
        
        // Always include Id and LastModifiedDate
        List<String> queryFields = new List<String>{'Id', 'LastModifiedDate'};
        queryFields.addAll(fMap.values());

        String candField = fMap.get('Candidate__c');
        if (candField == null) return rows; // Cannot query if we don't know the Candidate lookup

        String refQuery = 'SELECT ' + String.escapeSingleQuotes(String.join(queryFields, ', '))
                     + ' FROM ' + String.escapeSingleQuotes(refObjName) 
                     + ' WHERE ' + String.escapeSingleQuotes(candField) + ' = :resolvedCandidateId'
                     + ' ORDER BY LastModifiedDate DESC';

        for (SObject rec : Database.query(refQuery, AccessLevel.USER_MODE)) {
            CandidateReferenceWrapper row = new CandidateReferenceWrapper();
            row.referenceId              = (Id) rec.get('Id');
            row.candidateId              = fMap.containsKey('Candidate__c') ? (Id) rec.get(fMap.get('Candidate__c')) : null;
            row.referenceFirstName       = fMap.containsKey('Reference_First_Name__c') ? (String) rec.get(fMap.get('Reference_First_Name__c')) : null;
            row.referenceLastName        = fMap.containsKey('Reference_Last_Name__c') ? (String) rec.get(fMap.get('Reference_Last_Name__c')) : null;
            row.referenceEmail           = fMap.containsKey('Reference_Email__c') ? (String) rec.get(fMap.get('Reference_Email__c')) : null;
            row.lengthUnderSupervision   = fMap.containsKey('Length_Under_Supervision__c') ? (String) rec.get(fMap.get('Length_Under_Supervision__c')) : null;
            row.supervisionStartDate     = fMap.containsKey('Supervision_Start_Date__c') ? (Date) rec.get(fMap.get('Supervision_Start_Date__c')) : null;
            row.supervisionEndDate       = fMap.containsKey('Supervision_End_Date__c') ? (Date) rec.get(fMap.get('Supervision_End_Date__c')) : null;
            row.underSupervisionCurrent  = fMap.containsKey('Under_Supervision_Current__c') ? (Boolean) rec.get(fMap.get('Under_Supervision_Current__c')) : false;
            row.candidatePositionTitle   = fMap.containsKey('Candidate_Position_Title__c') ? (String) rec.get(fMap.get('Candidate_Position_Title__c')) : null;
            row.positionStartDate        = fMap.containsKey('Position_Start_Date__c') ? (Date) rec.get(fMap.get('Position_Start_Date__c')) : null;
            row.positionEndDate          = fMap.containsKey('Position_End_Date__c') ? (Date) rec.get(fMap.get('Position_End_Date__c')) : null;
            row.positionCurrent          = fMap.containsKey('Position_Current__c') ? (Boolean) rec.get(fMap.get('Position_Current__c')) : false;
            row.competenceRating         = fMap.containsKey('Competence_Rating__c') ? (String) rec.get(fMap.get('Competence_Rating__c')) : null;
            row.strengths                = fMap.containsKey('Strengths__c') ? (String) rec.get(fMap.get('Strengths__c')) : null;
            row.challenges               = fMap.containsKey('Challenges__c') ? (String) rec.get(fMap.get('Challenges__c')) : null;
            row.wouldRehire              = fMap.containsKey('Would_Rehire__c') ? (String) rec.get(fMap.get('Would_Rehire__c')) : null;
            row.notes                    = fMap.containsKey('Notes__c') ? (String) rec.get(fMap.get('Notes__c')) : null;
            
            String fileIdField = fMap.get('Generated_Reference_File_Id__c');
            row.generatedFileId          = (fileIdField != null && rec.get(fileIdField) != null) ? String.valueOf(rec.get(fileIdField)) : null;
            
            rows.add(row);
        }
        return rows;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 2b. Generate single reference PDF
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static ReferencePdfResult generateReferencePdf(Id referenceId, Id candidateId) {
return generateReferencePdfInternal(referenceId, candidateId, true);
    }

    @AuraEnabled
    public static ReferencePdfResult generateReferencePdfNoLink(Id referenceId, Id candidateId) {
return generateReferencePdfInternal(referenceId, candidateId, false);
    }

    private static ReferencePdfResult generateReferencePdfInternal(Id referenceId, Id candidateId, Boolean linkToReference) {
        if (referenceId == null) throw new AuraHandledException('Reference record is required.');
        String refObjName = ResumeStudioConfig.getCandidateReferenceObjectName();
        if (!ResumeStudioConfig.isObjectAvailable(refObjName))
            throw new AuraHandledException(refObjName + ' is not available in this org.');

        List<String> targetFields = new List<String>{
            'Candidate__c', 'Reference_First_Name__c', 'Reference_Last_Name__c', 'Generated_Reference_File_Id__c'
        };
        Map<String, String> fMap = ResumeStudioConfig.getSafeFieldMap(refObjName, targetFields);
        List<String> queryFields = new List<String>{'Id'};
        queryFields.addAll(fMap.values());

        List<SObject> refList = Database.query(
            'SELECT ' + String.escapeSingleQuotes(String.join(queryFields, ', '))
            + ' FROM ' + String.escapeSingleQuotes(refObjName) + ' WHERE Id = :referenceId LIMIT 1',
            AccessLevel.USER_MODE
        );
        if (refList.isEmpty()) throw new AuraHandledException('Reference record not found.');
        SObject ref = refList[0];

        Id resolvedCandidateId = candidateId;
        if (resolvedCandidateId == null && fMap.containsKey('Candidate__c')) {
            resolvedCandidateId = (Id) ref.get(fMap.get('Candidate__c'));
        }
        if (resolvedCandidateId == null) throw new AuraHandledException('Candidate lookup is required on the reference record.');

        String first = 'Reference';
        if (fMap.containsKey('Reference_First_Name__c') && String.isNotBlank((String) ref.get(fMap.get('Reference_First_Name__c')))) {
            first = (String) ref.get(fMap.get('Reference_First_Name__c'));
        }
        String last = '';
        if (fMap.containsKey('Reference_Last_Name__c') && ref.get(fMap.get('Reference_Last_Name__c')) != null) {
            last = String.valueOf(ref.get(fMap.get('Reference_Last_Name__c')));
        }
        String baseName = 'Reference_' + sanitizeFileName((first + '_' + last).trim());
        if (String.isBlank(baseName) || baseName == 'Reference_') baseName = 'Reference_Record';

        String generatedFileField = fMap.get('Generated_Reference_File_Id__c');

        // Only use the cached file when linking to reference (merge mode)
        if (linkToReference != false) {
            String existingFileId = null;
            if (generatedFileField != null && ref.get(generatedFileField) != null) {
                existingFileId = String.valueOf(ref.get(generatedFileField));
            }
            if (String.isNotBlank(existingFileId)) {
                try {
                    ReferencePdfResult reused = new ReferencePdfResult();
                    reused.referenceId = referenceId;
                    reused.contentDocumentId = (Id) existingFileId;
                    reused.fileName = baseName + '.pdf';
                    return reused;
                } catch (Exception ex) { /* fall through to regenerate */ }
            }
        }

        Blob pdfBlob;
        if (Test.isRunningTest()) {
            pdfBlob = Blob.valueOf('Reference PDF Test Content');
        } else {
            PageReference pdfPage = Page.CandidateReferencePdf;
            pdfPage.getParameters().put('id', String.valueOf(referenceId));
            pdfBlob = pdfPage.getContentAsPDF();
        }

        ContentVersion cv = new ContentVersion();
        cv.Title          = baseName;
        cv.PathOnClient   = baseName + '.pdf';
        cv.VersionData    = pdfBlob;
        cv.IsMajorVersion = true;
        insert as user cv;

        ContentVersion inserted = [
            SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE LIMIT 1
        ];

        if (linkToReference != false) {
            // Merge mode: link the PDF to the reference record and cache the ID
            ContentDocumentLink cdl   = new ContentDocumentLink();
            cdl.ContentDocumentId     = inserted.ContentDocumentId;
            cdl.LinkedEntityId        = referenceId;
            cdl.ShareType             = 'V';
            cdl.Visibility            = 'AllUsers';
            insert as user cdl;

            if (generatedFileField != null) {
                ref.put(generatedFileField, String.valueOf(inserted.ContentDocumentId));
                update as user ref;
            }
        }
        // In separate mode (linkToReference = false): no CDL on reference, no field update.
        // The LWC will either use the PDF as-is or merge it with attached files and upload to submission.

        ReferencePdfResult result  = new ReferencePdfResult();
        result.referenceId         = referenceId;
        result.contentDocumentId   = inserted.ContentDocumentId;
        result.fileName            = baseName + '.pdf';
        return result;
    }


    // ─────────────────────────────────────────────────────────────────────────
    // 2b. Combined reference PDF (Stateful)
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static Map<String, String> generateCombinedReferencePdf(List<Id> referenceIds, Id contactId, Id submissionId) {
if (referenceIds == null || referenceIds.isEmpty()) {
            throw new AuraHandledException('No references selected.');
        }
        try {
            PageReference pdfPage = Page.CandidateReferencePdf;
            pdfPage.getParameters().put('ids', String.join(referenceIds, ','));

            Blob pdfBlob;
            if (Test.isRunningTest()) {
                pdfBlob = Blob.valueOf('Mock Combined Reference PDF Content');
            } else {
                pdfBlob = pdfPage.getContentAsPDF();
            }

            // ── Draft persistence: when submissionId is provided, store the PDF as a File
            //    on the Candidate_Submission__c record instead of on the Contact
            if (submissionId != null) {
                if (submissionId.getSObjectType() != Candidate_Submission__c.SObjectType
                    || !Schema.sObjectType.Candidate_Submission__c.isAccessible()) {
                    throw new AuraHandledException('You do not have permission to add files to this submission.');
                }
                Id docId = RspFileService.saveOnRecord(submissionId, 'References.pdf', pdfBlob);
                Map<String, String> result = new Map<String, String>();
                result.put('fileName', 'References.pdf');
                result.put('contentDocumentId', docId);
                return result;
            }

            // ── Original flow: store as ContentVersion linked to Contact ──
            ContentVersion cv = new ContentVersion();
            cv.Title = 'References.pdf';
            cv.PathOnClient = 'References.pdf';
            cv.VersionData = pdfBlob;
            cv.IsMajorVersion = true;
            insert as user cv;

            ContentVersion inserted = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE LIMIT 1];

            ContentDocumentLink cdl = new ContentDocumentLink();
            cdl.ContentDocumentId = inserted.ContentDocumentId;
            cdl.LinkedEntityId = contactId;
            cdl.ShareType = 'V';
            cdl.Visibility = 'AllUsers';
            insert as user cdl;

            Map<String, String> result = new Map<String, String>();
            result.put('fileName', cv.Title);
            result.put('contentDocumentId', inserted.ContentDocumentId);
            return result;
        } catch (Exception e) {
            throw new AuraHandledException('Error generating combined reference PDF: ' + e.getMessage());
        }
    }


    // ─────────────────────────────────────────────────────────────────────────
    // 3. Manual file upload via base64
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static String uploadFile(
        String base64Data,
        String filename,
        String contentType,
        Id recordId
    ) {
try {
            if (String.isBlank(base64Data) || String.isBlank(filename) || recordId == null) {
                throw new AuraHandledException('Invalid upload parameters.');
            }
            // Files are stored on a Candidate Submission, or on the candidate's Contact while a draft has no submission yet
            Boolean parentIsSubmission = recordId.getSObjectType() == Candidate_Submission__c.SObjectType;
            Boolean parentIsContact    = recordId.getSObjectType() == Contact.SObjectType;
            Boolean parentReadable = (parentIsSubmission && Schema.sObjectType.Candidate_Submission__c.isAccessible())
                || (parentIsContact && Schema.sObjectType.Contact.isAccessible());
            if (!Schema.sObjectType.ContentVersion.isCreateable() || !parentReadable) {
                throw new AuraHandledException('You do not have permission to add files to this record.');
            }
            // Query all existing attachments with the same name to clean up any duplicates
            List<Attachment> existingAtts = [
                SELECT Id FROM Attachment WHERE ParentId = :recordId AND Name = :filename WITH USER_MODE
            ];
            if (!existingAtts.isEmpty()) {
                delete as user existingAtts;
            }

            // Also clean up any ContentDocument versions (Files) with the same name (to fix old duplicate bugs)
            String titleWithoutExt = filename.contains('.') ? filename.substringBeforeLast('.') : filename;
            List<ContentDocumentLink> cdls = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :recordId WITH USER_MODE];
            if (!cdls.isEmpty()) {
                Set<Id> cDocIds = new Set<Id>();
                for (ContentDocumentLink cdl : cdls) cDocIds.add(cdl.ContentDocumentId);
                List<ContentDocument> docsToDelete = [SELECT Id FROM ContentDocument WHERE Id IN :cDocIds AND (Title = :filename OR Title = :titleWithoutExt) WITH USER_MODE];
                if (!docsToDelete.isEmpty()) {
                    delete as user docsToDelete;
                }
            }

            // Stored as a File on the record (same-name files are replaced)
            return RspFileService.saveOnRecord(recordId, filename, EncodingUtil.base64Decode(base64Data));
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Upload failed: ' + e.getMessage());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3a. Inline preview source
    //     Returns the Id the page uses to show a document inline: a classic
    //     Attachment (00P) is returned as is; for a File (069) the Id of its
    //     latest ContentVersion (068) is returned. Nothing is written.
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static String createInlinePreviewAttachment(Id sourceDocId, Id recordId) {
        try {
            if (sourceDocId == null) throw new AuraHandledException('Source document is required.');
            String prefix = ((String) sourceDocId).substring(0, 3);
            if (prefix == '00P') return (String) sourceDocId;
            if (prefix != '069') throw new AuraHandledException('Unsupported source document type for inline preview.');

            // Only files the user can already see are returned
            List<ContentVersion> versionRows = [
                SELECT Id FROM ContentVersion
                WHERE ContentDocumentId = :sourceDocId AND IsLatest = true WITH USER_MODE LIMIT 1
            ];
            if (versionRows.isEmpty()) throw new AuraHandledException('Unable to find latest file version for preview.');
            return (String) versionRows[0].Id;
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Inline preview generation failed: ' + e.getMessage());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3b. Upload File to Contact and Link to Submission
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static String uploadAndLinkFile(
        String base64Data,
        String filename,
        String contentType,
        Id contactId,
        Id submissionId
    ) {
try {
            if (String.isBlank(base64Data) || String.isBlank(filename) || contactId == null || submissionId == null) {
                throw new AuraHandledException('Invalid upload parameters.');
            }

            // Remove any stale CDL from this Submission for a file with the same name.
            // We only unlink from the Submission — the file stays on the Contact for future reuse.
            String titleWithoutExt = filename.contains('.') ? filename.substringBeforeLast('.') : filename;
            List<ContentDocumentLink> existingCdls = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :submissionId WITH USER_MODE];
            if (!existingCdls.isEmpty()) {
                Set<Id> cDocIds = new Set<Id>();
                for (ContentDocumentLink cdl : existingCdls) cDocIds.add(cdl.ContentDocumentId);
                // Find docs on this Submission that match the filename
                List<ContentDocument> sameTitleDocs = [SELECT Id FROM ContentDocument WHERE Id IN :cDocIds AND (Title = :filename OR Title = :titleWithoutExt) WITH USER_MODE];
                if (!sameTitleDocs.isEmpty()) {
                    Set<Id> sameTitleIds = new Set<Id>();
                    for (ContentDocument cd : sameTitleDocs) sameTitleIds.add(cd.Id);
                    // Only delete the ContentDocumentLink — the ContentDocument stays on Contact
                    List<ContentDocumentLink> staleLinks = [SELECT Id FROM ContentDocumentLink WHERE ContentDocumentId IN :sameTitleIds AND LinkedEntityId = :submissionId WITH USER_MODE];
                    if (!staleLinks.isEmpty()) delete as user staleLinks;
                }
            }

            ContentVersion cv = new ContentVersion();
            cv.VersionData = EncodingUtil.base64Decode(base64Data);
            cv.Title = filename;
            cv.PathOnClient = filename;
            // DO NOT use FirstPublishLocationId as it can restrict visibility for community users
            insert as user cv;

            cv = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE];

            // 1. Explicitly link to Contact with AllUsers visibility
            ContentDocumentLink cdlContact = new ContentDocumentLink();
            cdlContact.ContentDocumentId = cv.ContentDocumentId;
            cdlContact.LinkedEntityId = contactId;
            cdlContact.ShareType = 'V';
            cdlContact.Visibility = 'AllUsers';
            insert as user cdlContact;

            // 2. Explicitly link to Submission with AllUsers visibility
            ContentDocumentLink cdlSubmission = new ContentDocumentLink();
            cdlSubmission.ContentDocumentId = cv.ContentDocumentId;
            cdlSubmission.LinkedEntityId = submissionId;
            cdlSubmission.ShareType = 'V';
            cdlSubmission.Visibility = 'AllUsers';
            insert as user cdlSubmission;

            return cv.ContentDocumentId;
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Upload and Link failed: ' + e.getMessage());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3c. Upload File to Submission ONLY
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static String uploadToSubmissionOnly(
        String base64Data,
        String filename,
        String contentType,
        Id submissionId
    ) {
        try {
            if (String.isBlank(base64Data) || String.isBlank(filename) || submissionId == null) {
                throw new AuraHandledException('Invalid upload parameters.');
            }

            // Remove any stale CDL from this Submission for a file with the same name.
            String titleWithoutExt = filename.contains('.') ? filename.substringBeforeLast('.') : filename;
            List<ContentDocumentLink> existingCdls = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :submissionId WITH USER_MODE];
            if (!existingCdls.isEmpty()) {
                Set<Id> cDocIds = new Set<Id>();
                for (ContentDocumentLink cdl : existingCdls) cDocIds.add(cdl.ContentDocumentId);
                List<ContentDocument> sameTitleDocs = [SELECT Id FROM ContentDocument WHERE Id IN :cDocIds AND (Title = :filename OR Title = :titleWithoutExt) WITH USER_MODE];
                if (!sameTitleDocs.isEmpty()) {
                    Set<Id> sameTitleIds = new Set<Id>();
                    for (ContentDocument cd : sameTitleDocs) sameTitleIds.add(cd.Id);
                    List<ContentDocumentLink> staleLinks = [SELECT Id FROM ContentDocumentLink WHERE ContentDocumentId IN :sameTitleIds AND LinkedEntityId = :submissionId WITH USER_MODE];
                    if (!staleLinks.isEmpty()) delete as user staleLinks;
                }
            }

            ContentVersion cv = new ContentVersion();
            cv.VersionData = EncodingUtil.base64Decode(base64Data);
            cv.Title = filename;
            cv.PathOnClient = filename;
            insert as user cv;

            cv = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE];

            ContentDocumentLink cdlSubmission = new ContentDocumentLink();
            cdlSubmission.ContentDocumentId = cv.ContentDocumentId;
            cdlSubmission.LinkedEntityId = submissionId;
            cdlSubmission.ShareType = 'V';
            cdlSubmission.Visibility = 'AllUsers';
            insert as user cdlSubmission;

            return cv.ContentDocumentId;
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Upload and Link failed: ' + e.getMessage());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3c. Link Existing File to Submission
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static String linkExistingFileToSubmission(Id sourceDocId, Id submissionId, String stageName) {
if (sourceDocId == null || submissionId == null || String.isBlank(stageName)) {
            throw new AuraHandledException('linkExistingFileToSubmission: all parameters are required.');
        }
        try {
            String prefix = ((String) sourceDocId).substring(0, 3);
            if (prefix == '00P') {
                // For classic attachments, fallback to copying since we can't multi-link them
                return copyFileToSubmission(sourceDocId, submissionId, stageName);
            } else if (prefix == '069') {
                // Remove the stale CDL from this Submission for any file that was previously
                // linked with the same stage name. We only unlink — NOT delete the ContentDocument,
                // so the original file stays on the Contact for reuse in future submissions.
                List<ContentDocumentLink> existingLinks = [SELECT Id, ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :submissionId WITH USER_MODE];
                if (!existingLinks.isEmpty()) {
                    Set<Id> existingDocIds = new Set<Id>();
                    for (ContentDocumentLink l : existingLinks) existingDocIds.add(l.ContentDocumentId);

                    List<ContentDocument> oldStageDocs = [
                        SELECT Id FROM ContentDocument
                        WHERE Id IN :existingDocIds AND Id != :sourceDocId AND Title = :stageName WITH USER_MODE
                    ];
                    if (!oldStageDocs.isEmpty()) {
                        Set<Id> oldStageIds = new Set<Id>();
                        for (ContentDocument cd : oldStageDocs) oldStageIds.add(cd.Id);
                        // Only remove the CDL from Submission — file stays on Contact
                        List<ContentDocumentLink> staleLinks = [SELECT Id FROM ContentDocumentLink WHERE ContentDocumentId IN :oldStageIds AND LinkedEntityId = :submissionId WITH USER_MODE];
                        if (!staleLinks.isEmpty()) delete as user staleLinks;
                    }
                }

                // Do NOT rename the Contact's file — it keeps its original name
                // (removing: doc.Title = stageName; update doc;)

                // Create link if it doesn't already exist
                List<ContentDocumentLink> linkCheck = [
                    SELECT Id FROM ContentDocumentLink 
                    WHERE ContentDocumentId = :sourceDocId AND LinkedEntityId = :submissionId 
                    WITH USER_MODE LIMIT 1
                ];
                if (linkCheck.isEmpty()) {
                    ContentDocumentLink newLink = new ContentDocumentLink();
                    newLink.ContentDocumentId = sourceDocId;
                    newLink.LinkedEntityId = submissionId;
                    newLink.ShareType = 'V';
                    newLink.Visibility = 'AllUsers';
                    insert as user newLink;
                }
                
                return sourceDocId;
            } else {
                throw new AuraHandledException('Unsupported document type: ' + prefix);
            }
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Link file failed: ' + e.getMessage());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3d. Unlink File from Submission (Delete link only)
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static void unlinkSubmissionFile(Id documentId, Id submissionId) {
if (documentId == null || submissionId == null) return;
        try {
            String prefix = ((String) documentId).substring(0, 3);
            if (prefix == '00P') {
                List<Attachment> atts = [SELECT Id FROM Attachment WHERE Id = :documentId AND ParentId = :submissionId WITH USER_MODE LIMIT 1];
                if (!atts.isEmpty()) delete as user atts;
            } else if (prefix == '069') {
                List<ContentDocumentLink> links = [
                    SELECT Id FROM ContentDocumentLink 
                    WHERE ContentDocumentId = :documentId AND LinkedEntityId = :submissionId 
                    WITH USER_MODE LIMIT 1
                ];
                if (!links.isEmpty()) delete as user links;
            }
        } catch (Exception e) {
            throw new AuraHandledException('Failed to unlink file: ' + e.getMessage());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3e. Copy a file (ContentDocument OR Attachment) to the Submission record
    //     as a File named after the stage.  Replaces any existing file
    //     with the same name.  Returns the new ContentDocument Id (069 prefix).
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static String copyFileToSubmission(Id sourceDocId, Id submissionId, String stageName) {
if (sourceDocId == null || submissionId == null || String.isBlank(stageName)) {
            throw new AuraHandledException('copyFileToSubmission: all parameters are required.');
        }
        if (!Schema.sObjectType.ContentVersion.isCreateable()
            || submissionId.getSObjectType() != Candidate_Submission__c.SObjectType
            || !Schema.sObjectType.Candidate_Submission__c.isAccessible()) {
            throw new AuraHandledException('You do not have permission to add files to this submission.');
        }
        try {
            Blob fileBody;
            String extension = 'pdf';
            String prefix = ((String) sourceDocId).substring(0, 3);

            if (prefix == '00P') {
                // Classic Attachment
                Attachment src = [SELECT Body, ContentType, Name FROM Attachment WHERE Id = :sourceDocId WITH USER_MODE LIMIT 1];
                fileBody = src.Body;
                String n = src.Name;
                Integer dotIdx = n.lastIndexOf('.');
                if (dotIdx > 0 && dotIdx < n.length() - 1) extension = n.substring(dotIdx + 1).toLowerCase();
            } else if (prefix == '069') {
                // Modern File (ContentDocument)
                List<ContentVersion> cvs = [
                    SELECT VersionData, FileExtension FROM ContentVersion
                    WHERE ContentDocumentId = :sourceDocId AND IsLatest = true WITH USER_MODE LIMIT 1
                ];
                if (cvs.isEmpty()) throw new AuraHandledException('Source file version not found.');
                fileBody  = cvs[0].VersionData;
                extension = String.isBlank(cvs[0].FileExtension) ? 'pdf' : cvs[0].FileExtension.toLowerCase();
            } else {
                throw new AuraHandledException('Unsupported document type: ' + prefix);
            }

            String fileName = stageName + '.' + extension;

            // Stored as a File on the submission; files with the same name are replaced (never the source file)
            return RspFileService.saveOnRecord(submissionId, fileName, fileBody, prefix == '069' ? sourceDocId : null);
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('copyFileToSubmission failed: ' + e.getMessage());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3c. Delete a file (Attachment) from the Submission record
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static void deleteSubmissionFile(Id documentId) {
if (documentId == null) {
            return;
        }
        try {
            String prefix = ((String) documentId).substring(0, 3);
            if (prefix == '00P') {
                List<Attachment> atts = [SELECT Id FROM Attachment WHERE Id = :documentId WITH USER_MODE LIMIT 1];
                if (!atts.isEmpty()) {
                    delete as user atts;
                }
            } else if (prefix == '069') {
                List<ContentDocument> docs = [SELECT Id FROM ContentDocument WHERE Id = :documentId WITH USER_MODE LIMIT 1];
                if (!docs.isEmpty()) {
                    delete as user docs;
                }
            }
        } catch (Exception e) {
            throw new AuraHandledException('Failed to delete file: ' + e.getMessage());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 4. Save the Candidate Submission record
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static Id saveSubmission(String submissionDataJSON) {
try {
            Map<String, Object> submissionData =
                (Map<String, Object>) JSON.deserializeUntyped(submissionDataJSON);

            String rawCandidateId = submissionData.get('candidateId') != null
                ? String.valueOf(submissionData.get('candidateId')) : null;
            if (String.isBlank(rawCandidateId)) {
                throw new AuraHandledException(
                    'Candidate ID is required. Please submit from a valid Contact record.'
                );
            }

            // ── Draft persistence: check for existing Draft submission to update ──
            String rawSubmissionId = submissionData.get('submissionId') != null
                ? String.valueOf(submissionData.get('submissionId')) : null;

            Candidate_Submission__c sub;
            Boolean isUpdatingDraft = false;

            if (String.isNotBlank(rawSubmissionId)) {
                // Update existing Draft record instead of creating new
                sub = new Candidate_Submission__c(Id = (Id) rawSubmissionId);
                isUpdatingDraft = true;
                System.debug('saveSubmission — updating existing Draft: ' + rawSubmissionId);
            } else {
                // Legacy fallback: create new record
                sub = new Candidate_Submission__c();
                sub.Candidate__c = (Id) rawCandidateId;
                
                // Explicitly set to 'Submission' record type so it doesn't default to 'Submission_Template'
                Map<String, Schema.RecordTypeInfo> rtMap = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName();
                if (rtMap.containsKey('Submission')) {
                    sub.RecordTypeId = rtMap.get('Submission').getRecordTypeId();
                }
                
                System.debug('saveSubmission — creating new submission (no draft)');
            }

            sub.Approval_Status__c = 'Draft';

            String rawJaLookupName = ResumeStudioConfig.getJobApplicantLookupName();
            String subObjName = String.valueOf(Candidate_Submission__c.SObjectType);
            String jaLookupName = ResumeStudioConfig.getSafeField(subObjName, rawJaLookupName);
            if (jaLookupName == null) jaLookupName = rawJaLookupName;

            if (submissionData.get('jobApplicantId') != null
                    && Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey(jaLookupName.toLowerCase()))
                sub.put(jaLookupName, (Id) String.valueOf(submissionData.get('jobApplicantId')));
            if (submissionData.get('accountId') != null)
                sub.Account__c = (Id) String.valueOf(submissionData.get('accountId'));
            if (submissionData.get('accountManagerId') != null)
                sub.Account_Manager__c = (Id) String.valueOf(submissionData.get('accountManagerId'));

            Map<String, Object> documents = (Map<String, Object>) submissionData.get('documents');
            String resumeDocId = (documents != null && documents.get('Resume') != null)
                ? String.valueOf(documents.get('Resume')) : null;

            // ── Re-query existing stage field values dynamically to preserve values
            // set by external processes like AutoQueueable that LWC may not know about.
            Map<String, Object> stageStatus = (Map<String, Object>) submissionData.get('stageStatus');

            if (isUpdatingDraft && stageStatus != null && !stageStatus.isEmpty()) {
                Set<String> fieldSet = new Set<String>();
                Map<String, Schema.SObjectField> sObjectFieldMap = Schema.SObjectType.Candidate_Submission__c.fields.getMap();
                for (String k : stageStatus.keySet()) {
                    if (sObjectFieldMap.containsKey(k)) {
                        fieldSet.add(k);
                    }
                }
                if (!fieldSet.isEmpty()) {
                    // Field names come only from the Candidate_Submission__c describe map (validated above)
                    Id draftSubId = sub.Id;
                    String draftFieldsSoql = 'SELECT ' + String.escapeSingleQuotes(String.join(new List<String>(fieldSet), ', ')) +
                                  ' FROM Candidate_Submission__c WHERE Id = :draftSubId LIMIT 1';
                    try {
                        List<SObject> existingList = Database.query(draftFieldsSoql, AccessLevel.USER_MODE);
                        if (!existingList.isEmpty()) {
                            SObject existingObj = existingList[0];
                            for (String fName : fieldSet) {
                                try {
                                    Object existingVal = existingObj.get(fName);
                                    // If database has 'true' or 'Completed', don't let LWC downgrade it
                                    if (existingVal instanceof Boolean && (Boolean)existingVal == true) {
                                        stageStatus.put(fName, true);
                                    } else if (existingVal instanceof String && String.valueOf(existingVal) == 'Completed') {
                                        stageStatus.put(fName, 'Completed');
                                    }
                                } catch (Exception ignored) {}
                            }
                        }
                    } catch (Exception qErr) {
                        System.debug('Failed to query existing dynamic fields: ' + qErr.getMessage());
                    }
                }
            }

            if (stageStatus != null) {
                // Dynamically assign fields based on API names passed from LWC
                for (String fieldApiName : stageStatus.keySet()) {
                    try {
                        Object val = stageStatus.get(fieldApiName);
                        if (val instanceof Boolean) {
                            sub.put(fieldApiName, (Boolean) val);
                        } else if (val != null) {
                            sub.put(fieldApiName, String.valueOf(val));
                        }
                    } catch (Exception e) {
                        System.debug('Failed to set dynamic field: ' + fieldApiName + ' - ' + e.getMessage());
                    }
                }
            }

            Boolean isCombineEnabled = toBoolean(submissionData.get('isCombineEnabled'));
            
            // Set Default_Attachment_Mode__c based on toggle before insert/update
            sub.Default_Attachment_Mode__c = isCombineEnabled ? 'Merge' : 'Separate';

            // Explicitly set the Name field to match manual entry behavior ([Candidate Name] - [Job/Account Name])
            try {
                String subName = '';
                List<Contact> cList = [SELECT Name FROM Contact WHERE Id = :rawCandidateId WITH USER_MODE LIMIT 1];
                if (!cList.isEmpty()) {
                    subName = cList[0].Name;
                }

                if (submissionData.get('jobApplicantId') != null) {
                    Id jaId = (Id) String.valueOf(submissionData.get('jobApplicantId'));
                    String jaObjName = ResumeStudioConfig.getJobApplicantObjectName();
                    String jaJobField = ResumeStudioConfig.getSafeField(jaObjName, 'Job__c');
                    if (jaJobField != null) {
                        String jobRel = jaJobField.endsWith('__c') ? jaJobField.replace('__c', '__r') : jaJobField;
                        if (jobRel.endsWith('Id')) {
                            jobRel = jobRel.substring(0, jobRel.length() - 2);
                        }
                        List<SObject> jList = Database.query('SELECT ' + String.escapeSingleQuotes(jobRel) + '.Name FROM ' + String.escapeSingleQuotes(jaObjName) + ' WHERE Id = :jaId LIMIT 1', AccessLevel.USER_MODE);
                        if (!jList.isEmpty() && jList[0].getSObject(jobRel) != null) {
                            String jName = (String) jList[0].getSObject(jobRel).get('Name');
                            if (String.isNotBlank(jName)) {
                                subName += ' - ' + jName;
                            }
                        }
                    }
                } else if (submissionData.get('accountId') != null) {
                    Id accId = (Id) String.valueOf(submissionData.get('accountId'));
                    List<Account> aList = [SELECT Name FROM Account WHERE Id = :accId WITH USER_MODE LIMIT 1];
                    if (!aList.isEmpty()) {
                        subName += ' - ' + aList[0].Name;
                    }
                }
                
                if (String.isNotBlank(subName)) {
                    if (subName.length() > 80) subName = subName.substring(0, 80);
                    sub.put('Name', subName);
                }
            } catch (Exception ex) {
                System.debug('Failed to set Submission Name dynamically: ' + ex.getMessage());
            }

            if (isUpdatingDraft) {
                update as user sub;
            } else {
                sub.Candidate__c = (Id) rawCandidateId;
                insert as user sub;
            }

            // ── Draft persistence: DO NOT clean up intermediate Attachments on submission.
            //    We will retain all original files and update Document_Selection_JSON__c
            //    to explicitly mark the "final" selected files for the Email UI.
            String mergedAttachmentIdStr = (String) submissionData.get('mergedAttachmentId');
            List<Object> rawDocIds = (List<Object>) submissionData.get('individualDocIds');

            if (isUpdatingDraft) {
                // DO NOT delete intermediate attachments anymore. 
                // They remain so they can be modified if wizard is reopened.
            }

            // ── Attachment strategy: combined vs separate ──────────────────

            System.debug('saveSubmission — isCombineEnabled: ' + isCombineEnabled);

            if (isCombineEnabled) {
                // ── COMBINE ON ──
                // The merged attachment is already on the submission record if mergedAttachmentIdStr is populated.
                // We only need to handle the base64 fallback.
                String mergedPdfBase64 = (String) submissionData.get('mergedPdfBase64');
                if (String.isBlank(mergedAttachmentIdStr) && String.isNotBlank(mergedPdfBase64)) {
                    ContentVersion cv = new ContentVersion();
                    cv.Title = 'Candidate_Submission_Package.pdf';
                    cv.PathOnClient = 'Candidate_Submission_Package.pdf';
                    cv.VersionData = EncodingUtil.base64Decode(mergedPdfBase64);
                    cv.IsMajorVersion = true;
                    insert as user cv;

                    Id cDocId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE LIMIT 1].ContentDocumentId;

                    ContentDocumentLink cdl = new ContentDocumentLink();
                    cdl.ContentDocumentId = cDocId;
                    cdl.LinkedEntityId    = sub.Id;
                    cdl.ShareType         = 'V';
                    cdl.Visibility        = 'AllUsers';
                    insert as user cdl;
                    
                    mergedAttachmentIdStr = cDocId; // track it for JSON
                }
            }

            // ── ALWAYS LINK INDIVIDUAL FILES ──
            // 00P attachments (like References, Previews) are already parented to sub.Id.
            // We ONLY need to insert ContentDocumentLinks for 069 (Files) that aren't already linked.
            // This ensures files like Resume are attached to the Submission record for visibility,
            // regardless of whether they were combined into a final packet.
            if (rawDocIds != null && !rawDocIds.isEmpty()) {
                List<Id> contentDocIds = new List<Id>();
                for (Object o : rawDocIds) {
                    if (o == null) continue;
                    String idStr = String.valueOf(o).trim();
                    if (String.isNotBlank(idStr) && idStr.substring(0, 3) == '069') {
                        try { contentDocIds.add((Id) idStr); } catch (Exception idEx) {}
                    }
                }

                if (!contentDocIds.isEmpty()) {
                    // Check existing CDLs to prevent duplicates
                    Set<Id> existingDocIds = new Set<Id>();
                    for (ContentDocumentLink existing : [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :sub.Id AND ContentDocumentId IN :contentDocIds WITH USER_MODE]) {
                        existingDocIds.add(existing.ContentDocumentId);
                    }
                    
                    List<ContentDocumentLink> cdlsToInsert = new List<ContentDocumentLink>();
                    for (Id docId : contentDocIds) {
                        if (!existingDocIds.contains(docId)) {
                            ContentDocumentLink cdl = new ContentDocumentLink();
                            cdl.ContentDocumentId = docId;
                            cdl.LinkedEntityId    = sub.Id;
                            cdl.ShareType         = 'V';
                            cdl.Visibility        = 'AllUsers';
                            cdlsToInsert.add(cdl);
                        }
                    }
                    if (!cdlsToInsert.isEmpty()) {
                        List<Database.SaveResult> results = Database.insert(cdlsToInsert, false, AccessLevel.USER_MODE);
                        for (Database.SaveResult sr : results) {
                            if (!sr.isSuccess()) {
                                for (Database.Error err : sr.getErrors()) {
                                    System.debug('❌ Error linking file: ' + err.getMessage());
                                }
                            }
                        }
                    }
                }
            }

            // ── Write final state back to Document_Selection_JSON__c ──
            // This allows the Review email logic to know exactly which files are the "Final" ones
            // out of the many intermediates sitting on the record.
            Candidate_Submission__c existingSub = [SELECT Document_Selection_JSON__c FROM Candidate_Submission__c WHERE Id = :sub.Id WITH USER_MODE LIMIT 1];
            Map<String, Object> draftJson = new Map<String, Object>();
            if (String.isNotBlank(existingSub.Document_Selection_JSON__c)) {
                try {
                    draftJson = (Map<String, Object>) JSON.deserializeUntyped(existingSub.Document_Selection_JSON__c);
                } catch(Exception e) {}
            }
            
            if (submissionData.containsKey('documents')) {
                draftJson.put('documents', submissionData.get('documents'));
            }
            if (submissionData.containsKey('stageStatus')) {
                draftJson.put('stageStatus', submissionData.get('stageStatus'));
            }

            draftJson.put('isCombineEnabled', isCombineEnabled);
            draftJson.put('finalMergedAttachmentId', isCombineEnabled ? mergedAttachmentIdStr : null);
            draftJson.put('finalIndividualDocIds', rawDocIds);
            
            Candidate_Submission__c jsonUpdate = new Candidate_Submission__c(Id = sub.Id);
            jsonUpdate.Document_Selection_JSON__c = JSON.serialize(draftJson);
            update as user jsonUpdate;

            // ── Cleanup: remove old merged PDFs and inline previews ──
            List<Attachment> attachmentsToDelete = new List<Attachment>();
            List<ContentDocumentLink> cdlsToDelete = new List<ContentDocumentLink>();

            // Always clean up InlinePreviews and old Submission Packets (Attachments)
            List<Attachment> allAtts = [SELECT Id, Name FROM Attachment WHERE ParentId = :sub.Id WITH USER_MODE];
            for (Attachment a : allAtts) {
                if (a.Name != null && a.Name.startsWith('InlinePreview_')) {
                    attachmentsToDelete.add(a);
                } else if (a.Name != null && a.Name.contains('Submission_Packet') && String.valueOf(a.Id) != mergedAttachmentIdStr) {
                    attachmentsToDelete.add(a);
                }
            }

            // Always clean up old merged PDFs (ContentDocumentLinks), but KEEP all original files (SSN, References, etc)
            List<ContentDocumentLink> allCdls = [SELECT Id, ContentDocumentId, ContentDocument.Title FROM ContentDocumentLink WHERE LinkedEntityId = :sub.Id WITH USER_MODE];
            for (ContentDocumentLink cdl : allCdls) {
                if (cdl.ContentDocument != null && cdl.ContentDocument.Title != null && cdl.ContentDocument.Title.contains('Candidate_Submission_Package')) {
                    if (String.valueOf(cdl.ContentDocumentId) != mergedAttachmentIdStr) {
                        cdlsToDelete.add(cdl);
                    }
                }
            }

            // Files the user cannot delete (sharing) are skipped: log and continue
            if (!attachmentsToDelete.isEmpty()) {
                try {
                    delete as user attachmentsToDelete;
                } catch (Exception e) {
                    System.debug('Failed to delete old previews / packets: ' + e.getMessage());
                }
            }
            if (!cdlsToDelete.isEmpty()) {
                try {
                    delete as user cdlsToDelete;
                } catch (Exception e) {
                    System.debug('Failed to delete old merged files: ' + e.getMessage());
                }
            }


            // ── Trigger email to Account Manager ──────────────────────────────
            // Only fire if an Account Manager was selected (set in saveSubmission above)
            Boolean skipAutoEmail = submissionData.containsKey('skipAutoEmail') ? (Boolean)submissionData.get('skipAutoEmail') : false;
            
            if (!skipAutoEmail) {
                Candidate_Submission__c emailCheck = [
                    SELECT Account_Manager__c, Account_Manager__r.Email 
                    FROM   Candidate_Submission__c 
                    WHERE  Id = :sub.Id 
                    WITH USER_MODE LIMIT 1
                ];
                if (emailCheck.Account_Manager__c != null) {
                    if (emailCheck.Account_Manager__r != null && String.isNotBlank(emailCheck.Account_Manager__r.Email)) {
                        System.enqueueJob(new CandidateSubmissionEmailQueueable(new Set<Id>{ sub.Id }));
                    } else {
                        System.debug('⚠️ Skipping email enqueue: Account Manager (' + emailCheck.Account_Manager__c + ') has no email address.');
                    }
                }
            }

            return sub.Id;


        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException(e.getMessage() + ' at line ' + e.getLineNumber());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 5. Return Base64 strings for PDF merge
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static Map<Id, String> getDocumentBase64Map(List<Id> docIds) {
Map<Id, String> base64Map = new Map<Id, String>();
        if (docIds == null || docIds.isEmpty()) return base64Map;

        List<Id> contentDocIds = new List<Id>();
        List<Id> attachmentIds  = new List<Id>();

        for (Id docId : docIds) {
            String prefix = ((String) docId).substring(0, 3);
            if (prefix == '069')      contentDocIds.add(docId);
            else if (prefix == '00P') attachmentIds.add(docId);
        }

        if (!contentDocIds.isEmpty()) {
            for (ContentVersion cv : [
                SELECT ContentDocumentId, VersionData
                FROM ContentVersion
                WHERE ContentDocumentId IN :contentDocIds AND IsLatest = true WITH USER_MODE
            ]) {
                base64Map.put(cv.ContentDocumentId, EncodingUtil.base64Encode(cv.VersionData));
            }
        }

        if (!attachmentIds.isEmpty()) {
            for (Attachment att : [SELECT Id, Body FROM Attachment WHERE Id IN :attachmentIds WITH USER_MODE]) {
                base64Map.put(att.Id, EncodingUtil.base64Encode(att.Body));
            }
        }

        return base64Map;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 5a. Return Base64 string for a single document (keeps heap per call low)
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static String getDocumentBase64(Id docId) {
        if (docId == null) return null;
        String prefix = ((String) docId).substring(0, 3);

        if (prefix == '069') {
            List<ContentVersion> cvs = [
                SELECT VersionData
                FROM ContentVersion
                WHERE ContentDocumentId = :docId AND IsLatest = true
                WITH USER_MODE LIMIT 1
            ];
            return cvs.isEmpty() ? null : EncodingUtil.base64Encode(cvs[0].VersionData);
        } else if (prefix == '00P') {
            List<Attachment> atts = [SELECT Body FROM Attachment WHERE Id = :docId WITH USER_MODE LIMIT 1];
            return atts.isEmpty() ? null : EncodingUtil.base64Encode(atts[0].Body);
        }
        return null;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 6. Server-side PDF merge (kept for fallback)
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static String mergePDFsServerSide(List<Id> docIds, Id candidateId) {
if (docIds == null || docIds.isEmpty())
            throw new AuraHandledException('No documents selected for merge.');
        if (candidateId == null)
            throw new AuraHandledException('Candidate ID required.');
        if (!Schema.sObjectType.ContentVersion.isCreateable()
            || candidateId.getSObjectType() != Contact.SObjectType
            || !Schema.sObjectType.Contact.isAccessible())
            throw new AuraHandledException('You do not have permission to add files to this record.');

        try {
            // Read every selected document once, then keep the PDFs in the order they were selected
            Set<Id> fileDocIds = new Set<Id>();
            Set<Id> attachmentDocIds = new Set<Id>();
            for (Id docId : docIds) {
                String prefix = ((String) docId).substring(0, 3);
                if (prefix == '069') fileDocIds.add(docId);
                else if (prefix == '00P') attachmentDocIds.add(docId);
            }
            Map<Id, Blob> pdfByDocId = new Map<Id, Blob>();
            if (!fileDocIds.isEmpty()) {
                for (ContentVersion cv : [
                    SELECT ContentDocumentId, VersionData, FileExtension
                    FROM ContentVersion
                    WHERE ContentDocumentId IN :fileDocIds AND IsLatest = true WITH USER_MODE
                ]) {
                    if (cv.FileExtension != null && cv.FileExtension.toLowerCase() == 'pdf')
                        pdfByDocId.put(cv.ContentDocumentId, cv.VersionData);
                }
            }
            if (!attachmentDocIds.isEmpty()) {
                for (Attachment att : [SELECT Id, Body, ContentType, Name FROM Attachment WHERE Id IN :attachmentDocIds WITH USER_MODE]) {
                    Boolean isPdf = (att.ContentType != null && att.ContentType.toLowerCase().contains('pdf'))
                                 || (att.Name != null && att.Name.toLowerCase().endsWith('.pdf'));
                    if (isPdf) pdfByDocId.put(att.Id, att.Body);
                }
            }
            List<Blob> pdfBlobs = new List<Blob>();
            for (Id docId : docIds) {
                if (pdfByDocId.containsKey(docId)) pdfBlobs.add(pdfByDocId.get(docId));
            }

            if (pdfBlobs.isEmpty())
                throw new AuraHandledException('No valid PDF documents found to merge.');

            Blob mergedBlob  = pdfBlobs[0];
            String fileName  = pdfBlobs.size() > 1
                ? 'Merged_' + pdfBlobs.size() + 'PDFs_' + System.now().getTime() + '.pdf'
                : 'Merged_PDF_' + System.now().getTime() + '.pdf';

            // Stored as a File on the candidate's Contact (the name is unique, so nothing is replaced)
            ContentVersion mergedCv = new ContentVersion();
            mergedCv.Title          = fileName;
            mergedCv.PathOnClient   = fileName;
            mergedCv.VersionData    = mergedBlob;
            mergedCv.IsMajorVersion = true;
            insert as user mergedCv;

            ContentDocumentLink mergedLink = new ContentDocumentLink();
            mergedLink.ContentDocumentId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :mergedCv.Id WITH USER_MODE LIMIT 1].ContentDocumentId;
            mergedLink.LinkedEntityId    = candidateId;
            mergedLink.ShareType         = 'V';
            mergedLink.Visibility        = 'AllUsers';
            insert as user mergedLink;

            return EncodingUtil.base64Encode(mergedBlob);

        } catch (QueryException e) {
            throw new AuraHandledException('Document query error: ' + e.getMessage());
        } catch (Exception e) {
            throw new AuraHandledException('Merge failed: ' + e.getMessage());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 7. Draft Submission Management
    //    Creates or retrieves an existing Draft Candidate_Submission__c record
    //    so that intermediate files can be stored on it from the very first stage.
    //    Duplicate handling: one draft per Candidate + Job Applicant combo.
    //    When no Job Applicant, each entry creates a new draft.
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static Map<String, Object> getOrCreateDraftSubmission(Id candidateId, Id jobApplicantId, Id accountId, Id specificSubmissionId) {
if (candidateId == null && specificSubmissionId == null) {
            throw new AuraHandledException('Candidate ID or Submission ID is required to create a draft submission.');
        }

        Map<String, Object> result = new Map<String, Object>();

        if (specificSubmissionId != null) {
            List<Candidate_Submission__c> subs = [
                SELECT Id, Document_Selection_JSON__c, Approval_Status__c
                FROM Candidate_Submission__c 
                WHERE Id = :specificSubmissionId WITH USER_MODE LIMIT 1
            ];
            if (!subs.isEmpty()) {
                result.put('submissionId', subs[0].Id);
                result.put('documentSelectionJson', subs[0].Document_Selection_JSON__c);
                result.put('approvalStatus', subs[0].Approval_Status__c);
                result.put('isExisting', true);
                return result;
            }
        }

        // Look for existing draft (not yet submitted) for this candidate + job applicant
        // Only return records where Approval_Status__c is blank (meaning it's an unsubmitted draft).
        // If it's Submitted, Approved, Rejected, etc., we want a brand new submission.
        // Accept both null status (manual wizard draft) and 'Draft' status (auto-generated by Queueable)
        // so that the wizard resumes instead of creating a new blank record every time.
        List<Candidate_Submission__c> drafts;
        String rawJaLookupName = ResumeStudioConfig.getJobApplicantLookupName();
        String subObjName = String.valueOf(Candidate_Submission__c.SObjectType);
        String jaLookupName = ResumeStudioConfig.getSafeField(subObjName, rawJaLookupName);
        if (jaLookupName == null) jaLookupName = rawJaLookupName;

        Boolean hasJaFld = jaLookupName != null && Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey(jaLookupName.toLowerCase());
        if (jobApplicantId != null && hasJaFld) {
            drafts = (List<Candidate_Submission__c>) Database.query(
                'SELECT Id, Document_Selection_JSON__c FROM Candidate_Submission__c'
                + ' WHERE Candidate__c = :candidateId AND ' + String.escapeSingleQuotes(jaLookupName) + ' = :jobApplicantId'
                + ' AND (Approval_Status__c = null OR Approval_Status__c = \'Draft\')'
                + ' ORDER BY LastModifiedDate DESC LIMIT 1',
                AccessLevel.USER_MODE
            );
        } else if (hasJaFld) {
            drafts = (List<Candidate_Submission__c>) Database.query(
                'SELECT Id, Document_Selection_JSON__c FROM Candidate_Submission__c'
                + ' WHERE Candidate__c = :candidateId AND ' + String.escapeSingleQuotes(jaLookupName) + ' = null'
                + ' AND (Approval_Status__c = null OR Approval_Status__c = \'Draft\')'
                + ' ORDER BY LastModifiedDate DESC LIMIT 1',
                AccessLevel.USER_MODE
            );
        } else {
            drafts = [
                SELECT Id, Document_Selection_JSON__c FROM Candidate_Submission__c
                WHERE Candidate__c = :candidateId
                  AND (Approval_Status__c = null OR Approval_Status__c = 'Draft')
                WITH USER_MODE ORDER BY LastModifiedDate DESC LIMIT 1
            ];
        }

        if (!drafts.isEmpty()) {
            result.put('submissionId', drafts[0].Id);
            result.put('documentSelectionJson', drafts[0].Document_Selection_JSON__c);
            result.put('isExisting', true);
        } else {
            Candidate_Submission__c sub = new Candidate_Submission__c();
            Map<String, Schema.RecordTypeInfo> rtMap = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName();
            if (rtMap.containsKey('Submission')) {
                sub.RecordTypeId = rtMap.get('Submission').getRecordTypeId();
            }
            sub.Candidate__c = candidateId;
            if (jobApplicantId != null && hasJaFld) sub.put(jaLookupName, jobApplicantId);
            if (accountId      != null) sub.Account__c = accountId;
            insert as user sub;

            result.put('submissionId', sub.Id);
            result.put('documentSelectionJson', null);
            result.put('isExisting', false);
        }

        return result;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 7a. Persist draft state (document selections, stage status, current stage)
    //     Called on every stage change / document selection to preserve progress.
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static void saveDraftState(Id submissionId, String documentSelectionJson) {
if (submissionId == null) return;
        Candidate_Submission__c sub = new Candidate_Submission__c(Id = submissionId);
        sub.Document_Selection_JSON__c = documentSelectionJson;
        
        try {
            Map<String, Object> draftJson = (Map<String, Object>) JSON.deserializeUntyped(documentSelectionJson);
            if (draftJson != null && draftJson.containsKey('isCombineEnabled')) {
                Boolean isCombineEnabled = (Boolean) draftJson.get('isCombineEnabled');
                sub.Default_Attachment_Mode__c = isCombineEnabled ? 'Merge' : 'Separate';
            }
        } catch (Exception e) {
            System.debug('[Draft] Failed to parse JSON to extract attachment mode: ' + e.getMessage());
        }
        
        update as user sub;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 7b. Generate resume PDF and store as Attachment on Contact record.
    //     Modified to save to Contact per user request, replacing old drafts.
    //     Uses the same VF page as ResumeGeneratorController.saveResumeAsPDF.
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static Map<String, String> generateResumePdfForSubmission(
        Id contactId, Id submissionId, String candidateName, String templateId, String oldResumeId
    ) {
if (contactId == null || submissionId == null) {
            throw new AuraHandledException('Contact ID and Submission ID are required.');
        }
        try {
            String tmplId = String.isNotBlank(templateId) ? templateId : 'tmpl23';

            PageReference pdfPage;
            String vfPageName = RspStudioUtils.getVfPageForTemplate(tmplId);
            pdfPage = new PageReference('/apex/' + vfPageName);
            pdfPage.getParameters().put('contactId',  String.valueOf(contactId));
            pdfPage.getParameters().put('templateId', tmplId);
            pdfPage.getParameters().put('renderAs',   'pdf');

            Blob pdfBlob;
            if (Test.isRunningTest()) {
                pdfBlob = Blob.valueOf('TEST RESUME PDF');
            } else {
                pdfBlob = pdfPage.getContentAsPDF();
            }

            String fileName = 'RSPB_Resume.pdf';

            // Only clean up the specific old Resume and its Inline Preview, if provided
            if (String.isNotBlank(oldResumeId)) {
                // Delete the old Resume ContentDocument
                List<ContentDocument> docsToDelete = [SELECT Id FROM ContentDocument WHERE Id = :oldResumeId WITH USER_MODE LIMIT 1];
                if (!docsToDelete.isEmpty()) {
                    delete as user docsToDelete;
                }
                
                // Delete the associated InlinePreview attachment on the submission
                if (submissionId != null) {
                    String prefix = 'InlinePreview_' + oldResumeId + '%';
                    List<Attachment> attsToDelete = [SELECT Id FROM Attachment WHERE ParentId = :submissionId AND Name LIKE :prefix WITH USER_MODE];
                    if (!attsToDelete.isEmpty()) {
                        delete as user attsToDelete;
                    }
                }
            }

            ContentVersion cv = new ContentVersion();
            cv.Title = fileName;
            cv.PathOnClient = fileName;
            cv.VersionData = pdfBlob;
            cv.IsMajorVersion = true;
            insert as user cv;
            
            cv = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE];

            ContentDocumentLink subLink = new ContentDocumentLink();
            subLink.ContentDocumentId = cv.ContentDocumentId;
            subLink.LinkedEntityId    = contactId;
            subLink.ShareType         = 'V';
            subLink.Visibility        = 'AllUsers';
            insert as user subLink;

            Map<String, String> res = new Map<String, String>();
            res.put('attachmentId', cv.ContentDocumentId);
            res.put('fileName',     fileName);
            return res;
        } catch (Exception e) {
            throw new AuraHandledException('Resume PDF generation failed: ' + e.getMessage());
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 7c. Clean up intermediate Attachments on submission record.
    //     Called during final submit to remove generated intermediate files,
    //     keeping only the final selected files.
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static void cleanupIntermediateAttachments(Id submissionId, List<String> keepAttachmentIds) {
if (submissionId == null) return;

        Set<Id> keepIds = new Set<Id>();
        if (keepAttachmentIds != null) {
            for (String idStr : keepAttachmentIds) {
                if (String.isNotBlank(idStr)) {
                    try { keepIds.add((Id) idStr.trim()); } catch (Exception ex) { /* skip invalid */ }
                }
            }
        }

        List<Attachment> toDelete = [
            SELECT Id FROM Attachment
            WHERE ParentId = :submissionId
              AND Id NOT IN :keepIds WITH USER_MODE
        ];
        if (!toDelete.isEmpty()) {
            delete as user toDelete;
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Wrapper Classes
    // ─────────────────────────────────────────────────────────────────────────
    public class InitData {
        @AuraEnabled public Id candidateId;
        @AuraEnabled public Id jobApplicantId;
        @AuraEnabled public Id accountId;
        @AuraEnabled public Id jobApplicantAccountManagerId;
        @AuraEnabled public String jobApplicantAccountManagerName;
        @AuraEnabled public String jobApplicantAccountManagerEmail;
        @AuraEnabled public Id jobApplicantHiringManagerId;
        @AuraEnabled public String jobApplicantHiringManagerName;
        @AuraEnabled public String jobApplicantHiringManagerEmail;
        @AuraEnabled public Id jobApplicantClientRecruiterId;
        @AuraEnabled public String jobApplicantClientRecruiterName;
        @AuraEnabled public String jobApplicantClientRecruiterEmail;
        @AuraEnabled public String defaultAttachmentMode;
        @AuraEnabled public String protocolText;
        @AuraEnabled public String lastResumeTemplateId;
        @AuraEnabled public List<SubmissionStageWrapper> submissionStages;
        @AuraEnabled public Boolean hasExistingSubmission;
    }

    public class SubmissionStageWrapper {
        @AuraEnabled public String  stageKey;
        @AuraEnabled public String  label;
        @AuraEnabled public Integer stageIndex;
        @AuraEnabled public Boolean isRequired;
        @AuraEnabled public Boolean isActive;
        @AuraEnabled public String  iconName;
        @AuraEnabled public String  lwcComponentName;
        @AuraEnabled public String  submissionFieldApiName;
        @AuraEnabled public String  saveButtonLabel;
        @AuraEnabled public Integer documentCount;
        @AuraEnabled public String  flowApiName;
        @AuraEnabled public Boolean mergeReferences;
    }

    public class TemplateContext {
        @AuraEnabled public List<SubmissionStageWrapper> stages;
        @AuraEnabled public String defaultAttachmentMode;
    }

    public class StageConfigWrapper {
        @AuraEnabled public String  stageKey;
        @AuraEnabled public String  stageLabel;
        @AuraEnabled public String  iconName;
        @AuraEnabled public Integer stageOrder;
        @AuraEnabled public Boolean isDefaultRequired;
        @AuraEnabled public String  lwcComponentName;
        @AuraEnabled public String  submissionFieldApiName;
        @AuraEnabled public Boolean showCountControl;
        @AuraEnabled public String  saveButtonLabel;
        @AuraEnabled public String  flowApiName;
        @AuraEnabled public Boolean mergeReferences;
    }

    public class DocumentWrapper {
        @AuraEnabled public Id       contentDocumentId;
        @AuraEnabled public String   sourceType;
        @AuraEnabled public String   title;
        @AuraEnabled public String   extension;
        @AuraEnabled public Id       latestVersionId;
        @AuraEnabled public Integer  contentSize;
        @AuraEnabled public DateTime createdDate;
        @AuraEnabled public DateTime lastModifiedDate;
        @AuraEnabled public Id       linkedEntityId;
    }

    public class CandidateReferenceWrapper {
        @AuraEnabled public Id      referenceId;
        @AuraEnabled public Id      candidateId;
        @AuraEnabled public String  referenceFirstName;
        @AuraEnabled public String  referenceLastName;
        @AuraEnabled public String  referenceEmail;
        @AuraEnabled public String  lengthUnderSupervision;
        @AuraEnabled public Date    supervisionStartDate;
        @AuraEnabled public Date    supervisionEndDate;
        @AuraEnabled public Boolean underSupervisionCurrent;
        @AuraEnabled public String  candidatePositionTitle;
        @AuraEnabled public Date    positionStartDate;
        @AuraEnabled public Date    positionEndDate;
        @AuraEnabled public Boolean positionCurrent;
        @AuraEnabled public String  competenceRating;
        @AuraEnabled public String  strengths;
        @AuraEnabled public String  challenges;
        @AuraEnabled public String  wouldRehire;
        @AuraEnabled public String  notes;
        @AuraEnabled public String  generatedFileId;
    }

    public class ReferencePdfResult {
        @AuraEnabled public Id     referenceId;
        @AuraEnabled public Id     contentDocumentId;
        @AuraEnabled public String fileName;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Private helpers
    // ─────────────────────────────────────────────────────────────────────────
    private static Boolean toBoolean(Object rawValue) {
        if (rawValue == null)            return false;
        if (rawValue instanceof Boolean) return (Boolean) rawValue;
        return String.valueOf(rawValue).toLowerCase() == 'true';
    }

    private static String contentTypeToExtension(String ct) {
        if (String.isBlank(ct)) return '';
        ct = ct.toLowerCase();
        if (ct.contains('pdf'))                        return 'pdf';
        if (ct.contains('png'))                        return 'png';
        if (ct.contains('jpeg') || ct.contains('jpg')) return 'jpg';
        if (ct.contains('gif'))                        return 'gif';
        if (ct.contains('word')  || ct.contains('docx')) return 'docx';
        if (ct.contains('excel') || ct.contains('xlsx')) return 'xlsx';
        if (ct.contains('plain'))                      return 'txt';
        return '';
    }

    private static Id resolveCandidateId(Id candidateId, Id jobApplicantId) {
        if (candidateId != null)    return candidateId;
        String jaObjName = ResumeStudioConfig.getJobApplicantObjectName();
        if (jobApplicantId == null || !ResumeStudioConfig.isObjectAvailable(jaObjName)) return null;
        RSP_Field_Mapping__mdt m = RspLayoutController.getMapping();
        String configuredCandField = (m != null && String.isNotBlank(m.Job_Applicant_Candidate_Field__c)) ? m.Job_Applicant_Candidate_Field__c : 'Candidate__c';
        String jaCandField = ResumeStudioConfig.getSafeField(jaObjName, configuredCandField);
        if (jaCandField == null) jaCandField = configuredCandField;
        List<SObject> applicants = Database.query(
            'SELECT ' + String.escapeSingleQuotes(jaCandField) + ' FROM ' + String.escapeSingleQuotes(jaObjName) + ' WHERE Id = :jobApplicantId LIMIT 1',
            AccessLevel.USER_MODE
        );
        return applicants.isEmpty() ? null : (Id) applicants[0].get(jaCandField);
    }

    private static String sanitizeFileName(String raw) {
        if (String.isBlank(raw)) return '';
        String cleaned = raw.replaceAll('[^a-zA-Z0-9 _-]', '_').trim();
        while (cleaned.contains('__')) cleaned = cleaned.replace('__', '_');
        return cleaned;
    }

    @AuraEnabled
    public static List<Map<String, Object>> getConfidentialFields(Id candidateId, String stageKey) {
if (String.isBlank(stageKey)) stageKey = 'ConfidentialInfo';
        List<Map<String, Object>> result = new List<Map<String, Object>>();
        List<Candidate_Confidential_Field__mdt> mdtFields = [
            SELECT Field_Label__c, Contact_Field_API_Name__c, Order__c, Input_Type__c 
            FROM Candidate_Confidential_Field__mdt 
            WHERE Stage_Key__c = :stageKey
            WITH USER_MODE ORDER BY Order__c ASC
        ];
        
        Map<String, Schema.SObjectField> contactFieldMap = Schema.SObjectType.Contact.fields.getMap();
        Set<String> fieldApiNames = new Set<String>{'Id'};
        for (Candidate_Confidential_Field__mdt f : mdtFields) {
            if (String.isNotBlank(f.Contact_Field_API_Name__c)) {
                if (contactFieldMap.containsKey(f.Contact_Field_API_Name__c.toLowerCase())) {
                    fieldApiNames.add(f.Contact_Field_API_Name__c);
                }
            }
        }
        
        String confidentialQuery = 'SELECT ' + String.escapeSingleQuotes(String.join(new List<String>(fieldApiNames), ', ')) + ' FROM Contact WHERE Id = :candidateId LIMIT 1';
        Contact c = Database.query(confidentialQuery, AccessLevel.USER_MODE);
        
        for (Candidate_Confidential_Field__mdt f : mdtFields) {
            Map<String, Object> fieldDef = new Map<String, Object>();
            fieldDef.put('apiName', f.Contact_Field_API_Name__c);
            fieldDef.put('label', f.Field_Label__c);
            fieldDef.put('type', String.isNotBlank(f.Input_Type__c) ? f.Input_Type__c : 'text');
            
            if (String.isNotBlank(f.Contact_Field_API_Name__c) && contactFieldMap.containsKey(f.Contact_Field_API_Name__c.toLowerCase())) {
                fieldDef.put('value', c.get(f.Contact_Field_API_Name__c));
                
                if (f.Input_Type__c != null && (f.Input_Type__c.equalsIgnoreCase('Picklist') || f.Input_Type__c.equalsIgnoreCase('Multipicklist'))) {
                    Schema.DescribeFieldResult fieldDescribe = contactFieldMap.get(f.Contact_Field_API_Name__c.toLowerCase()).getDescribe();
                    List<Map<String, String>> picklistOptions = new List<Map<String, String>>();
                    for (Schema.PicklistEntry pe : fieldDescribe.getPicklistValues()) {
                        if (pe.isActive()) {
                            picklistOptions.add(new Map<String, String>{'label' => pe.getLabel(), 'value' => pe.getValue()});
                        }
                    }
                    fieldDef.put('picklistOptions', picklistOptions);
                }
            } else {
                fieldDef.put('value', null);
            }
            result.add(fieldDef);
        }
        return result;
    }

    @AuraEnabled
    public static void saveConfidentialInfo(Id candidateId, Map<String, Object> fieldValues) {
Contact c = new Contact(Id = candidateId);
        Map<String, Schema.SObjectField> contactFieldMap = Schema.SObjectType.Contact.fields.getMap();
        for (String fieldName : fieldValues.keySet()) {
            if (contactFieldMap.containsKey(fieldName.toLowerCase())) {
                Object val = fieldValues.get(fieldName);
                Schema.DisplayType dt = contactFieldMap.get(fieldName.toLowerCase()).getDescribe().getType();
                if (dt == Schema.DisplayType.DATE && val != null) {
                    try { c.put(fieldName, Date.valueOf(String.valueOf(val))); } catch(Exception e) {}
                } else if (dt == Schema.DisplayType.DATETIME && val != null) {
                    try { c.put(fieldName, Datetime.valueOf(String.valueOf(val))); } catch(Exception e) {}
                } else {
                    c.put(fieldName, val);
                }
            }
        }
        update as user c;
    }

    @AuraEnabled
    public static Map<String, Id> generateConfidentialInfoPdf(Id candidateId, Id submissionId, String stageKey, String oldDocId) {
if (String.isBlank(stageKey)) stageKey = 'ConfidentialInfo';
        PageReference pdfPage = Page.ConfidentialInfoPdf;
        pdfPage.getParameters().put('candidateId', candidateId);
        pdfPage.getParameters().put('stageKey', stageKey);
        
        Blob pdfBlob;
        if (Test.isRunningTest()) {
            pdfBlob = Blob.valueOf('Test');
        } else {
            pdfBlob = pdfPage.getContentAsPDF();
        }
        
        String pdfName = stageKey + '.pdf';
        
        if (String.isNotBlank(oldDocId)) {
            List<ContentDocument> docsToDelete = [SELECT Id FROM ContentDocument WHERE Id = :oldDocId WITH USER_MODE LIMIT 1];
            if (!docsToDelete.isEmpty()) {
                delete as user docsToDelete;
            }
            if (submissionId != null) {
                String prefix = 'InlinePreview_' + oldDocId + '%';
                List<Attachment> attsToDelete = [SELECT Id FROM Attachment WHERE ParentId = :submissionId AND Name LIKE :prefix WITH USER_MODE];
                if (!attsToDelete.isEmpty()) {
                    delete as user attsToDelete;
                }
            }
        }
        
        ContentVersion cv = new ContentVersion();
        cv.Title = pdfName;
        cv.PathOnClient = pdfName;
        cv.VersionData = pdfBlob;
        cv.IsMajorVersion = true;
        insert as user cv;
        
        cv = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE];
        
        List<ContentDocumentLink> links = new List<ContentDocumentLink>();
        
        if (submissionId != null) {
            ContentDocumentLink subLink = new ContentDocumentLink();
            subLink.ContentDocumentId = cv.ContentDocumentId;
            subLink.LinkedEntityId    = submissionId;
            subLink.ShareType         = 'V';
            subLink.Visibility        = 'AllUsers';
            links.add(subLink);
        }
        
        if (!links.isEmpty()) {
            insert as user links;
        }
        
        Map<String, Id> res = new Map<String, Id>();
        res.put('contentDocumentId', cv.ContentDocumentId);
        return res;
    }

    @AuraEnabled
    public static void removeSubmissionDocument(Id submissionId, Id documentId) {
if (submissionId == null || documentId == null) return;
        try {
            String prefix = ((String) documentId).substring(0, 3);
            if (prefix == '00P') {
                List<Attachment> atts = [SELECT Id FROM Attachment WHERE Id = :documentId AND ParentId = :submissionId WITH USER_MODE];
                if (!atts.isEmpty()) delete as user atts;
            } else if (prefix == '069') {
                List<ContentDocumentLink> cdls = [SELECT Id FROM ContentDocumentLink WHERE ContentDocumentId = :documentId AND LinkedEntityId = :submissionId WITH USER_MODE];
                if (!cdls.isEmpty()) delete as user cdls;
            }
        } catch (Exception e) {
            throw new AuraHandledException('Failed to remove attachment: ' + e.getMessage());
        }
    }


    // ─────────────────────────────────────────────────────────────────────────
    // Start Over — Delete the current draft submission and create a fresh blank
    // one. The caller preserves the Resume document selection on the client side.
    // ─────────────────────────────────────────────────────────────────────────
    @AuraEnabled
    public static Id startOverSubmission(Id oldSubmissionId, Id candidateId, Id jobApplicantId, Id accountId) {
if (candidateId == null) {
            throw new AuraHandledException('Candidate ID is required to start over.');
        }

        // 1. Delete the old submission record if it exists
        if (oldSubmissionId != null) {
            try {
                delete as user new Candidate_Submission__c(Id = oldSubmissionId);
            } catch (Exception e) {
                System.debug('[StartOver] Could not delete old submission: ' + e.getMessage());
            }
        }

        // 2. Create a fresh blank draft
        Candidate_Submission__c newSub = new Candidate_Submission__c();
        Map<String, Schema.RecordTypeInfo> rtMap = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName();
        if (rtMap.containsKey('Submission')) {
            newSub.RecordTypeId = rtMap.get('Submission').getRecordTypeId();
        }
        newSub.Candidate__c = candidateId;
        if (accountId != null) {
            newSub.Account__c = accountId;
        }

        // Map Job Applicant lookup dynamically (configurable field name)
        if (jobApplicantId != null) {
            String rawJaLookup = ResumeStudioConfig.getJobApplicantLookupName();
            String subObjName  = String.valueOf(Candidate_Submission__c.SObjectType);
            String jaLookup    = ResumeStudioConfig.getSafeField(subObjName, rawJaLookup);
            if (jaLookup == null) jaLookup = rawJaLookup;
            Boolean hasJaFld = jaLookup != null &&
                Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey(jaLookup.toLowerCase());
            if (hasJaFld) {
                newSub.put(jaLookup, jobApplicantId);
            }
        }

        if (Schema.sObjectType.Candidate_Submission__c.isCreateable() && Schema.sObjectType.Contact.isAccessible()) {
            insert as user newSub;
        } else {
            throw new AuraHandledException('You do not have permission to create submissions.');
        }

        // 3. Return the new submission Id so the LWC can update its state
        return newSub.Id;
    }

    @AuraEnabled
    public static Boolean checkExistingSubmission(Id jobApplicantId) {
        if (jobApplicantId == null) return false;
        try {
            InitData data = getInitialDataWithJobApplicant(jobApplicantId, null, null);
            if (data == null || data.candidateId == null) return false;
            Id candidateId = data.candidateId;

            String subObjName = String.valueOf(Candidate_Submission__c.SObjectType);
            String rawCandLookupName = 'Candidate__c';
            String candLookupName = ResumeStudioConfig.getSafeField(subObjName, rawCandLookupName);
            if (candLookupName == null) candLookupName = rawCandLookupName;

            String candCountQuery = 'SELECT Count() FROM Candidate_Submission__c WHERE ' + String.escapeSingleQuotes(candLookupName) + ' = :candidateId AND Approval_Status__c != null AND Approval_Status__c != \'Draft\' LIMIT 1';
            Integer existingCount = Database.countQuery(candCountQuery, AccessLevel.USER_MODE);
            return (existingCount > 0);
        } catch (Exception e) {
            System.debug('Failed to check existing submissions: ' + e.getMessage());
            return false;
        }
    }

    @AuraEnabled
    public static Id performQuickSubmission(Id jobApplicantId) {
// 1. Get initial data
        InitData initData = getInitialDataWithJobApplicant(jobApplicantId, null, null);
        
        // 2. Query Candidate Documents
        List<DocumentWrapper> candidateDocs = getCandidateDocuments(initData.candidateId, null, null);
        
        // 3. Map stages to latest matching documents
        Map<String, Object> selectedDocs = new Map<String, Object>();
        Map<String, Object> stageStatus = new Map<String, Object>();
        
        if (initData.submissionStages != null) {
            for (SubmissionStageWrapper stage : initData.submissionStages) {
                if (stage.stageKey == 'Review') continue;
                
                String stageLabel = stage.label != null ? stage.label : stage.stageKey;
                if (stageLabel.endsWithIgnoreCase('__c')) {
                    stageLabel = stageLabel.substring(0, stageLabel.length() - 3);
                }
                String normalizedStageLabel = stageLabel.toLowerCase().replaceAll('[^a-z0-9]', '');
                
                for (DocumentWrapper doc : candidateDocs) {
                    String title = doc.title != null ? doc.title.toLowerCase() : '';
                    String normalizedTitle = title.replaceAll('[^a-z0-9]', '');
                    
                    if (normalizedTitle.contains(normalizedStageLabel) || (stage.stageKey == 'Resume' && normalizedTitle.contains('resume'))) {
                        selectedDocs.put(stage.stageKey, doc.contentDocumentId);
                        String statusKey = stage.submissionFieldApiName != null ? stage.submissionFieldApiName : (stage.stageKey.endsWith('__c') ? stage.stageKey : stage.stageKey + '__c');
                        
                        if (stage.stageKey.contains('References')) {
                            stageStatus.put(statusKey, 'Completed');
                        } else {
                            stageStatus.put(statusKey, true);
                        }
                        break;
                    }
                }
            }
        }
        
        // 4. Create Draft Submission
        Map<String, Object> draft = getOrCreateDraftSubmission(initData.candidateId, initData.jobApplicantId, initData.accountId, null);
        Id submissionId = (Id) draft.get('submissionId');
        String docJson = (String) draft.get('documentSelectionJson');
        
        // 5. Update Draft JSON
        Map<String, Object> stateMap = new Map<String, Object>();
        if (String.isNotBlank(docJson)) {
            try {
                stateMap = (Map<String, Object>) JSON.deserializeUntyped(docJson);
            } catch (Exception e) {}
        }
        
        Map<String, Object> existingDocs = stateMap.containsKey('documents') ? (Map<String, Object>) stateMap.get('documents') : new Map<String, Object>();
        existingDocs.putAll(selectedDocs);
        
        Map<String, Object> existingStatus = stateMap.containsKey('stageStatus') ? (Map<String, Object>) stateMap.get('stageStatus') : new Map<String, Object>();
        existingStatus.putAll(stageStatus);
        
        stateMap.put('documents', existingDocs);
        stateMap.put('stageStatus', existingStatus);
        stateMap.put('lastFilledStage', 'Review');
        
        // Save the draft state and the 'Draft' status (so the Review UI renders correctly) in one update
        Candidate_Submission__c draftUpdate = new Candidate_Submission__c(
            Id = submissionId,
            Document_Selection_JSON__c = JSON.serialize(stateMap),
            Approval_Status__c = 'Draft'
        );
        if (stateMap.get('isCombineEnabled') instanceof Boolean) {
            draftUpdate.Default_Attachment_Mode__c = (Boolean) stateMap.get('isCombineEnabled') ? 'Merge' : 'Separate';
        }
        update as user draftUpdate;
        
        return submissionId;
    }
}

