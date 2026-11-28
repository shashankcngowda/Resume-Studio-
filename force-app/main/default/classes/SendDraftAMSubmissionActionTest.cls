@IsTest
private class SendDraftAMSubmissionActionTest {

    private static Candidate_Submission__c createSubmission() {
        Account testAcc = new Account(Name = 'Test Account');
        insert testAcc;

        Contact testContact = new Contact(LastName = 'Test Contact', AccountId = testAcc.Id, Email = 'test@example.com');
        insert testContact;

        Candidate_Submission__c testSub = new Candidate_Submission__c(
            Candidate__c = testContact.Id,
            Approval_Status__c = 'Draft'
        );
        insert testSub;
        return testSub;
    }

    @IsTest
    static void testSendDraftEmails() {
        Candidate_Submission__c testSub = createSubmission();
        EmailMessage draftEmail;

        System.runAs(RspTestUsers.rspUser()) {
            // Draft emails are private to their creator, so the reviewer saves and sends their own draft
            draftEmail = new EmailMessage(
                RelatedToId = testSub.Id,
                Status = '5', // Draft
                ToAddress = 'test@example.com',
                Subject = 'Test Draft Subject',
                HtmlBody = '<p>Test Draft Body</p>'
            );
            insert draftEmail;
            System.assertEquals(1, [SELECT COUNT() FROM EmailMessage WHERE Id = :draftEmail.Id WITH USER_MODE], 'Creator can see the draft');

            Test.startTest();
            SendDraftAMSubmissionAction.sendDraftEmails(new List<Id>{ testSub.Id });
            Test.stopTest();

            // Verify the Draft email was deleted (checked as the creator, who can see drafts)
            System.assertEquals(0, [SELECT COUNT() FROM EmailMessage WHERE Id = :draftEmail.Id WITH USER_MODE], 'Draft email should be deleted after sending.');
        }

        // Verify the sent copy was logged and the Candidate Submission status was updated
        EmailMessage sent = [SELECT Subject, Status FROM EmailMessage WHERE RelatedToId = :testSub.Id WITH USER_MODE LIMIT 1];
        System.assertEquals('Test Draft Subject', sent.Subject);
        System.assertEquals('3', sent.Status, 'The draft should be re-logged as sent');
        Candidate_Submission__c updatedSub = [SELECT Id, Approval_Status__c FROM Candidate_Submission__c WHERE Id = :testSub.Id WITH SYSTEM_MODE];
        System.assertEquals('Submitted to Account manager', updatedSub.Approval_Status__c, 'Submission status should be updated.');
    }

    @IsTest
    static void testSendDraftEmails_NoDrafts() {
        Candidate_Submission__c testSub = createSubmission();
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            SendDraftAMSubmissionAction.sendDraftEmails(new List<Id>());
            SendDraftAMSubmissionAction.sendDraftEmails(null);
            SendDraftAMSubmissionAction.sendDraftEmails(new List<Id>{ testSub.Id });
            Test.stopTest();
        }
        System.assertEquals('Draft', [SELECT Approval_Status__c FROM Candidate_Submission__c WHERE Id = :testSub.Id WITH SYSTEM_MODE].Approval_Status__c,
            'Without a draft email the submission is left untouched');
        System.assertEquals(0, [SELECT COUNT() FROM EmailMessage WHERE RelatedToId = :testSub.Id WITH USER_MODE]);
    }
}
