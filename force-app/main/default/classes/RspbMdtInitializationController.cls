public with sharing class RspbMdtInitializationController {
    


    @AuraEnabled
    public static String setupDefaultMDT() {
        // Deploying custom metadata from Apex does not require admin rights once the package is certified,
        // so only users who could edit this configuration in Setup may run it.
        if (!canCustomizeApplication()) {
            throw new AuraHandledException('Only administrators with the "Customize Application" permission can load the default Resume Studio configuration.');
        }
        try {
            StaticResource sr = [SELECT Body FROM StaticResource WHERE Name = 'rspbDefaultMdtConfig' WITH USER_MODE LIMIT 1];
            String jsonBody = sr.Body.toString();
            
            List<Object> records = (List<Object>) JSON.deserializeUntyped(jsonBody);
            
            Metadata.DeployContainer mdContainer = new Metadata.DeployContainer();
            
            for (Object recObj : records) {
                Map<String, Object> recMap = (Map<String, Object>) recObj;
                
                Metadata.CustomMetadata customMetadata = new Metadata.CustomMetadata();
                customMetadata.fullName = (String) recMap.get('fullName');
                customMetadata.label = (String) recMap.get('label');
                
                List<Object> valuesList = (List<Object>) recMap.get('values');
                if (valuesList != null) {
                    for (Object valObj : valuesList) {
                        Map<String, Object> valMap = (Map<String, Object>) valObj;
                        Metadata.CustomMetadataValue customField = new Metadata.CustomMetadataValue();
                        customField.field = (String) valMap.get('field');
                        customField.value = valMap.get('value');
                        customMetadata.values.add(customField);
                    }
                }
                mdContainer.addMetadata(customMetadata);
            }
            
            // System mode: admin setup action - Metadata.Operations deploys only the packaged default CMDT records
            // read from the packaged static resource (no user-supplied content); CRUD/FLS does not apply to metadata deploys.
            if(!Test.isRunningTest()) {
                Id jobId = Metadata.Operations.enqueueDeployment(mdContainer, new RspbMdtDeployCallback());
                return jobId;
            }
            return 'TestJobId';
        } catch (Exception e) {
            throw new AuraHandledException('Error queuing MDT creation: ' + e.getMessage());
        }
    }

    @TestVisible
    private static Boolean canCustomizeApplication() {
        List<UserPermissionAccess> access = [SELECT PermissionsCustomizeApplication FROM UserPermissionAccess WITH USER_MODE LIMIT 1];
        return !access.isEmpty() && access[0].PermissionsCustomizeApplication == true;
    }
}
