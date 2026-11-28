@isTest
private class CandidateSubmissionTriggerHandlerTest {

    private static Id recordTypeId(String developerName) {
        Map<String, Schema.RecordTypeInfo> rtMap = Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName();
        return rtMap.containsKey(developerName) ? rtMap.get(developerName).getRecordTypeId() : null;
    }

    @isTest
    static void testSubmissionNamedAfterCandidate() {
        Contact c = new Contact(FirstName = 'Ada', LastName = 'Lovelace');
        insert c;

        Candidate_Submission__c sub = new Candidate_Submission__c(Candidate__c = c.Id);
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            CandidateSubmissionTriggerHandler.handleBeforeInsert(new List<Candidate_Submission__c>{ sub });
            Test.stopTest();
        }
        System.assertEquals('Ada Lovelace - Submission', sub.Name);
    }

    @isTest
    static void testSubmissionWithoutCandidate() {
        Candidate_Submission__c sub = new Candidate_Submission__c();
        System.runAs(RspTestUsers.rspUser()) {
            CandidateSubmissionTriggerHandler.handleBeforeInsert(new List<Candidate_Submission__c>{ sub });
        }
        System.assertEquals('Candidate - Submission', sub.Name);
    }

    @isTest
    static void testQuickSubmissionName() {
        Id quickRt = recordTypeId('Quick_Submission');
        System.assertNotEquals(null, quickRt, 'Quick_Submission record type is packaged');
        Contact c = new Contact(FirstName = 'Grace', LastName = 'Hopper');
        insert c;

        Candidate_Submission__c sub = new Candidate_Submission__c(Candidate__c = c.Id, RecordTypeId = quickRt);
        System.runAs(RspTestUsers.rspUser()) {
            CandidateSubmissionTriggerHandler.handleBeforeInsert(new List<Candidate_Submission__c>{ sub });
        }
        System.assertEquals('Grace Hopper - Quick Submission', sub.Name);
    }

    @isTest
    static void testTemplateNameOnInsertAndUpdate() {
        Id templateRt = recordTypeId('Submission_Template');
        System.assertNotEquals(null, templateRt, 'Submission_Template record type is packaged');

        Candidate_Submission__c blank = new Candidate_Submission__c(RecordTypeId = templateRt);
        Candidate_Submission__c named = new Candidate_Submission__c(RecordTypeId = templateRt, Template_Name__c = 'Nursing Template');
        System.runAs(RspTestUsers.rspUser()) {
            CandidateSubmissionTriggerHandler.handleBeforeInsert(new List<Candidate_Submission__c>{ blank, named });
        }
        System.assertEquals('Untitled Template', blank.Name);
        System.assertEquals('Untitled Template', blank.Template_Name__c);
        System.assertEquals('Nursing Template', named.Name);

        Id fakeId = Candidate_Submission__c.SObjectType.getDescribe().getKeyPrefix() + '000000000001';
        Candidate_Submission__c oldVersion = new Candidate_Submission__c(Id = fakeId, RecordTypeId = templateRt, Template_Name__c = 'Nursing Template', Name = 'Nursing Template');
        Candidate_Submission__c renamed = new Candidate_Submission__c(Id = fakeId, RecordTypeId = templateRt, Template_Name__c = 'Travel Template', Name = 'Nursing Template');
        Candidate_Submission__c unchanged = new Candidate_Submission__c(Id = fakeId, RecordTypeId = templateRt, Template_Name__c = 'Nursing Template', Name = 'Custom Name');
        System.runAs(RspTestUsers.rspUser()) {
            CandidateSubmissionTriggerHandler.handleBeforeUpdate(new List<Candidate_Submission__c>{ renamed }, new Map<Id, Candidate_Submission__c>{ fakeId => oldVersion });
            CandidateSubmissionTriggerHandler.handleBeforeUpdate(new List<Candidate_Submission__c>{ unchanged }, new Map<Id, Candidate_Submission__c>{ fakeId => oldVersion });
        }
        System.assertEquals('Travel Template', renamed.Name, 'Name follows a changed Template_Name__c');
        System.assertEquals('Custom Name', unchanged.Name, 'Name is untouched when Template_Name__c did not change');
    }
}
