public with sharing class CandidateSubmissionTriggerHandler {

    public static void handleBeforeUpdate(List<Candidate_Submission__c> newList, Map<Id, Candidate_Submission__c> oldMap) {
        Map<String, Schema.RecordTypeInfo> rtMap = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName();
        Id templateRtId = rtMap.containsKey('Submission_Template') ? rtMap.get('Submission_Template').getRecordTypeId() : null;

        for (Candidate_Submission__c sub : newList) {
            if (templateRtId != null && sub.RecordTypeId == templateRtId) {
                Candidate_Submission__c oldSub = oldMap != null ? oldMap.get(sub.Id) : null;
                // Only update Name if Template_Name__c changed
                if (oldSub == null || sub.Template_Name__c != oldSub.Template_Name__c) {
                    String tName = String.isNotBlank(sub.Template_Name__c) ? sub.Template_Name__c : 'Untitled Template';
                    sub.Name = tName.left(80);
                    if (String.isBlank(sub.Template_Name__c)) sub.Template_Name__c = tName;
                }
            }
        }
    }

    public static void handleBeforeInsert(List<Candidate_Submission__c> newList) {
        // Load field mapping to get the configured Job Applicant object / fields
        RSP_Field_Mapping__mdt m = RspLayoutController.getMapping();
        String jaObjName  = String.isNotBlank(m.Job_Applicant_Object__c)        ? m.Job_Applicant_Object__c        : null;
        String jaCandFld  = String.isNotBlank(m.Job_Applicant_Candidate_Field__c)? m.Job_Applicant_Candidate_Field__c: 'Candidate__c';
        Boolean jaExists  = String.isNotBlank(jaObjName) && Schema.getGlobalDescribe().containsKey(jaObjName);

        Set<Id> contactIds   = new Set<Id>();
        Set<Id> applicantIds = new Set<Id>();

        // 1. Collect related IDs
        for (Candidate_Submission__c sub : newList) {
            if (sub.Candidate__c != null) contactIds.add(sub.Candidate__c);
            // Only collect applicant IDs if the field exists on Candidate_Submission__c
            // and the Job Applicant object exists in this org
            if (jaExists) {
                String rawJaLookupName = ResumeStudioConfig.getJobApplicantLookupName();
                String subObjName = String.valueOf(Candidate_Submission__c.SObjectType);
                String jaLookupName = ResumeStudioConfig.getSafeField(subObjName, rawJaLookupName);
                if (jaLookupName == null) jaLookupName = rawJaLookupName;

                Schema.SObjectField jaFld = Schema.SObjectType.Candidate_Submission__c.fields.getMap().get(jaLookupName.toLowerCase());
                if (jaFld != null) {
                    Object jaId = sub.get(jaLookupName);
                    if (jaId != null) applicantIds.add((Id) jaId);
                }
            }
        }

        // 2. Query for contact names
        Map<Id, String> contactNameMap = new Map<Id, String>();
        for (Contact c : [SELECT Id, Name FROM Contact WHERE Id IN :contactIds WITH USER_MODE]) {
            contactNameMap.put(c.Id, c.Name);
        }

        // 3. Query Job Applicant names dynamically (if object exists)
        Map<Id, String> applicantJobNameMap = new Map<Id, String>();
        if (jaExists && !applicantIds.isEmpty()) {
            try {
                // Check if Job__r.Name traversal is available
                // Object name comes from the schema describe (validated above), never from raw config text
                Schema.DescribeSObjectResult jaDescribe = Schema.getGlobalDescribe().get(jaObjName).getDescribe();
                Map<String, Schema.SObjectField> jaFields = jaDescribe.fields.getMap();
                Boolean hasJobLookup = jaFields.containsKey('job__c');
                String selectClause = hasJobLookup ? 'Id, Job__r.Name' : 'Id';
                String query = 'SELECT ' + selectClause + ' FROM ' + jaDescribe.getName() + ' WHERE Id IN :applicantIds';
                for (SObject ja : Database.queryWithBinds(query, new Map<String, Object>{ 'applicantIds' => applicantIds }, AccessLevel.USER_MODE)) {
                    String jobName = '';
                    if (hasJobLookup) {
                        try { SObject jobRel = ja.getSObject('Job__r'); if (jobRel != null) jobName = (String) jobRel.get('Name'); } catch (Exception ex) {}
                    }
                    applicantJobNameMap.put((Id) ja.get('Id'), jobName);
                }
            } catch (Exception ex) {
                System.debug('[CandidateSubmissionTriggerHandler] Dynamic JA query failed: ' + ex.getMessage());
            }
        }

        // 4. Get Record Type IDs
        Map<String, Schema.RecordTypeInfo> rtMap = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName();
        Id templateRtId = rtMap.containsKey('Submission_Template') ? rtMap.get('Submission_Template').getRecordTypeId() : null;
        Id quickSubRtId = rtMap.containsKey('Quick_Submission')    ? rtMap.get('Quick_Submission').getRecordTypeId()    : null;

        // 5. Set Names
        for (Candidate_Submission__c sub : newList) {
            if (templateRtId != null && sub.RecordTypeId == templateRtId) {
                String tName = String.isNotBlank(sub.Template_Name__c) ? sub.Template_Name__c : 'Untitled Template';
                sub.Name = tName.left(80);
                if (String.isBlank(sub.Template_Name__c)) sub.Template_Name__c = tName;

            } else if (quickSubRtId != null && sub.RecordTypeId == quickSubRtId) {
                String candidateName = contactNameMap.containsKey(sub.Candidate__c) ? contactNameMap.get(sub.Candidate__c) : 'Candidate';
                sub.Name = (candidateName + ' - Quick Submission').left(80);

            } else {
                String candidateName = contactNameMap.containsKey(sub.Candidate__c) ? contactNameMap.get(sub.Candidate__c) : 'Candidate';
                String jobName = '';
                if (jaExists) {
                    try {
                        String rawJaLookupName = ResumeStudioConfig.getJobApplicantLookupName();
                        String subObjName = String.valueOf(Candidate_Submission__c.SObjectType);
                        String jaLookupName = ResumeStudioConfig.getSafeField(subObjName, rawJaLookupName);
                        if (jaLookupName == null) jaLookupName = rawJaLookupName;

                        Id jaId = (Id) sub.get(jaLookupName);
                        if (jaId != null && applicantJobNameMap.containsKey(jaId)) {
                            jobName = applicantJobNameMap.get(jaId);
                        }
                    } catch (Exception ex) {}
                }
                String finalName = candidateName + (String.isNotBlank(jobName) ? ' - ' + jobName : ' - Submission');
                sub.Name = finalName.left(80);
            }
        }
    }
}