@isTest
public class SubmissionTemplateControllerTest2 {
    
    @testSetup
    static void setup() {
        // We just need a generic record to pass as ID, e.g. an Account representing a Job
        Account job = new Account(Name = 'Test Job');
        insert job;
    }

    @isTest
    static void testWithJobField() {
        Resume_Studio_Object_Config__mdt mockMdt = new Resume_Studio_Object_Config__mdt();
        mockMdt.Job_Object_API_Name__c = 'Account';
        mockMdt.Job_Account_Lookup_API_Name__c = 'ParentId';
        mockMdt.Job_Type_Field_API_Name__c = 'Type';
        ResumeStudioConfig.mockSettings = mockMdt;
        
        Account job = [SELECT Id FROM Account WITH USER_MODE LIMIT 1];
        
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            System.assertNotEquals(null, SubmissionTemplateController.getAllStageConfigs(), 'Stage configs should load');
            SubmissionTemplateController.getSubmissionTemplate(job.Id);
            SubmissionTemplateController.saveSubmissionTemplate(job.Id, '[{"stageKey":"Review", "stageIndex":2}]', 'Test Template', 'Separate');
        }
        Test.stopTest();
    }

    @isTest
    static void testWithAccountChain() {
        Resume_Studio_Object_Config__mdt mockMdt = new Resume_Studio_Object_Config__mdt();
        mockMdt.Job_Object_API_Name__c = 'Account';
        mockMdt.Job_Account_Lookup_API_Name__c = 'ParentId';
        mockMdt.Job_Type_Field_API_Name__c = 'Type';
        ResumeStudioConfig.mockSettings = mockMdt;
        
        Account grandparent = new Account(Name='Grandparent');
        insert grandparent;
        
        Id rtId = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName().get('Submission_Template').getRecordTypeId();
        Candidate_Submission__c grandparentTmpl = new Candidate_Submission__c(
            RecordTypeId = rtId,
            Account__c = grandparent.Id,
            Stage_Config_JSON__c = '[{"stageKey":"Review", "stageIndex":1}]'
        );
        insert grandparentTmpl;
        
        Account parent = new Account(Name='Parent', ParentId=grandparent.Id);
        insert parent;
        
        Account job = new Account(Name='Job', ParentId=parent.Id);
        insert job;
        
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            System.assertNotEquals(null, SubmissionTemplateController.getSubmissionTemplate(job.Id), 'Template lookup should return a result');
        }
        Test.stopTest();
    }

    @isTest
    static void testWithCustomObjectHierarchy() {
        Resume_Studio_Object_Config__mdt mockMdt = new Resume_Studio_Object_Config__mdt();
        mockMdt.Job_Object_API_Name__c = 'Account';
        mockMdt.Job_Type_Field_API_Name__c = 'Type';
        mockMdt.Job_Submission_Hierarchy_Field__c = 'ParentId';
        mockMdt.Job_Account_Lookup_API_Name__c = 'OwnerId';
        mockMdt.Submission_Hierarchy_Object__c = 'Account';
        mockMdt.Submission_Hierarchy_Parent_Field__c = 'ParentId';
        mockMdt.Submission_Template_Field__c = 'Submission_Template__c';
        mockMdt.Temp_Submission_Template_Field__c = 'Temporary_Submission_Template__c';
        ResumeStudioConfig.mockSettings = mockMdt;
        
        Account grandparent = new Account(Name='Custom Grandparent');
        insert grandparent;
        
        Id rtId = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName().get('Submission_Template').getRecordTypeId();
        Candidate_Submission__c grandparentTmpl = new Candidate_Submission__c(
            RecordTypeId = rtId,
            Template_Name__c = 'Custom Hierarchy Tmpl',
            Stage_Config_JSON__c = '[{"stageKey":"Review", "stageIndex":1}]'
        );
        insert grandparentTmpl;

        grandparent.Submission_Template__c = grandparentTmpl.Id;
        update grandparent;
        
        Account parent = new Account(Name='Custom Parent', ParentId=grandparent.Id);
        insert parent;
        
        Account job = new Account(Name='Custom Job', ParentId=parent.Id);
        insert job;
        
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            SubmissionTemplateController.JobTemplateResult res = SubmissionTemplateController.getSubmissionTemplate(job.Id);
            System.assertNotEquals(null, res);
            System.assertEquals(true, res.isInherited);
        }
        Test.stopTest();
    }

    @isTest
    static void testWithAccountHierarchy() {
        Resume_Studio_Object_Config__mdt mockMdt = new Resume_Studio_Object_Config__mdt();
        mockMdt.Job_Object_API_Name__c = 'Account';
        mockMdt.Job_Account_Lookup_API_Name__c = 'ParentId';
        mockMdt.Job_Type_Field_API_Name__c = 'Type';
        ResumeStudioConfig.mockSettings = mockMdt;
        
        Account grandparent = new Account(Name='Account Grandparent');
        insert grandparent;
        Id rtId = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName().get('Submission_Template').getRecordTypeId();
        Candidate_Submission__c grandparentTmpl = new Candidate_Submission__c(
            RecordTypeId = rtId,
            Template_Name__c = 'Account Hierarchy Tmpl',
            Stage_Config_JSON__c = '[{"stageKey":"Review", "stageIndex":1}]'
        );
        insert grandparentTmpl;

        grandparent.Submission_Template__c = grandparentTmpl.Id;
        update grandparent;
        
        Account parent = new Account(Name='Account Parent', ParentId=grandparent.Id);
        insert parent;
        
        Account job = new Account(Name='Account Job', ParentId=parent.Id, Type='Contract');
        insert job;
        
        Test.startTest();
        System.runAs(RspTestUsers.rspUser()) {
            SubmissionTemplateController.JobTemplateResult res = SubmissionTemplateController.getSubmissionTemplate(job.Id);
            System.assertNotEquals(null, res);
            System.assertEquals(true, res.isInherited);
            
            SubmissionTemplateController.saveSubmissionTemplate(job.Id, '[{"stageKey":"Review", "stageIndex":2}]', 'Saved Template', 'Separate');
        }
        Test.stopTest();
    }
}