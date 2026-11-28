@isTest
public class CandidateSubmissionEmailQueueableTest {
    @testSetup
    static void setup() {
        Contact am = new Contact(FirstName = 'Test', LastName = 'AccountManager', Email = 'am@example.com');
        insert am;
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate', Email = 'test@example.com');
        insert c;
        Candidate_Submission__c sub = new Candidate_Submission__c(Candidate__c = c.Id, Account_Manager__c = am.Id);
        insert sub;

        ContentVersion cv = new ContentVersion(
            Title = 'Test Doc',
            PathOnClient = 'test.pdf',
            VersionData = Blob.valueOf('Test Content'),
            IsMajorVersion = true
        );
        insert cv;
        Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE].ContentDocumentId;
        ContentDocumentLink cdl = new ContentDocumentLink(
            LinkedEntityId = sub.Id,
            ContentDocumentId = docId,
            ShareType = 'V'
        );
        insert cdl;
        insert new Attachment(Name = 'Merged.pdf', Body = Blob.valueOf('merged'), ParentId = sub.Id, ContentType = 'application/pdf');
    }

    private static AsyncApexJob runJobAs(User u, CandidateSubmissionEmailQueueable q) {
        Id jobId;
        System.runAs(u) {
            Test.startTest();
            jobId = System.enqueueJob(q);
            Test.stopTest();
        }
        return [SELECT Status, NumberOfErrors, CreatedById FROM AsyncApexJob WHERE Id = :jobId WITH USER_MODE];
    }

    @isTest
    static void testExecuteWithSubmissionAndDocs() {
        Candidate_Submission__c sub = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];
        User rsp = RspTestUsers.rspUser();
        AsyncApexJob job = runJobAs(rsp, new CandidateSubmissionEmailQueueable(new Set<Id>{ sub.Id }));
        System.assertEquals('Completed', job.Status);
        System.assertEquals(0, job.NumberOfErrors);
        System.assertEquals(rsp.Id, job.CreatedById, 'The job runs as the enqueuing user');
    }

    @isTest
    static void testExecuteWithSavedSelection() {
        Candidate_Submission__c sub = [SELECT Id FROM Candidate_Submission__c WITH USER_MODE LIMIT 1];
        Id attId = [SELECT Id FROM Attachment WHERE ParentId = :sub.Id WITH USER_MODE LIMIT 1].Id;
        sub.Document_Selection_JSON__c = JSON.serialize(new Map<String, Object>{
            'isCombineEnabled' => true,
            'finalMergedAttachmentId' => String.valueOf(attId)
        });
        update sub;

        AsyncApexJob job = runJobAs(RspTestUsers.rspUser(), new CandidateSubmissionEmailQueueable(new Set<Id>{ sub.Id }, 3));
        System.assertEquals('Completed', job.Status);
        System.assertEquals(0, job.NumberOfErrors);
    }

    @isTest
    static void testExecuteWithoutDocsRetry() {
        Candidate_Submission__c sub = new Candidate_Submission__c();
        insert sub; // No docs linked to this one
        AsyncApexJob job = runJobAs(RspTestUsers.rspUser(), new CandidateSubmissionEmailQueueable(new Set<Id>{ sub.Id }));
        System.assertEquals('Completed', job.Status, 'A submission still waiting for documents must not fail the job');
        System.assertEquals(0, job.NumberOfErrors);
    }
}
