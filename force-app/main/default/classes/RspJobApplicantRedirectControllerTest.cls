@isTest
public class RspJobApplicantRedirectControllerTest {

    /** "Job Applicant" is modelled by the packaged Candidate_Submission__c (lookup Candidate__c -> Contact). */
    private static void useSubmissionAsJobApplicant() {
        Resume_Studio_Object_Config__mdt s = new Resume_Studio_Object_Config__mdt();
        s.Job_Applicant_Object_API_Name__c = 'Candidate_Submission__c';
        ResumeStudioConfig.mockSettings = s;
    }

    private static RspJobApplicantRedirectController controllerFor(Id jobApplicantId) {
        PageReference pr = Page.RspJobApplicantRedirect;
        if (jobApplicantId != null) pr.getParameters().put('id', jobApplicantId);
        Test.setCurrentPage(pr);
        return new RspJobApplicantRedirectController();
    }

    @isTest
    static void testRedirectNoParam() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            RspJobApplicantRedirectController ctrl = controllerFor(null);
            PageReference result = ctrl.redirect();
            String url = ctrl.targetUrl;
            Test.stopTest();

            System.assertEquals(null, result, 'Should return null when no jobApplicantId provided');
            System.assertEquals('', url, 'No redirect URL without an id');
            System.assert(ApexPages.hasMessages(ApexPages.Severity.ERROR), 'An error message should be shown');
        }
    }

    @isTest
    static void testRedirectSuccess() {
        useSubmissionAsJobApplicant();
        Contact candidate = new Contact(LastName = 'Redirect Candidate');
        insert candidate;
        Candidate_Submission__c ja = new Candidate_Submission__c(Candidate__c = candidate.Id);
        insert ja;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            RspJobApplicantRedirectController ctrl = controllerFor(ja.Id);
            PageReference result = ctrl.redirect();
            String url = ctrl.targetUrl;
            Test.stopTest();

            System.assertNotEquals(null, result, 'Should redirect to Resume Studio');
            System.assertEquals(candidate.Id, (Id) result.getParameters().get('id'), 'Redirect carries the candidate Id');
            System.assertEquals(ja.Id, (Id) result.getParameters().get('jobApplicantId'));
            System.assert(result.getRedirect(), 'Must be a client redirect');
            System.assert(url.toLowerCase().contains('rsplayoutfullpage'), 'targetUrl points at Resume Studio: ' + url);
        }
    }

    @isTest
    static void testRedirectNoCandidate() {
        useSubmissionAsJobApplicant();
        Candidate_Submission__c ja = new Candidate_Submission__c();
        insert ja;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            RspJobApplicantRedirectController ctrl = controllerFor(ja.Id);
            String url = ctrl.targetUrl;
            Test.stopTest();

            System.assertEquals('', url, 'No redirect when the Job Applicant has no candidate');
            System.assert(ApexPages.hasMessages(ApexPages.Severity.ERROR), 'User is told to set the Candidate field');
        }
    }
}
