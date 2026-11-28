public with sharing class ResumeStudioConfig {
    @TestVisible
    private static Resume_Studio_Object_Config__mdt mockSettings;

    // --- Caches ---
    private static Map<String, Schema.SObjectType> globalDescribeCache;
    private static Map<String, String> objectFieldMappingsCache;
    private static Map<String, String> resolvedFieldCache = new Map<String, String>();

    public static Map<String, Schema.SObjectType> getGlobalDescribeCached() {
        if (globalDescribeCache == null) {
            globalDescribeCache = Schema.getGlobalDescribe();
        }
        return globalDescribeCache;
    }

    public static Resume_Studio_Object_Config__mdt getSettings() {
        if (mockSettings != null) return mockSettings;
        Resume_Studio_Object_Config__mdt settings = Resume_Studio_Object_Config__mdt.getInstance('Default');
        return settings != null ? settings : new Resume_Studio_Object_Config__mdt();
    }
    
    public static String resolveObjectName(String configuredName, String defaultName) {
        String val = String.isNotBlank(configuredName) ? configuredName : defaultName;
        if (String.isNotBlank(val)) {
            if (getGlobalDescribeCached().containsKey('RSPB__' + val)) {
                return getGlobalDescribeCached().get('RSPB__' + val).getDescribe().getName();
            } else if (getGlobalDescribeCached().containsKey(val)) {
                return getGlobalDescribeCached().get(val).getDescribe().getName();
            }
            // Check if stripping the namespace makes it valid
            if (val.countMatches('__') >= 2) {
                String noNamespace = val.substring(val.indexOf('__') + 2);
                if (getGlobalDescribeCached().containsKey(noNamespace)) {
                    return getGlobalDescribeCached().get(noNamespace).getDescribe().getName();
                } else if (getGlobalDescribeCached().containsKey('RSPB__' + noNamespace)) {
                    return getGlobalDescribeCached().get('RSPB__' + noNamespace).getDescribe().getName();
                }
            }
        }
        return val;
    }

    public static String getJobObjectName() {
        return resolveObjectName(getSettings().Job_Object_API_Name__c, 'Job__c');
    }
    
    public static String getJobTypeField() {
        String objName = getJobObjectName();
        String val = getSettings().Job_Type_Field_API_Name__c;
        if (String.isNotBlank(val)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }
        
        String jtField = getSafeField(objName, 'AVTRRT__Job_Term__c');
        if (jtField != null) return jtField;
        
        return String.isNotBlank(val) ? val : 'AVTRRT__Job_Term__c';
    }
    
    public static String getJobApplicantObjectName() {
        return resolveObjectName(getSettings().Job_Applicant_Object_API_Name__c, 'Job_Applicant__c');
    }
    
    public static String getJobApplicantLookupName() {
        String objName = getJobObjectName();
        String val = getSettings().Job_Applicant_Lookup_API_Name__c;
        if (String.isNotBlank(val)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }
        return String.isNotBlank(val) ? val : 'Job_Applicant__c';
    }
    
    public static String getJobApplicantAccountLookup() {
        String objName = getJobApplicantObjectName();
        String val = getSettings().Job_App_Account_Lookup_API_Name__c;
        if (String.isNotBlank(val)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }
        
        String accField = getSafeField(objName, 'Account__c');
        if (accField != null) return accField;
        return String.isNotBlank(val) ? val : 'Account__c';
    }
    
    public static String getJobApplicantAccountManagerField() {
        String objName = getJobApplicantObjectName();
        String val = getSettings().Job_App_Account_Manager_Field__c;
        if (String.isNotBlank(val)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }
        
        String accountManagerField = getSafeField(objName, 'Account_Manager__c');
        if (accountManagerField != null) return accountManagerField;
        
        return String.isNotBlank(val) ? val : 'Account_Manager__c';
    }
    
    public static String getJobApplicantHiringManagerField() {
        String objName = getJobApplicantObjectName();
        String val = getSettings().Job_App_Hiring_Manager_Field__c;
        if (String.isNotBlank(val)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }
        
        String hiringManagerField = getSafeField(objName, 'Hiring_Manager__c');
        if (hiringManagerField != null) return hiringManagerField;
        
        return String.isNotBlank(val) ? val : 'Hiring_Manager__c';
    }

    public static String getJobApplicantClientRecruiterField() {
        String objName = getJobApplicantObjectName();
        String val = getSettings().Job_App_Client_Recruiter_Field__c;
        if (String.isNotBlank(val)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }

        String clientRecruiterField = getSafeField(objName, 'Client_Recruiter__c');
        if (clientRecruiterField != null) return clientRecruiterField;

        return String.isNotBlank(val) ? val : 'Client_Recruiter__c';
    }

    // Returns null when no recruiter field exists, so callers keep their existing fallback behaviour
    public static String getJobApplicantRecruiterField() {
        String objName = getJobApplicantObjectName();
        String val = getSettings().Job_App_Recruiter_Field__c;
        if (String.isNotBlank(val)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }
        return getSafeField(objName, 'Recruiter__c');
    }

    public static String getDepartmentObjectName() {
        return resolveObjectName(getSettings().Department_Object_API_Name__c, 'Department__c');
    }
    
    public static String getCandidateReferenceObjectName() {
        return resolveObjectName(getSettings().Candidate_Reference_Object_API_Name__c, 'Candidate_Reference__c');
    }
    
    public static String getCredentialObjectName() {
        return resolveObjectName(getSettings().Credential_Object_API_Name__c, 'Credential__c');
    }
    
    public static Boolean isObjectAvailable(String objName) {
        return String.isNotBlank(objName) && getGlobalDescribeCached().containsKey(objName);
    }
    
    /**
     * Given an object name and a list of fields (without namespace),
     * returns a list of safely resolved field names matching the object's schema.
     * This ensures packaged objects (e.g. avtrrt__Candidate_Reference__c) properly resolve avtrrt__ fields.
     */
    public static List<String> getSafeFields(String objName, List<String> fields) {
        return new List<String>(getSafeFieldMap(objName, fields).values());
    }

    @TestVisible
    private static Map<String, String> mockSafeFieldMap;

    public static Map<String, String> getSafeFieldMap(String objName, List<String> fields) {
        if (mockSafeFieldMap != null) return mockSafeFieldMap;
        Map<String, String> safeFieldMap = new Map<String, String>();
        if (String.isBlank(objName) || !getGlobalDescribeCached().containsKey(objName)) {
            return safeFieldMap;
        }

        // Check if all requested fields are already cached
        Boolean allCached = true;
        for (String field : fields) {
            if (String.isBlank(field)) continue;
            String cacheKey = objName.toLowerCase() + '|' + field.toLowerCase();
            if (!resolvedFieldCache.containsKey(cacheKey)) {
                allCached = false;
                break;
            }
        }
        
        if (allCached) {
            for (String field : fields) {
                if (String.isBlank(field)) continue;
                String cacheKey = objName.toLowerCase() + '|' + field.toLowerCase();
                if (resolvedFieldCache.get(cacheKey) != null) {
                    safeFieldMap.put(field, resolvedFieldCache.get(cacheKey));
                }
            }
            return safeFieldMap;
        }

        Map<String, Schema.SObjectField> schemaFields = getGlobalDescribeCached().get(objName).getDescribe().fields.getMap();
        
        String namespace = '';
        if (objName.countMatches('__') >= 2) {
            namespace = objName.substring(0, objName.indexOf('__') + 2);
        }
        
        // Cache Custom Metadata Mappings for all fields
        if (objectFieldMappingsCache == null) {
            objectFieldMappingsCache = new Map<String, String>();
            try {
                for (Object_Field_Mapping__mdt mapping : [
                    SELECT Internal_Field_Name__c, Target_Field_API_Name__c 
                    FROM Object_Field_Mapping__mdt
                    WITH USER_MODE LIMIT 1000
                ]) {
                    if (String.isNotBlank(mapping.Target_Field_API_Name__c) && String.isNotBlank(mapping.Internal_Field_Name__c)) {
                        objectFieldMappingsCache.put(mapping.Internal_Field_Name__c.toLowerCase(), mapping.Target_Field_API_Name__c.toLowerCase());
                    }
                }
            } catch (Exception e) {
                // Ignore if MDT is not deployed or accessible
            }
        }
        Map<String, String> dynamicMappings = objectFieldMappingsCache;
        
        for (String field : fields) {
            if (String.isBlank(field)) continue;
            String cacheKey = objName.toLowerCase() + '|' + field.toLowerCase();
            
            // If already cached, just use it
            if (resolvedFieldCache.containsKey(cacheKey)) {
                if (resolvedFieldCache.get(cacheKey) != null) {
                    safeFieldMap.put(field, resolvedFieldCache.get(cacheKey));
                }
                continue;
            }

            String fieldLower = field.toLowerCase();
            String noNamespaceField = fieldLower;
            
            // If the field has a namespace (e.g. avtrrt__contact__c), strip the namespace
            Integer firstIdx = fieldLower.indexOf('__');
            Integer lastIdx = fieldLower.lastIndexOf('__');
            if (firstIdx > 0 && firstIdx < lastIdx) {
                noNamespaceField = fieldLower.substring(firstIdx + 2);
            }
            
            String resolvedFieldName = null;
            if (dynamicMappings.containsKey(fieldLower) && schemaFields.containsKey(dynamicMappings.get(fieldLower))) {
                resolvedFieldName = schemaFields.get(dynamicMappings.get(fieldLower)).getDescribe().getName();
            } else if (schemaFields.containsKey(fieldLower)) {
                resolvedFieldName = schemaFields.get(fieldLower).getDescribe().getName();
            } else if (String.isNotBlank(namespace) && schemaFields.containsKey((namespace + noNamespaceField).toLowerCase())) {
                resolvedFieldName = schemaFields.get((namespace + noNamespaceField).toLowerCase()).getDescribe().getName();
            } else if (schemaFields.containsKey(('RSPB__' + noNamespaceField).toLowerCase())) {
                resolvedFieldName = schemaFields.get(('RSPB__' + noNamespaceField).toLowerCase()).getDescribe().getName();
            } else if (schemaFields.containsKey(noNamespaceField)) {
                resolvedFieldName = schemaFields.get(noNamespaceField).getDescribe().getName();
            }

            if (resolvedFieldName != null) {
                // IMPORTANT: In Dynamic SOQL inside a managed package, Salesforce implicitly applies the package's namespace
                // to unqualified custom fields. If you explicitly prefix a field with the package's namespace, 
                // Database.query() throws 'No such column' (it double namespaces). 
                // Therefore, we MUST strip 'RSPB__' from the field name before returning it for SOQL use.
                if (resolvedFieldName.toLowerCase().startsWith('rspb__')) {
                    resolvedFieldName = resolvedFieldName.substring(6);
                }
            }

            resolvedFieldCache.put(cacheKey, resolvedFieldName);
            if (resolvedFieldName != null) {
                safeFieldMap.put(field, resolvedFieldName);
            }
        }
        return safeFieldMap;
    }

    public static String getSafeField(String objName, String fieldName) {
        Map<String, String> fMap = getSafeFieldMap(objName, new List<String>{fieldName});
        return fMap.containsKey(fieldName) ? fMap.get(fieldName) : null;
    }

    public static String getJobAccountLookup() {
        String objName = getJobObjectName();
        
        String val = getSettings().Job_Account_Lookup_API_Name__c;
        if (String.isNotBlank(val)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }

        String empField = getSafeField(objName, 'Employer__c');
        if (empField != null) return empField;
        String accField = getSafeField(objName, 'Account__c');
        if (accField != null) return accField;
        return String.isNotBlank(val) ? val : 'Account__c';
    }

    public static String getJobTemplateLookupName() {
        String objName = getJobObjectName();
        String safeVal = getSafeField(objName, 'Submission_Template__c');
        return safeVal;
    }

    public static List<String> getPermanentJobTypes() {
        String val = getSettings().Permanent_Job_Types__c;
        if (String.isBlank(val)) {
            val = 'Permanent Full Time, Permanent Part Time';
        }
        List<String> result = new List<String>();
        for (String s : val.split(',')) {
            if (String.isNotBlank(s)) result.add(s.trim().toLowerCase());
        }
        return result;
    }

    public static List<String> getTemporaryJobTypes() {
        String val = getSettings().Temporary_Job_Types__c;
        if (String.isBlank(val)) {
            val = 'Contract Full Time, Contract Part Time, Per Diem / PRN, Temp To Perm, Part Time';
        }
        List<String> result = new List<String>();
        for (String s : val.split(',')) {
            if (String.isNotBlank(s)) result.add(s.trim().toLowerCase());
        }
        return result;
    }

    public static String getSubmissionHierarchyObject() {
        return resolveObjectName(getSettings().Submission_Hierarchy_Object__c, null);
    }
    
    public static String getJobSubmissionHierarchyField() {
        String objName = getJobObjectName();
        String val = getSettings().Job_Submission_Hierarchy_Field__c;
        if (String.isNotBlank(val)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }
        return val;
    }

    public static String getSubmissionHierarchyParentField() {
        String objName = getSubmissionHierarchyObject();
        String val = getSettings().Submission_Hierarchy_Parent_Field__c;
        if (String.isNotBlank(objName) && String.isNotBlank(val)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }
        return val;
    }
    
    public static String getCustomSubmissionTemplateField() {
        String objName = getSubmissionHierarchyObject();
        String val = getSettings().Submission_Template_Field__c;
        if (String.isBlank(val)) val = 'Permanent_Submission_Template__c';
        if (String.isNotBlank(objName)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }
        return val;
    }
    
    public static String getCustomTempSubmissionTemplateField() {
        String objName = getSubmissionHierarchyObject();
        String val = getSettings().Temp_Submission_Template_Field__c;
        if (String.isBlank(val)) val = 'Temporary_Submission_Template__c';
        if (String.isNotBlank(objName)) {
            String safeVal = getSafeField(objName, val);
            if (safeVal != null) return safeVal;
        }
        return val;
    }
}