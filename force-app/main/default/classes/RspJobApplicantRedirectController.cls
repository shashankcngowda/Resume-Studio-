public with sharing class RspJobApplicantRedirectController {

    public Id jobApplicantId { get; set; }

    public RspJobApplicantRedirectController() {
        // Read the job applicant id from URL param
        this.jobApplicantId = (Id) ApexPages.currentPage()
                                            .getParameters()
                                            .get('id');
    }

    /** URL of Resume Studio for the Job Applicant's candidate, or null (with a page message) when it can't be resolved. */
    public String targetUrl {
        get {
            if (targetUrl == null) {
                PageReference pr = redirect();
                targetUrl = (pr == null) ? '' : pr.getUrl();
            }
            return targetUrl;
        }
        private set;
    }

    public PageReference redirect() {
        if (this.jobApplicantId == null) {
            ApexPages.addMessage(
                new ApexPages.Message(ApexPages.Severity.ERROR, 'No Job Applicant ID provided.')
            );
            return null;
        }

        try {
            // Fetch the Candidate (Contact) lookup from Job Applicant
            // IMPORTANT: Replace 'Candidate__c' with your actual field API name
            RSP_Field_Mapping__mdt m = RspLayoutController.getMapping();
            String objName = ResumeStudioConfig.getJobApplicantObjectName();
            String configuredCandField = (m != null && String.isNotBlank(m.Job_Applicant_Candidate_Field__c)) ? m.Job_Applicant_Candidate_Field__c : 'Candidate__c';
            // getSafeField only returns a field that exists on the object in the Schema describe
            String fldName = ResumeStudioConfig.isObjectAvailable(objName)
                ? ResumeStudioConfig.getSafeField(objName, configuredCandField) : null;
            if (fldName == null) {
                throw new IllegalArgumentException('Job Applicant mapping is not valid in this org: ' + objName + '.' + configuredCandField);
            }

            String query = 'SELECT ' + String.escapeSingleQuotes(fldName) + ' FROM ' + String.escapeSingleQuotes(objName)
                + ' WHERE Id = :jobApplicantId LIMIT 1';
            SObject ja = Database.query(query, AccessLevel.USER_MODE);

            Id candidateId = (Id) ja.get(fldName);

            if (candidateId == null) {
                ApexPages.addMessage(
                    new ApexPages.Message(ApexPages.Severity.ERROR,
                        'This Job Applicant has no linked Candidate. Please set the Candidate field first.')
                );
                return null;
            }

            // Redirect to the existing Resume Studio VF page with the Contact Id
            PageReference pr = Page.RspLayoutFullPage;
            pr.getParameters().put('id', candidateId);
            pr.getParameters().put('jobApplicantId', this.jobApplicantId);
            pr.setRedirect(true);
            return pr;

        } catch (Exception e) {
            ApexPages.addMessage(
                new ApexPages.Message(ApexPages.Severity.ERROR, 'Error: ' + e.getMessage())
            );
            return null;
        }
    }
}