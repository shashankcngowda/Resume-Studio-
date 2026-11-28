public with sharing class CustomObjectSubmissionTemplateCtrl {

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

    public class CustomObjectTemplateResult {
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

    private static Id submissionTemplateRtId() {
        Map<String, Schema.RecordTypeInfo> rtInfos = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName();
        if (rtInfos.containsKey('Submission_Template')) {
            return rtInfos.get('Submission_Template').getRecordTypeId();
        }
        return null;
    }

    /** Returns the describe-validated API name of a field on objName, or null when it does not exist. */
    private static String safeField(String objName, String fieldName) {
        if (String.isBlank(objName) || String.isBlank(fieldName) || !ResumeStudioConfig.isObjectAvailable(objName)) return null;
        return ResumeStudioConfig.getSafeField(objName, fieldName);
    }

    /** Returns the configured hierarchy object after validating it against the global describe. */
    private static String requireHierarchyObject(String notConfiguredMessage) {
        String customObjName = ResumeStudioConfig.getSubmissionHierarchyObject();
        if (String.isBlank(customObjName)) throw new AuraHandledException(notConfiguredMessage);
        if (!ResumeStudioConfig.isObjectAvailable(customObjName)) {
            throw new AuraHandledException('Configured Custom Object Hierarchy object was not found: ' + customObjName);
        }
        return customObjName;
    }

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

    @AuraEnabled(cacheable=false)
    public static CustomObjectTemplateResult getCustomObjectTemplate(Id recordId) {
        CustomObjectTemplateResult result = new CustomObjectTemplateResult();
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

        if (recordId == null) throw new AuraHandledException('Record ID is required.');

        String customObjName = ResumeStudioConfig.getSubmissionHierarchyObject();
        if (String.isBlank(customObjName)) throw new AuraHandledException('Custom Object Hierarchy is not configured in Resume Studio Settings.');
        if (recordId.getSObjectType().getDescribe().getName() != customObjName) {
            throw new AuraHandledException('Configured Custom Object Hierarchy does not match the Record ID type.');
        }

        // Configured field names are validated against the object's describe before use in SOQL
        String parentField = safeField(customObjName, ResumeStudioConfig.getSubmissionHierarchyParentField());
        Boolean hasParent = String.isNotBlank(parentField);
        String parentRel = '';
        if (hasParent) {
            parentRel = parentField.endsWithIgnoreCase('__c') ? parentField.replaceAll('(?i)__c$', '__r') : parentField.replaceAll('(?i)Id$', '');
        }
        String permField = safeField(customObjName, ResumeStudioConfig.getCustomSubmissionTemplateField());
        if (String.isBlank(permField)) throw new AuraHandledException('Permanent submission template field is not configured on ' + customObjName + '.');
        String tempField = safeField(customObjName, ResumeStudioConfig.getCustomTempSubmissionTemplateField());
        Boolean hasTempField = String.isNotBlank(tempField);

        // Identifiers are describe-validated above; escaping is defence in depth only. The Id is a bind variable.
        List<String> cols = new List<String>{ 'Name', permField };
        if (hasTempField) cols.add(tempField);
        if (hasParent) {
            cols.add(parentField);
            cols.add(parentRel + '.Name');
            cols.add(parentRel + '.' + permField);
            if (hasTempField) cols.add(parentRel + '.' + tempField);
            cols.add(parentRel + '.' + parentField);
            cols.add(parentRel + '.' + parentRel + '.Name');
            cols.add(parentRel + '.' + parentRel + '.' + permField);
            if (hasTempField) cols.add(parentRel + '.' + parentRel + '.' + tempField);
        }
        String qCols = String.escapeSingleQuotes(String.join(cols, ', '));
        String qObj  = String.escapeSingleQuotes(customObjName);
        String customQuery = 'SELECT ' + qCols + ' FROM ' + qObj + ' WHERE Id = :recordId LIMIT 1';

        List<SObject> records = Database.query(customQuery, AccessLevel.USER_MODE);
        if (records.isEmpty()) return result;
        SObject rec = records[0];

        // ── Resolve PERMANENT template ────────────────────────────────────────
        result = resolveTemplate(rec, parentRel, permField, true, result);
        if (hasParent) {
            SObject parent = rec.getSObject(parentRel);
            if (parent != null) {
                if (parent.get(permField) != null) {
                    result.permanentHasParentTemplate = true;
                } else {
                    SObject grandparent = parent.getSObject(parentRel);
                    if (grandparent != null && grandparent.get(permField) != null) {
                        result.permanentHasParentTemplate = true;
                    }
                }
            }
        }

        // ── Resolve TEMPORARY template ────────────────────────────────────────
        result = resolveTemplate(rec, parentRel, tempField, false, result);
        if (hasParent && hasTempField) {
            SObject parent = rec.getSObject(parentRel);
            if (parent != null) {
                if (parent.get(tempField) != null) {
                    result.temporaryHasParentTemplate = true;
                } else {
                    SObject grandparent = parent.getSObject(parentRel);
                    if (grandparent != null && grandparent.get(tempField) != null) {
                        result.temporaryHasParentTemplate = true;
                    }
                }
            }
        }

        return result;
    }

    private static CustomObjectTemplateResult resolveTemplate(SObject rec, String parentRel, String fieldName, Boolean isPermanent, CustomObjectTemplateResult result) {
        if (String.isBlank(fieldName)) return result;

        Id ownTemplateId = (Id)rec.get(fieldName);
        
        // Own template via lookup
        if (ownTemplateId != null) {
            Candidate_Submission__c own = queryTemplateById(ownTemplateId);
            if (own != null) {
                Boolean isInherited = false;
                Id inheritedFromId = null;
                String inheritedFromName = null;
                
                if (String.isNotBlank(parentRel)) {
                    SObject parent = rec.getSObject(parentRel);
                    if (parent != null && parent.get(fieldName) != null && parent.get(fieldName) == ownTemplateId) {
                        isInherited = true;
                        inheritedFromId = (Id)parent.get('Id');
                        inheritedFromName = (String)parent.get('Name');
                    }
                }
                
                if (isPermanent) {
                    result.permanentIsInherited       = isInherited;
                    result.permanentInheritedFromId   = inheritedFromId;
                    result.permanentInheritedFromName = inheritedFromName;
                    result.permanentTemplateRecordId  = own.Id;
                    result.permanentTemplateName      = own.Template_Name__c != null ? own.Template_Name__c : '';
                    result.permanentDefaultAttachmentMode = own.Default_Attachment_Mode__c;
                    result.permanentStages            = parseStages(own.Stage_Config_JSON__c);
                } else {
                    result.temporaryIsInherited       = isInherited;
                    result.temporaryInheritedFromId   = inheritedFromId;
                    result.temporaryInheritedFromName = inheritedFromName;
                    result.temporaryTemplateRecordId  = own.Id;
                    result.temporaryTemplateName      = own.Template_Name__c != null ? own.Template_Name__c : '';
                    result.temporaryDefaultAttachmentMode = own.Default_Attachment_Mode__c;
                    result.temporaryStages            = parseStages(own.Stage_Config_JSON__c);
                }
                return result;
            }
        }
        
        if (String.isBlank(parentRel)) return result;

        // Parent via lookup
        SObject parent = rec.getSObject(parentRel);
        if (parent != null) {
            Id parentTemplateId = (Id)parent.get(fieldName);
            if (parentTemplateId != null) {
                Candidate_Submission__c pt = queryTemplateById(parentTemplateId);
                if (pt != null) {
                    if (isPermanent) {
                        result.permanentIsInherited       = true;
                        result.permanentInheritedFromId   = (Id)parent.get('Id');
                        result.permanentInheritedFromName = (String)parent.get('Name');
                        result.permanentTemplateRecordId  = pt.Id;
                        result.permanentTemplateName      = pt.Template_Name__c != null ? pt.Template_Name__c : '';
                        result.permanentDefaultAttachmentMode = pt.Default_Attachment_Mode__c;
                        result.permanentStages            = parseStages(pt.Stage_Config_JSON__c);
                    } else {
                        result.temporaryIsInherited       = true;
                        result.temporaryInheritedFromId   = (Id)parent.get('Id');
                        result.temporaryInheritedFromName = (String)parent.get('Name');
                        result.temporaryTemplateRecordId  = pt.Id;
                        result.temporaryTemplateName      = pt.Template_Name__c != null ? pt.Template_Name__c : '';
                        result.temporaryDefaultAttachmentMode = pt.Default_Attachment_Mode__c;
                        result.temporaryStages            = parseStages(pt.Stage_Config_JSON__c);
                    }
                    return result;
                }
            }
            
            // Grandparent via lookup
            SObject grandparent = parent.getSObject(parentRel);
            if (grandparent != null) {
                Id grandparentTemplateId = (Id)grandparent.get(fieldName);
                if (grandparentTemplateId != null) {
                    Candidate_Submission__c gt = queryTemplateById(grandparentTemplateId);
                    if (gt != null) {
                        if (isPermanent) {
                            result.permanentIsInherited       = true;
                            result.permanentInheritedFromId   = (Id)grandparent.get('Id');
                            result.permanentInheritedFromName = (String)grandparent.get('Name');
                            result.permanentTemplateRecordId  = gt.Id;
                            result.permanentTemplateName      = gt.Template_Name__c != null ? gt.Template_Name__c : '';
                            result.permanentDefaultAttachmentMode = gt.Default_Attachment_Mode__c;
                            result.permanentStages            = parseStages(gt.Stage_Config_JSON__c);
                        } else {
                            result.temporaryIsInherited       = true;
                            result.temporaryInheritedFromId   = (Id)grandparent.get('Id');
                            result.temporaryInheritedFromName = (String)grandparent.get('Name');
                            result.temporaryTemplateRecordId  = gt.Id;
                            result.temporaryTemplateName      = gt.Template_Name__c != null ? gt.Template_Name__c : '';
                            result.temporaryDefaultAttachmentMode = gt.Default_Attachment_Mode__c;
                            result.temporaryStages            = parseStages(gt.Stage_Config_JSON__c);
                        }
                        return result;
                    }
                }
            }
        }
        return result;
    }

    @AuraEnabled
    public static void saveCustomObjectTemplate(Id recordId, String stagesJson, String templateName, String templateType, String defaultAttachmentMode) {
        if (recordId == null)          throw new AuraHandledException('Record ID is required.');
        if (String.isBlank(stagesJson)) throw new AuraHandledException('Stage config is required.');
        if (String.isBlank(templateName)) throw new AuraHandledException('Template Name is required. Please enter a name before saving.');
        if (String.isBlank(templateType)) templateType = 'Permanent';

        String customObjName = requireHierarchyObject('Custom Object Hierarchy is not configured in Resume Studio Settings.');

        String permField = safeField(customObjName, ResumeStudioConfig.getCustomSubmissionTemplateField());
        String tempField = safeField(customObjName, ResumeStudioConfig.getCustomTempSubmissionTemplateField());

        String cleanJson = decodeHtml(stagesJson);
        String trimmedName = templateName.trim();

        try {
            Boolean isPermanent = (templateType == 'Permanent');
            String targetField = isPermanent ? permField : tempField;
            if (String.isBlank(targetField)) throw new AuraHandledException('Template field is not configured for ' + templateType);

            String query = 'SELECT ' + String.escapeSingleQuotes(targetField) + ' FROM ' + String.escapeSingleQuotes(customObjName) + ' WHERE Id = :recordId LIMIT 1';
            List<SObject> records = Database.query(query, AccessLevel.USER_MODE);
            if (records.isEmpty()) throw new AuraHandledException('Record not found.');
            SObject rec = records[0];

            Id existingLookupId = (Id)rec.get(targetField);
            Candidate_Submission__c record = null;

            if (existingLookupId != null) {
                List<Candidate_Submission__c> existing = [
                    SELECT Id FROM Candidate_Submission__c
                    WHERE Id = :existingLookupId
                      AND RecordType.DeveloperName = 'Submission_Template'
                    WITH USER_MODE
                    LIMIT 1
                ];
                if (!existing.isEmpty()) {
                    record = existing[0];
                }
            }

            Id recordCId = record != null ? record.Id : null;
            List<Candidate_Submission__c> duplicateTemplates = [
                SELECT Id 
                FROM Candidate_Submission__c 
                WHERE Template_Name__c = :trimmedName 
                  AND RecordType.DeveloperName = 'Submission_Template'
                  AND Id != :recordCId
                WITH USER_MODE
                LIMIT 1
            ];

            if (!duplicateTemplates.isEmpty()) {
                throw new AuraHandledException('This template with same name already exists. Please provide a different name.');
            }

            if (record == null) {
                record = new Candidate_Submission__c(
                    RecordTypeId = submissionTemplateRtId()
                );
            }

            record.Stage_Config_JSON__c = cleanJson;
            record.Template_Name__c     = trimmedName;
            record.Name                 = trimmedName.length() > 80 ? trimmedName.substring(0, 80) : trimmedName;
            record.Apply_To_Jobs__c     = true;
            if (String.isNotBlank(defaultAttachmentMode)) {
                record.Default_Attachment_Mode__c = defaultAttachmentMode;
            }

            Boolean hasTmplTypeFld = Schema.SObjectType.Candidate_Submission__c.fields.getMap().containsKey('template_type__c');
            if (hasTmplTypeFld) {
                record.put('Template_Type__c', templateType);
            }

            upsert as user record;

            // Update the lookup on the custom object
            if (existingLookupId != record.Id) {
                SObject toUpdate = Schema.getGlobalDescribe().get(customObjName).newSObject(recordId);
                toUpdate.put(targetField, record.Id);
                update as user toUpdate;
            }

        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Save failed: ' + e.getMessage());
        }
    }

    @AuraEnabled
    public static void deleteCustomObjectTemplate(Id recordId, String templateType) {
        if (recordId == null) throw new AuraHandledException('Record ID is required.');
        if (String.isBlank(templateType)) templateType = 'Permanent';

        String customObjName = requireHierarchyObject('Custom Object Hierarchy is not configured.');
        
        String permField = safeField(customObjName, ResumeStudioConfig.getCustomSubmissionTemplateField());
        String tempField = safeField(customObjName, ResumeStudioConfig.getCustomTempSubmissionTemplateField());
        String targetField = (templateType == 'Permanent') ? permField : tempField;
        if (String.isBlank(targetField)) return;

        String query = 'SELECT ' + String.escapeSingleQuotes(targetField) + ' FROM ' + String.escapeSingleQuotes(customObjName) + ' WHERE Id = :recordId LIMIT 1';
        List<SObject> records = Database.query(query, AccessLevel.USER_MODE);
        if (records.isEmpty()) return;
        SObject rec = records[0];

        Id templateIdToRemove = (Id)rec.get(targetField);
        if (templateIdToRemove != null) {
            SObject toUpdate = Schema.getGlobalDescribe().get(customObjName).newSObject(recordId);
            toUpdate.put(targetField, null);
            update as user toUpdate;
        }
    }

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

    private static List<StageWrapper> parseStages(String rawJson) {
        if (String.isBlank(rawJson)) return new List<StageWrapper>();
        String cleanJson = decodeHtml(rawJson);
        Set<String> validKeys = getValidMdtKeys();
        validKeys.add('Review');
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
