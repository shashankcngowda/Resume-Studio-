public with sharing class AccountSubmissionTemplateController {

    @AuraEnabled(cacheable=true)
    public static Map<String, String> getJobTypeMappings() {
        return new Map<String, String>{
            'permanent' => String.join(ResumeStudioConfig.getPermanentJobTypes(), ', '),
            'temporary' => String.join(ResumeStudioConfig.getTemporaryJobTypes(), ', ')
        };
    }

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

    // ── Updated: now returns both Permanent + Temporary template data ──
    public class AccountTemplateResult {
        // Permanent template
        @AuraEnabled public List<StageWrapper> permanentStages;
        @AuraEnabled public String             permanentTemplateName;
        @AuraEnabled public String             permanentTemplateRecordId;
        @AuraEnabled public Boolean            permanentIsInherited;
        @AuraEnabled public String             permanentInheritedFromName;
        @AuraEnabled public String             permanentInheritedFromId;
        @AuraEnabled public String             permanentDefaultAttachmentMode;
        @AuraEnabled public Boolean            permanentHasParentTemplate;
        // Temporary template
        @AuraEnabled public List<StageWrapper> temporaryStages;
        @AuraEnabled public String             temporaryTemplateName;
        @AuraEnabled public String             temporaryTemplateRecordId;
        @AuraEnabled public Boolean            temporaryIsInherited;
        @AuraEnabled public String             temporaryInheritedFromName;
        @AuraEnabled public String             temporaryInheritedFromId;
        @AuraEnabled public String             temporaryDefaultAttachmentMode;
        @AuraEnabled public Boolean            temporaryHasParentTemplate;
    }

    // ── Updated: now returns both Permanent + Temporary template data ──
    public class BulkTemplateDetail {
        @AuraEnabled public List<StageWrapper> permanentStages;
        @AuraEnabled public String             permanentTemplateName;
        @AuraEnabled public String             permanentTemplateRecordId;
        @AuraEnabled public String             permanentDefaultAttachmentMode;
        @AuraEnabled public List<StageWrapper> temporaryStages;
        @AuraEnabled public String             temporaryTemplateName;
        @AuraEnabled public String             temporaryTemplateRecordId;
        @AuraEnabled public String             temporaryDefaultAttachmentMode;
    }

    private static Id submissionTemplateRtId() {
        Map<String, Schema.RecordTypeInfo> rtInfos = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName();
        if (rtInfos.containsKey('Submission_Template')) {
            return rtInfos.get('Submission_Template').getRecordTypeId();
        }
        return null;
    }

    // ── 1. Palette configs ───────────────────────────────────────────────────
    @AuraEnabled(cacheable=true)
    public static List<ConfigWrapper> getAllStageConfigs() {
        List<ConfigWrapper> results = new List<ConfigWrapper>();
        for (Candidate_Stage_Config__mdt c : [
            SELECT DeveloperName, Stage_Label__c, Icon_Name__c, Is_Default_Required__c, Show_Count_Control__c
            FROM   Candidate_Stage_Config__mdt
            WITH   USER_MODE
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

    // ── 2. Get account template — returns BOTH Permanent and Temporary ────────
    @AuraEnabled(cacheable=false)
    public static AccountTemplateResult getAccountTemplate(Id accountId) {
        AccountTemplateResult result = new AccountTemplateResult();
        result.permanentStages            = new List<StageWrapper>();
        result.permanentTemplateName      = '';
        result.permanentTemplateRecordId  = null;
        result.permanentIsInherited       = false;
        result.permanentInheritedFromName = null;
        result.permanentInheritedFromId   = null;
        result.permanentHasParentTemplate = false;
        result.temporaryStages            = new List<StageWrapper>();
        result.temporaryTemplateName      = '';
        result.temporaryTemplateRecordId  = null;
        result.temporaryIsInherited       = false;
        result.temporaryInheritedFromName = null;
        result.temporaryInheritedFromId   = null;
        result.temporaryHasParentTemplate = false;

        if (accountId == null) throw new AuraHandledException('Account ID is required.');

        List<Account> accounts = [
            SELECT Submission_Template__c,
                   Temporary_Submission_Template__c,
                   ParentId, Parent.Name,
                   Parent.Submission_Template__c,
                   Parent.Temporary_Submission_Template__c,
                   Parent.ParentId,
                   Parent.Parent.Name,
                   Parent.Parent.Submission_Template__c,
                   Parent.Parent.Temporary_Submission_Template__c
            FROM   Account
            WHERE  Id = :accountId
            WITH   USER_MODE
            LIMIT 1
        ];
        if (accounts.isEmpty()) return result;
        Account acct = accounts[0];

        // ── Resolve PERMANENT template ────────────────────────────────────────
        result = resolvePermanentTemplate(acct, result);
        result.permanentHasParentTemplate = (acct.ParentId != null && acct.Parent.Submission_Template__c != null) || 
                                            (acct.ParentId != null && acct.Parent.ParentId != null && acct.Parent.Parent.Submission_Template__c != null);

        // ── Resolve TEMPORARY template ────────────────────────────────────────
        result = resolveTemporaryTemplate(acct, accountId, result);
        result.temporaryHasParentTemplate = (acct.ParentId != null && (acct.Parent.Temporary_Submission_Template__c != null || acct.Parent.Submission_Template__c != null)) || 
                                            (acct.ParentId != null && acct.Parent.ParentId != null && (acct.Parent.Parent.Temporary_Submission_Template__c != null || acct.Parent.Parent.Submission_Template__c != null));

        return result;
    }

    private static AccountTemplateResult resolvePermanentTemplate(Account acct, AccountTemplateResult result) {
        // Own permanent via lookup
        if (acct.Submission_Template__c != null) {
            Candidate_Submission__c own = queryTemplateById(acct.Submission_Template__c);
            if (own != null) {
                Boolean isInherited = acct.ParentId != null &&
                    acct.Parent.Submission_Template__c != null &&
                    acct.Submission_Template__c == acct.Parent.Submission_Template__c;
                result.permanentIsInherited       = isInherited;
                result.permanentInheritedFromId   = isInherited ? acct.ParentId : null;
                result.permanentInheritedFromName = isInherited ? acct.Parent.Name : null;
                result.permanentTemplateRecordId  = own.Id;
                result.permanentTemplateName      = own.Template_Name__c != null ? own.Template_Name__c : '';
                result.permanentDefaultAttachmentMode = own.Default_Attachment_Mode__c;
                result.permanentStages            = parseStages(own.Stage_Config_JSON__c);
                return result;
            }
        }
        // Own permanent legacy fallback (Account__c)
        Candidate_Submission__c ownLegacy = queryTemplateByAccount(acct.Id, 'Permanent');
        if (ownLegacy != null) {
            result.permanentTemplateRecordId = ownLegacy.Id;
            result.permanentTemplateName     = ownLegacy.Template_Name__c != null ? ownLegacy.Template_Name__c : '';
            result.permanentDefaultAttachmentMode = ownLegacy.Default_Attachment_Mode__c;
            result.permanentStages           = parseStages(ownLegacy.Stage_Config_JSON__c);
            return result;
        }
        // Parent via lookup
        if (acct.ParentId != null && acct.Parent.Submission_Template__c != null) {
            Candidate_Submission__c pt = queryTemplateById(acct.Parent.Submission_Template__c);
            if (pt != null) {
                result.permanentIsInherited       = true;
                result.permanentInheritedFromId   = acct.ParentId;
                result.permanentInheritedFromName = acct.Parent.Name;
                result.permanentTemplateRecordId  = pt.Id;
                result.permanentTemplateName      = pt.Template_Name__c != null ? pt.Template_Name__c : '';
                result.permanentDefaultAttachmentMode = pt.Default_Attachment_Mode__c;
                result.permanentStages            = parseStages(pt.Stage_Config_JSON__c);
                return result;
            }
        }
        // Grandparent via lookup
        if (acct.ParentId != null && acct.Parent.ParentId != null &&
            acct.Parent.Parent.Submission_Template__c != null) {
            Candidate_Submission__c gt = queryTemplateById(acct.Parent.Parent.Submission_Template__c);
            if (gt != null) {
                result.permanentIsInherited       = true;
                result.permanentInheritedFromId   = acct.Parent.ParentId;
                result.permanentInheritedFromName = acct.Parent.Parent.Name;
                result.permanentTemplateRecordId  = gt.Id;
                result.permanentTemplateName      = gt.Template_Name__c != null ? gt.Template_Name__c : '';
                result.permanentDefaultAttachmentMode = gt.Default_Attachment_Mode__c;
                result.permanentStages            = parseStages(gt.Stage_Config_JSON__c);
                return result;
            }
        }
        return result;
    }

    private static AccountTemplateResult resolveTemporaryTemplate(Account acct, Id accountId, AccountTemplateResult result) {
        // Own temporary via lookup
        if (acct.Temporary_Submission_Template__c != null) {
            Candidate_Submission__c own = queryTemplateById(acct.Temporary_Submission_Template__c);
            if (own != null) {
                Boolean isInherited = acct.ParentId != null &&
                    acct.Parent.Temporary_Submission_Template__c != null &&
                    acct.Temporary_Submission_Template__c == acct.Parent.Temporary_Submission_Template__c;
                result.temporaryIsInherited       = isInherited;
                result.temporaryInheritedFromId   = isInherited ? acct.ParentId : null;
                result.temporaryInheritedFromName = isInherited ? acct.Parent.Name : null;
                result.temporaryTemplateRecordId  = own.Id;
                result.temporaryTemplateName      = own.Template_Name__c != null ? own.Template_Name__c : '';
                result.temporaryDefaultAttachmentMode = own.Default_Attachment_Mode__c;
                result.temporaryStages            = parseStages(own.Stage_Config_JSON__c);
                return result;
            }
        }
        // Own temporary legacy (Template_Type__c = 'Temporary' on Account__c-based records)
        Candidate_Submission__c ownLegacy = queryTemplateByAccount(accountId, 'Temporary');
        if (ownLegacy != null) {
            result.temporaryTemplateRecordId = ownLegacy.Id;
            result.temporaryTemplateName     = ownLegacy.Template_Name__c != null ? ownLegacy.Template_Name__c : '';
            result.temporaryDefaultAttachmentMode = ownLegacy.Default_Attachment_Mode__c;
            result.temporaryStages           = parseStages(ownLegacy.Stage_Config_JSON__c);
            return result;
        }
        // Parent via lookup
        if (acct.ParentId != null && acct.Parent.Temporary_Submission_Template__c != null) {
            Candidate_Submission__c pt = queryTemplateById(acct.Parent.Temporary_Submission_Template__c);
            if (pt != null) {
                result.temporaryIsInherited       = true;
                result.temporaryInheritedFromId   = acct.ParentId;
                result.temporaryInheritedFromName = acct.Parent.Name;
                result.temporaryTemplateRecordId  = pt.Id;
                result.temporaryTemplateName      = pt.Template_Name__c != null ? pt.Template_Name__c : '';
                result.temporaryDefaultAttachmentMode = pt.Default_Attachment_Mode__c;
                result.temporaryStages            = parseStages(pt.Stage_Config_JSON__c);
                return result;
            }
        }
        // Grandparent via lookup
        if (acct.ParentId != null && acct.Parent.ParentId != null &&
            acct.Parent.Parent.Temporary_Submission_Template__c != null) {
            Candidate_Submission__c gt = queryTemplateById(acct.Parent.Parent.Temporary_Submission_Template__c);
            if (gt != null) {
                result.temporaryIsInherited       = true;
                result.temporaryInheritedFromId   = acct.Parent.ParentId;
                result.temporaryInheritedFromName = acct.Parent.Parent.Name;
                result.temporaryTemplateRecordId  = gt.Id;
                result.temporaryTemplateName      = gt.Template_Name__c != null ? gt.Template_Name__c : '';
                result.temporaryDefaultAttachmentMode = gt.Default_Attachment_Mode__c;
                result.temporaryStages            = parseStages(gt.Stage_Config_JSON__c);
                return result;
            }
        }
        return result;
    }

    // ── 3. Save account template (Permanent or Temporary) ────────────────────
    @AuraEnabled
    public static void saveAccountTemplate(Id accountId, String stagesJson, String templateName, String templateType, String defaultAttachmentMode) {
        if (accountId == null)          throw new AuraHandledException('Account ID is required.');
        if (String.isBlank(stagesJson)) throw new AuraHandledException('Stage config is required.');
        if (String.isBlank(templateName)) throw new AuraHandledException('Template Name is required. Please enter a name before saving.');
        if (String.isBlank(templateType)) templateType = 'Permanent';

        String cleanJson = decodeHtml(stagesJson);
        String trimmedName = templateName.trim();

        try {
            Account acct = [
                SELECT Submission_Template__c, Temporary_Submission_Template__c, ParentId
                FROM   Account
                WHERE  Id = :accountId
                WITH   USER_MODE
                LIMIT 1
            ];

            Boolean isPermanent = (templateType == 'Permanent');
            Id existingLookupId = isPermanent ? acct.Submission_Template__c : acct.Temporary_Submission_Template__c;

            Candidate_Submission__c record = null;

            // Use existing record from lookup if it belongs to this account
            if (existingLookupId != null) {
                List<Candidate_Submission__c> existing = [
                    SELECT Id, Account__c FROM Candidate_Submission__c
                    WHERE Id = :existingLookupId
                      AND RecordType.DeveloperName = 'Submission_Template'
                    WITH USER_MODE
                    LIMIT 1
                ];
                if (!existing.isEmpty() && existing[0].Account__c == accountId) {
                    record = existing[0];
                }
            }

            // (Legacy fallback removed since Template_Type__c was deleted, and the old fallback incorrectly grabbed the wrong templates.)

            // Name uniqueness validation
            Id recordId = record != null ? record.Id : null;
            List<Candidate_Submission__c> duplicateTemplates = [
                SELECT Id 
                FROM Candidate_Submission__c 
                WHERE Template_Name__c = :trimmedName 
                  AND RecordType.DeveloperName = 'Submission_Template'
                  AND Id != :recordId
                WITH USER_MODE
                LIMIT 1
            ];

            if (!duplicateTemplates.isEmpty()) {
                throw new AuraHandledException('This template with same name already exists. Please provide a different name.');
            }

            // Create new if none found
            if (record == null) {
                record = new Candidate_Submission__c(
                    RecordTypeId = submissionTemplateRtId(),
                    Account__c   = accountId
                );
            }

            record.Stage_Config_JSON__c = cleanJson;
            record.Template_Name__c     = trimmedName;
            record.Name                 = trimmedName.length() > 80 ? trimmedName.substring(0, 80) : trimmedName;
            record.Apply_To_Jobs__c     = true;
            if (String.isNotBlank(defaultAttachmentMode)) {
                record.Default_Attachment_Mode__c = defaultAttachmentMode;
            }

            // Set Template_Type__c if field exists
            Boolean hasTmplTypeFld = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('template_type__c');
            if (hasTmplTypeFld) {
                record.put('Template_Type__c', templateType);
            }

            upsert as user record;

            // Update the correct lookup on the Account
            Account toUpdate = new Account(Id = accountId);
            if (isPermanent) {
                toUpdate.Submission_Template__c = record.Id;
            } else {
                toUpdate.Temporary_Submission_Template__c = record.Id;
            }
            update as user toUpdate;

            // Propagate to child accounts where that specific lookup is null
            if (isPermanent) {
                List<Account> children = [SELECT Id FROM Account WHERE ParentId = :accountId AND Submission_Template__c = null WITH USER_MODE];
                if (!children.isEmpty()) {
                    for (Account child : children) child.Submission_Template__c = record.Id;
                    update as user children;
                }
            } else {
                List<Account> children = [SELECT Id FROM Account WHERE ParentId = :accountId AND Temporary_Submission_Template__c = null WITH USER_MODE];
                if (!children.isEmpty()) {
                    for (Account child : children) child.Temporary_Submission_Template__c = record.Id;
                    update as user children;
                }
            }

        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Save failed: ' + e.getMessage());
        }
    }

    // ── 4. Remove override (null out the specified type lookup and delete records) ───────────────
    @AuraEnabled
    public static void deleteAccountTemplate(Id accountId, String templateType) {
        if (accountId == null) throw new AuraHandledException('Account ID is required.');
        if (String.isBlank(templateType)) templateType = 'Permanent';

        // 1. Fetch current lookup to find the record ID
        Account toUpdate = [SELECT Submission_Template__c, Temporary_Submission_Template__c FROM Account WHERE Id = :accountId WITH USER_MODE LIMIT 1];
        Id templateIdToRemove = (templateType == 'Permanent') ? toUpdate.Submission_Template__c : toUpdate.Temporary_Submission_Template__c;
        Id templateIdToKeep   = (templateType == 'Permanent') ? toUpdate.Temporary_Submission_Template__c : toUpdate.Submission_Template__c;

        // 2. Clear the lookup
        if (templateType == 'Permanent') {
            toUpdate.Submission_Template__c = null;
        } else {
            toUpdate.Temporary_Submission_Template__c = null;
        }
        update as user toUpdate;

        // 3. Delete the actual template record if it belongs strictly to this account
        if (templateIdToRemove != null && templateIdToRemove != templateIdToKeep) {
            List<Candidate_Submission__c> tmpl = [SELECT Id FROM Candidate_Submission__c WHERE Id = :templateIdToRemove AND Account__c = :accountId WITH USER_MODE LIMIT 1];
            if (!tmpl.isEmpty()) {
                delete as user tmpl;
            }
        }

        // 4. Delete any legacy template records for this account so they don't pop up as fallbacks
        Boolean hasTmplTypFld = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('template_type__c');
        Boolean hasJobFld = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('job__c');
        
        String query = 'SELECT Id FROM Candidate_Submission__c WHERE Account__c = :accountId AND RecordType.DeveloperName = \'Submission_Template\'';
        if (hasJobFld) query += ' AND Job__c = null';
        
        if (templateIdToKeep != null) {
            query += ' AND Id != :templateIdToKeep';
        }
        
        if (hasTmplTypFld) {
            if (templateType == 'Permanent') {
                query += ' AND (Template_Type__c = \'Permanent\' OR Template_Type__c = null)';
            } else {
                query += ' AND Template_Type__c = \'Temporary\'';
            }
        } else if (templateType == 'Temporary') {
            // Cannot distinguish without field
            return;
        }
        
        List<Candidate_Submission__c> legacyTemplates = Database.query(query, AccessLevel.USER_MODE);
        if (!legacyTemplates.isEmpty()) {
            delete as user legacyTemplates;
        }
    }

    // ── 5. Bulk: get templates for multiple accounts (both types) ─────────────
    @AuraEnabled(cacheable=false)
    public static Map<String, BulkTemplateDetail> getBulkAccountTemplateDetails(List<Id> accountIds) {
        if (accountIds == null || accountIds.isEmpty()) throw new AuraHandledException('Account IDs are required.');

        // Collect both lookup Ids for each account
        Map<Id, Id> permTemplateIdByAccount = new Map<Id, Id>();
        Map<Id, Id> tempTemplateIdByAccount = new Map<Id, Id>();

        for (Account a : [
            SELECT Id, Submission_Template__c, Temporary_Submission_Template__c
            FROM Account WHERE Id IN :accountIds
            WITH USER_MODE
        ]) {
            if (a.Submission_Template__c != null)           permTemplateIdByAccount.put(a.Id, a.Submission_Template__c);
            if (a.Temporary_Submission_Template__c != null) tempTemplateIdByAccount.put(a.Id, a.Temporary_Submission_Template__c);
        }

        // Fetch all referenced template records in one query
        Set<Id> allTemplateIds = new Set<Id>();
        allTemplateIds.addAll(permTemplateIdByAccount.values());
        allTemplateIds.addAll(tempTemplateIdByAccount.values());

        Map<Id, Candidate_Submission__c> templateById = new Map<Id, Candidate_Submission__c>();
        if (!allTemplateIds.isEmpty()) {
            for (Candidate_Submission__c t : [
                SELECT Id, Stage_Config_JSON__c, Template_Name__c, Default_Attachment_Mode__c
                FROM   Candidate_Submission__c
                WHERE  Id IN :allTemplateIds
                WITH   USER_MODE
            ]) { templateById.put(t.Id, t); }
        }

        // Legacy fallback for accounts without lookups
        Set<Id> accountsWithNoPerm = new Set<Id>();
        Set<Id> accountsWithNoTemp = new Set<Id>();
        for (Id aId : accountIds) {
            if (!permTemplateIdByAccount.containsKey(aId)) accountsWithNoPerm.add(aId);
            if (!tempTemplateIdByAccount.containsKey(aId)) accountsWithNoTemp.add(aId);
        }

        Map<Id, Candidate_Submission__c> legacyPermByAccount = new Map<Id, Candidate_Submission__c>();
        Map<Id, Candidate_Submission__c> legacyTempByAccount = new Map<Id, Candidate_Submission__c>();

        Boolean hasJobFld     = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('job__c');
        Boolean hasTmplTypFld = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('template_type__c');

        if (hasTmplTypFld) {
            if (!accountsWithNoPerm.isEmpty()) {
                String q = 'SELECT Account__c, Stage_Config_JSON__c, Template_Name__c, Default_Attachment_Mode__c FROM Candidate_Submission__c WHERE RecordType.DeveloperName = \'Submission_Template\' AND Account__c IN :accountsWithNoPerm';
                if (hasJobFld) q += ' AND Job__c = null';
                q += ' AND (Template_Type__c = \'Permanent\' OR Template_Type__c = null) ORDER BY CreatedDate ASC';
                for (Candidate_Submission__c t : (List<Candidate_Submission__c>) Database.query(q, AccessLevel.USER_MODE)) {
                    if (!legacyPermByAccount.containsKey(t.Account__c)) legacyPermByAccount.put(t.Account__c, t);
                }
            }

            if (!accountsWithNoTemp.isEmpty()) {
                String q2 = 'SELECT Account__c, Stage_Config_JSON__c, Template_Name__c, Default_Attachment_Mode__c FROM Candidate_Submission__c WHERE RecordType.DeveloperName = \'Submission_Template\' AND Account__c IN :accountsWithNoTemp';
                if (hasJobFld) q2 += ' AND Job__c = null';
                q2 += ' AND Template_Type__c = \'Temporary\' ORDER BY CreatedDate ASC';
                for (Candidate_Submission__c t : (List<Candidate_Submission__c>) Database.query(q2, AccessLevel.USER_MODE)) {
                    if (!legacyTempByAccount.containsKey(t.Account__c)) legacyTempByAccount.put(t.Account__c, t);
                }
            }
        }

        Set<String> validKeys = getValidMdtKeys();
        validKeys.add('Review');

        Map<String, BulkTemplateDetail> result = new Map<String, BulkTemplateDetail>();
        for (Id accountId : accountIds) {
            BulkTemplateDetail detail = new BulkTemplateDetail();
            detail.permanentStages      = new List<StageWrapper>();
            detail.permanentTemplateName = '';
            detail.permanentTemplateRecordId = null;
            detail.temporaryStages      = new List<StageWrapper>();
            detail.temporaryTemplateName = '';
            detail.temporaryTemplateRecordId = null;

            // Permanent
            Candidate_Submission__c permRec = permTemplateIdByAccount.containsKey(accountId)
                ? templateById.get(permTemplateIdByAccount.get(accountId))
                : legacyPermByAccount.get(accountId);
            if (permRec != null && String.isNotBlank(permRec.Stage_Config_JSON__c)) {
                detail.permanentStages       = parseAndFilter(permRec.Stage_Config_JSON__c, validKeys);
                detail.permanentTemplateName = permRec.Template_Name__c != null ? permRec.Template_Name__c : '';
                detail.permanentTemplateRecordId = permRec.Id;
                detail.permanentDefaultAttachmentMode = permRec.Default_Attachment_Mode__c;
            }

            // Temporary
            Candidate_Submission__c tempRec = tempTemplateIdByAccount.containsKey(accountId)
                ? templateById.get(tempTemplateIdByAccount.get(accountId))
                : legacyTempByAccount.get(accountId);
            if (tempRec != null && String.isNotBlank(tempRec.Stage_Config_JSON__c)) {
                detail.temporaryStages       = parseAndFilter(tempRec.Stage_Config_JSON__c, validKeys);
                detail.temporaryTemplateName = tempRec.Template_Name__c != null ? tempRec.Template_Name__c : '';
                detail.temporaryTemplateRecordId = tempRec.Id;
                detail.temporaryDefaultAttachmentMode = tempRec.Default_Attachment_Mode__c;
            }

            result.put(String.valueOf(accountId), detail);
        }
        return result;
    }

    // ── 6. Bulk save (Permanent or Temporary) ─────────────────────────────────
    @AuraEnabled
    public static Map<String, Object> saveBulkAccountTemplate(
        List<Id> accountIds,
        String   stagesJson,
        String   templateName,
        String   templateType,
        String   defaultAttachmentMode,
        Id       templateId
    ) {
        if (accountIds == null || accountIds.isEmpty()) throw new AuraHandledException('Account IDs are required.');
        if (String.isBlank(stagesJson))                 throw new AuraHandledException('Stage config is required.');
        if (String.isBlank(templateName))               throw new AuraHandledException('Template Name is required. Please enter a name before saving.');
        if (String.isBlank(templateType))               templateType = 'Permanent';

        String trimmedName = templateName.trim();

        String cleanJson = decodeHtml(stagesJson);
        Boolean isPermanent = (templateType == 'Permanent');
        Boolean hasTmplTypFld = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('template_type__c');

        try {
            // Check if a template with this name already exists
            List<Candidate_Submission__c> duplicates = [
                SELECT Id 
                FROM Candidate_Submission__c 
                WHERE Template_Name__c = :trimmedName 
                  AND RecordType.DeveloperName = 'Submission_Template'
                  AND Id != :templateId
                WITH USER_MODE
                LIMIT 1
            ];

            if (!duplicates.isEmpty()) {
                throw new AuraHandledException('This template with same name already exists. Please provide a different name.');
            }

            Candidate_Submission__c template = null;
            
            if (templateId != null) {
                // Fetch existing template
                List<Candidate_Submission__c> existing = [
                    SELECT Id, Stage_Config_JSON__c, Default_Attachment_Mode__c 
                    FROM Candidate_Submission__c 
                    WHERE Id = :templateId
                    WITH USER_MODE
                ];
                if (!existing.isEmpty()) {
                    template = existing[0];
                    template.Stage_Config_JSON__c = cleanJson;
                    template.Template_Name__c = trimmedName;
                    template.Name = trimmedName.length() > 80 ? trimmedName.substring(0, 80) : trimmedName;
                    if (String.isNotBlank(defaultAttachmentMode)) {
                        template.Default_Attachment_Mode__c = defaultAttachmentMode;
                    }
                    if (hasTmplTypFld) {
                        template.put('Template_Type__c', templateType);
                    }
                    update as user template;
                }
            }
            
            if (template == null) {
                template = new Candidate_Submission__c(
                    RecordTypeId         = submissionTemplateRtId(),
                    Stage_Config_JSON__c = cleanJson,
                    Template_Name__c     = trimmedName,
                    Name                 = trimmedName.length() > 80 ? trimmedName.substring(0, 80) : trimmedName,
                    Apply_To_Jobs__c     = true
                );
                if (String.isNotBlank(defaultAttachmentMode)) {
                    template.Default_Attachment_Mode__c = defaultAttachmentMode;
                }
                if (hasTmplTypFld) {
                    template.put('Template_Type__c', templateType);
                }
                insert as user template;
            }

            List<Account> toUpdate = new List<Account>();
            for (Id accountId : accountIds) {
                Account a = new Account(Id = accountId);
                if (isPermanent) {
                    a.Submission_Template__c = template.Id;
                } else {
                    a.Temporary_Submission_Template__c = template.Id;
                }
                toUpdate.add(a);
            }

            // Propagate to child accounts where that lookup is null
            if (isPermanent) {
                List<Account> children = [SELECT Id FROM Account WHERE ParentId IN :accountIds AND Submission_Template__c = null WITH USER_MODE];
                for (Account child : children) child.Submission_Template__c = template.Id;
                toUpdate.addAll(children);
            } else {
                List<Account> children = [SELECT Id FROM Account WHERE ParentId IN :accountIds AND Temporary_Submission_Template__c = null WITH USER_MODE];
                for (Account child : children) child.Temporary_Submission_Template__c = template.Id;
                toUpdate.addAll(children);
            }

            update as user toUpdate;

            return new Map<String, Object>{
                'accountsUpdated' => accountIds.size(),
                'templateId'      => template.Id
            };
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Bulk save failed: ' + e.getMessage());
        }
    }

    // ── 7. Account names ──────────────────────────────────────────────────────
    @AuraEnabled(cacheable=true)
    public static Map<String, String> getAccountNames(List<Id> accountIds) {
        Map<String, String> result = new Map<String, String>();
        if (accountIds == null || accountIds.isEmpty()) return result;
        for (Account a : [SELECT Id, Name FROM Account WHERE Id IN :accountIds WITH USER_MODE]) {
            result.put(String.valueOf(a.Id), a.Name);
        }
        return result;
    }

    // ── 8. Linked job counts ──────────────────────────────────────────────────
    @AuraEnabled(cacheable=false)
    public static Map<String, Integer> getBulkLinkedJobCounts(List<Id> accountIds) {
        Map<String, Integer> result = new Map<String, Integer>();
        if (accountIds == null || accountIds.isEmpty()) return result;
        for (Id aId : accountIds) result.put(String.valueOf(aId), 0);
        String jobObjName = ResumeStudioConfig.getJobObjectName();
        if (ResumeStudioConfig.isObjectAvailable(jobObjName)) {
            // Object name is validated against the global describe above; the lookup field is
            // re-validated against the object's describe so only real API names reach the query.
            String accField = ResumeStudioConfig.getSafeField(jobObjName, ResumeStudioConfig.getJobAccountLookup());
            if (String.isBlank(accField)) return result;
            // Identifiers are describe-validated above; escaping is defence in depth only (no quotes can occur in API names)
            String safeObj = String.escapeSingleQuotes(jobObjName);
            String safeAcc = String.escapeSingleQuotes(accField);
            String queryStr = 'SELECT ' + safeAcc + ', COUNT(Id) cnt FROM ' + safeObj + ' WHERE ' + safeAcc + ' IN :accountIds GROUP BY ' + safeAcc;
            for (AggregateResult ar : (List<AggregateResult>) Database.query(queryStr, AccessLevel.USER_MODE)) {
                result.put(String.valueOf((Id) ar.get(accField)), (Integer) ar.get('cnt'));
            }
        }
        return result;
    }

    // ── Private helpers ───────────────────────────────────────────────────────
    private static Candidate_Submission__c queryTemplateById(Id templateId) {
        if (templateId == null) return null;
        List<Candidate_Submission__c> recs = [
            SELECT Id, Stage_Config_JSON__c, Template_Name__c, Default_Attachment_Mode__c
            FROM   Candidate_Submission__c
            WHERE  Id = :templateId
              AND  RecordType.DeveloperName = 'Submission_Template'
            WITH   USER_MODE
            LIMIT 1
        ];
        return (recs.isEmpty() || String.isBlank(recs[0].Stage_Config_JSON__c)) ? null : recs[0];
    }

    private static Candidate_Submission__c queryTemplateByAccount(Id accountId, String templateType) {
        Boolean hasJobFld     = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('job__c');
        Boolean hasTmplTypFld = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('template_type__c');
        
        if (!hasTmplTypFld) {
            return null; // Cannot reliably distinguish legacy templates without Template_Type__c
        }

        String q = 'SELECT Id, Stage_Config_JSON__c, Template_Name__c, Default_Attachment_Mode__c FROM Candidate_Submission__c WHERE RecordType.DeveloperName = \'Submission_Template\' AND Account__c = :accountId';
        if (hasJobFld) q += ' AND Job__c = null';
            
        if (templateType == 'Permanent') {
            q += ' AND (Template_Type__c = \'Permanent\' OR Template_Type__c = null)';
        } else {
            q += ' AND Template_Type__c = \'Temporary\'';
        }
        
        q += ' LIMIT 1';
        List<Candidate_Submission__c> recs = (List<Candidate_Submission__c>) Database.query(q, AccessLevel.USER_MODE);
        return (recs.isEmpty() || String.isBlank(recs[0].Stage_Config_JSON__c)) ? null : recs[0];
    }

    private static List<StageWrapper> parseStages(String rawJson) {
        if (String.isBlank(rawJson)) return new List<StageWrapper>();
        String cleanJson = decodeHtml(rawJson);
        Set<String> validKeys = getValidMdtKeys();
        validKeys.add('Review');
        return parseAndFilter(cleanJson, validKeys);
    }

    private static List<StageWrapper> parseAndFilter(String rawJson, Set<String> validKeys) {
        String cleanJson = decodeHtml(rawJson);
        List<StageWrapper> all      = (List<StageWrapper>) JSON.deserialize(cleanJson, List<StageWrapper>.class);
        List<StageWrapper> filtered = new List<StageWrapper>();
        for (StageWrapper w : all) {
            if (validKeys.contains(w.stageKey)) filtered.add(w);
        }
        return filtered;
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
}