/**
 * Behavioural tests for CandidateSubmissionController.
 *
 * External ATS objects (Job__c, Job_Applicant__c, ...) are not available in the
 * packaging org, so the configurable object/field names in Resume_Studio_Object_Config__mdt
 * are pointed at standard or packaged objects instead:
 *   - "Job"           -> Contact (AccountId = job account, Title = job type)
 *   - "Job Applicant" -> Candidate_Submission__c (Candidate__c, Account__c, Account_Manager__c)
 */
@isTest
private class CandidateSubmissionControllerTest3 {

    private static final String PERM_PROTOCOL = 'Permanent protocol text';

    @testSetup
    static void setup() {
        Account acc = new Account(Name = 'Setup Account', Submission_Protocol_Perm__c = PERM_PROTOCOL,
                                  Submission_Protocol_Temp__c = 'Temporary protocol text');
        insert acc;
        insert new List<Contact>{
            new Contact(FirstName = 'Jane', LastName = 'Candidate3', Email = 'jane.c3@example.com',
                        AccountId = acc.Id, Last_Resume_Template__c = 'tmpl7'),
            new Contact(FirstName = 'Alice', LastName = 'Manager3', Email = 'alice.m3@example.com')
        };
    }

    // ── helpers ──────────────────────────────────────────────────────────────

    private static Contact cand() {
        return [SELECT Id, AccountId, Name FROM Contact WHERE LastName = 'Candidate3' WITH USER_MODE LIMIT 1];
    }

    private static Contact manager() {
        return [SELECT Id, Name, Email FROM Contact WHERE LastName = 'Manager3' WITH USER_MODE LIMIT 1];
    }

    private static Account setupAccount() {
        return [SELECT Id, Name FROM Account WHERE Name = 'Setup Account' WITH USER_MODE LIMIT 1];
    }

    /** "Job" is modelled by Contact: AccountId = job account, Title = job type. */
    private static Resume_Studio_Object_Config__mdt baseConfig() {
        Resume_Studio_Object_Config__mdt s = new Resume_Studio_Object_Config__mdt();
        s.Job_Object_API_Name__c = 'Contact';
        s.Job_Account_Lookup_API_Name__c = 'AccountId';
        s.Job_Type_Field_API_Name__c = 'Title';
        ResumeStudioConfig.mockSettings = s;
        return s;
    }

    /** "Job Applicant" is modelled by Candidate_Submission__c. */
    private static Resume_Studio_Object_Config__mdt jobApplicantIsSubmissionConfig() {
        Resume_Studio_Object_Config__mdt s = baseConfig();
        s.Job_Applicant_Object_API_Name__c = 'Candidate_Submission__c';
        s.Job_App_Account_Manager_Field__c = 'Account_Manager__c';
        s.Job_App_Hiring_Manager_Field__c = 'LastModifiedById';
        s.Job_App_Client_Recruiter_Field__c = 'CreatedById';
        return s;
    }

    private static Id templateRecordTypeId() {
        return Schema.SObjectType.Candidate_Submission__c.getRecordTypeInfosByDeveloperName()
            .get('Submission_Template').getRecordTypeId();
    }

    private static Candidate_Submission__c newTemplate(String json, String mode, Id accountId) {
        return new Candidate_Submission__c(RecordTypeId = templateRecordTypeId(), Template_Name__c = 'Tmpl ' + mode,
                                           Stage_Config_JSON__c = json, Default_Attachment_Mode__c = mode,
                                           Account__c = accountId);
    }

    private static Id newFile(String title, String path, String body, Id linkTo) {
        ContentVersion cv = new ContentVersion(Title = title, PathOnClient = path,
                                               VersionData = Blob.valueOf(body), IsMajorVersion = true);
        insert cv;
        Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE].ContentDocumentId;
        if (linkTo != null) {
            insert new ContentDocumentLink(ContentDocumentId = docId, LinkedEntityId = linkTo,
                                           ShareType = 'V', Visibility = 'AllUsers');
        }
        return docId;
    }

    private static String fileTitle(String docId) {
        return [SELECT Title FROM ContentVersion WHERE ContentDocumentId = :docId AND IsLatest = true WITH USER_MODE].Title;
    }

    private static Integer linkCount(Id docId, Id entityId) {
        return [SELECT COUNT() FROM ContentDocumentLink WHERE ContentDocumentId = :docId AND LinkedEntityId = :entityId WITH USER_MODE];
    }

    private static Candidate_Submission__c newDraft(Id candidateId) {
        Candidate_Submission__c s = new Candidate_Submission__c(Candidate__c = candidateId, Approval_Status__c = 'Draft');
        insert s;
        return s;
    }

    /** First active, non-draft Approval_Status__c value in this org. */
    private static String submittedStatus() {
        for (Schema.PicklistEntry pe : Candidate_Submission__c.Approval_Status__c.getDescribe().getPicklistValues()) {
            if (pe.isActive() && pe.getValue() != 'Draft') return pe.getValue();
        }
        return null;
    }

    private static Integer stageMdtCount() {
        return [SELECT Id FROM Candidate_Stage_Config__mdt WITH USER_MODE].size();
    }

    private static String b64(String s) {
        return EncodingUtil.base64Encode(Blob.valueOf(s));
    }

    /** User with the packaged permission sets: the controller runs in USER_MODE (CRUD/FLS enforced). */
    private static User rspUser() {
        return RspTestUsers.rspUser();
    }

    // ── getInitialData / getInitialDataWithJobApplicant ──────────────────────

    @isTest
    static void initDataFromJobApplicantRecordResolvesPeopleProtocolAndExistingSubmission() {
        Resume_Studio_Object_Config__mdt s = jobApplicantIsSubmissionConfig();
        s.Job_Applicant_Lookup_API_Name__c = 'Id';
        s.Enable_Protocol_Display__c = true;
        Contact c = cand();
        Contact am = manager();
        Candidate_Submission__c ja = new Candidate_Submission__c(Candidate__c = c.Id, Account__c = c.AccountId,
            Account_Manager__c = am.Id, Approval_Status__c = submittedStatus());
        insert ja;

        CandidateSubmissionController.InitData d;
        System.runAs(rspUser()) {
            Test.startTest();
            d = CandidateSubmissionController.getInitialDataWithJobApplicant(ja.Id, null, null);
            Test.stopTest();
        }

        Assert.areEqual(c.Id, d.candidateId);
        Assert.areEqual(ja.Id, d.jobApplicantId);
        Assert.areEqual(c.AccountId, d.accountId);
        Assert.areEqual(am.Id, d.jobApplicantAccountManagerId);
        Assert.areEqual(am.Name, d.jobApplicantAccountManagerName);
        Assert.areEqual(am.Email, d.jobApplicantAccountManagerEmail);
        Assert.areEqual(UserInfo.getUserId(), d.jobApplicantHiringManagerId);
        Assert.areEqual(UserInfo.getName(), d.jobApplicantHiringManagerName);
        Assert.areEqual(UserInfo.getUserId(), d.jobApplicantClientRecruiterId);
        Assert.areEqual(UserInfo.getUserEmail(), d.jobApplicantClientRecruiterEmail);
        Assert.areEqual('tmpl7', d.lastResumeTemplateId);
        Assert.isTrue(d.hasExistingSubmission, 'A non-draft submission exists for this job applicant');
        Assert.areEqual(PERM_PROTOCOL, d.protocolText, 'No job type means the permanent protocol applies');
        Assert.isNotNull(d.submissionStages);
    }

    @isTest
    static void initDataFromContactUsesSpecificJobApplicantButKeepsContactAccount() {
        jobApplicantIsSubmissionConfig();
        Contact c = cand();
        Account other = new Account(Name = 'Other Account');
        insert other;
        Candidate_Submission__c ja = new Candidate_Submission__c(Candidate__c = c.Id, Account__c = other.Id);
        insert ja;

        CandidateSubmissionController.InitData d;
        System.runAs(rspUser()) {
            Test.startTest();
            d = CandidateSubmissionController.getInitialDataWithJobApplicant(c.Id, 'Contact', ja.Id);
            Test.stopTest();
        }

        Assert.areEqual(c.Id, d.candidateId);
        Assert.areEqual(ja.Id, d.jobApplicantId);
        Assert.areEqual(c.AccountId, d.accountId, 'Contact account must not be overridden by the job applicant');
        Assert.isNull(d.jobApplicantAccountManagerId, 'No account manager on the job applicant');
        Assert.areEqual(UserInfo.getUserId(), d.jobApplicantHiringManagerId);
        Assert.isNull(d.protocolText, 'Protocol display is disabled');
    }

    @isTest
    static void initDataFallsBackToContactAccountManager() {
        Resume_Studio_Object_Config__mdt s = baseConfig();
        s.Job_Applicant_Object_API_Name__c = 'Contact';
        s.Job_App_Account_Manager_Field__c = 'ReportsToId';
        Contact c = cand();
        Contact am = manager();
        update new Contact(Id = c.Id, ReportsToId = am.Id);

        CandidateSubmissionController.InitData d;
        System.runAs(rspUser()) {
            Test.startTest();
            d = CandidateSubmissionController.getInitialData(c.Id, 'Contact');
            Test.stopTest();
        }

        Assert.isNull(d.jobApplicantId);
        Assert.areEqual(am.Id, d.jobApplicantAccountManagerId);
        Assert.areEqual(am.Name, d.jobApplicantAccountManagerName);
        Assert.areEqual(am.Email, d.jobApplicantAccountManagerEmail);
    }

    @isTest
    static void initDataWithoutAccountOrJobUsesDefaultStages() {
        baseConfig();
        Contact loner = new Contact(LastName = 'NoAccount3');
        insert loner;

        CandidateSubmissionController.InitData d;
        System.runAs(rspUser()) {
            Test.startTest();
            d = CandidateSubmissionController.getInitialData(loner.Id, null);
            Test.stopTest();
        }

        Assert.areEqual(loner.Id, d.candidateId);
        Assert.isNull(d.accountId);
        Assert.isFalse(d.submissionStages.isEmpty(), 'Default stages are always returned');
        for (CandidateSubmissionController.SubmissionStageWrapper st : d.submissionStages) {
            Assert.isFalse(st.stageKey.containsIgnoreCase('Skill'), 'Skill stages are hidden without a job');
            Assert.isTrue(st.isActive);
        }
        if (stageMdtCount() == 0) {
            Assert.areEqual(5, d.submissionStages.size(), 'Hard-coded fallback stages');
            Assert.areEqual('Resume', d.submissionStages[0].stageKey);
            Assert.isTrue(d.submissionStages[0].isRequired);
            Assert.isFalse(d.submissionStages[1].isRequired);
        }
    }

    @isTest
    static void initDataRejectsInvalidInput() {
        jobApplicantIsSubmissionConfig();
        Contact c = cand();
        Contact gone = new Contact(LastName = 'Gone3');
        insert gone;
        delete gone;
        Candidate_Submission__c jaNoCandidate = new Candidate_Submission__c(Account__c = c.AccountId);
        insert jaNoCandidate;

        Integer failures = 0;
        System.runAs(rspUser()) {
            try { CandidateSubmissionController.getInitialData(c.Id, 'Opportunity'); }
            catch (AuraHandledException e) { failures++; }
            try { CandidateSubmissionController.getInitialData(gone.Id, 'Contact'); }
            catch (AuraHandledException e) { failures++; }
            try { CandidateSubmissionController.getInitialData(jaNoCandidate.Id, null); }
            catch (AuraHandledException e) { failures++; }

            Resume_Studio_Object_Config__mdt s = baseConfig();
            s.Job_Applicant_Object_API_Name__c = 'Missing_Applicant_Obj__c';
            try { CandidateSubmissionController.getInitialData(c.Id, 'Missing_Applicant_Obj__c'); }
            catch (AuraHandledException e) { failures++; }
        }

        Assert.areEqual(4, failures, 'Unsupported object, missing contact, applicant without candidate '
            + 'and unavailable applicant object must each raise AuraHandledException');
    }

    // ── getSubmissionTemplateContext ─────────────────────────────────────────

    @isTest
    static void templateContextResolvesAccountLookupTemplate() {
        baseConfig();
        Candidate_Submission__c tmpl = newTemplate(
            '[{&quot;stageKey&quot;:&quot;Resume&quot;,&quot;isRequired&quot;:true,&quot;stageIndex&quot;:1,'
            + '&quot;documentCount&quot;:2},{&quot;stageKey&quot;:&quot;Review&quot;},'
            + '{&quot;stageKey&quot;:&quot;Credentials&quot;,&quot;isActive&quot;:false}]', 'Merge', null);
        insert tmpl;
        Account acc = new Account(Name = 'Lookup Tmpl Account', Submission_Template__c = tmpl.Id);
        insert acc;

        System.runAs(rspUser()) {
        Test.startTest();
        CandidateSubmissionController.TemplateContext ctx =
            CandidateSubmissionController.getSubmissionTemplateContext(null, acc.Id);
        Test.stopTest();

        Assert.areEqual('Merge', ctx.defaultAttachmentMode);
        Assert.isNotNull(ctx.stages);
        for (CandidateSubmissionController.SubmissionStageWrapper st : ctx.stages) {
            Assert.areNotEqual('Review', st.stageKey, 'Review is never a wizard stage');
        }
        }
    }

    @isTest
    static void templateContextWalksParentAndGrandparentAccounts() {
        baseConfig();
        Candidate_Submission__c tmplTemp = newTemplate('[{"stageKey":"Review"}]', 'Separate', null);
        Candidate_Submission__c tmplPerm = newTemplate('[{"stageKey":"Review"}]', 'Merge', null);
        insert new List<Candidate_Submission__c>{ tmplTemp, tmplPerm };

        Account gp = new Account(Name = 'GP3', Temporary_Submission_Template__c = tmplTemp.Id);
        insert gp;
        Account parent = new Account(Name = 'Parent3', ParentId = gp.Id);
        Account parent2 = new Account(Name = 'Parent3b', Submission_Template__c = tmplPerm.Id);
        insert new List<Account>{ parent, parent2 };
        Account child = new Account(Name = 'Child3', ParentId = parent.Id);
        Account child2 = new Account(Name = 'Child3b', ParentId = parent2.Id);
        insert new List<Account>{ child, child2 };

        System.runAs(rspUser()) {
        Test.startTest();
        CandidateSubmissionController.TemplateContext fromGrandparent =
            CandidateSubmissionController.getSubmissionTemplateContext(null, child.Id);
        CandidateSubmissionController.TemplateContext fromParent =
            CandidateSubmissionController.getSubmissionTemplateContext(null, child2.Id);
        Test.stopTest();

        Assert.areEqual('Separate', fromGrandparent.defaultAttachmentMode,
            'Grandparent temporary template is used as fallback for a permanent lookup');
        Assert.areEqual('Merge', fromParent.defaultAttachmentMode);
        }
    }

    @isTest
    static void templateContextUsesLegacyAccountTemplateRecord() {
        baseConfig();
        Account acc = new Account(Name = 'Legacy3');
        insert acc;
        insert newTemplate('[{"stageKey":"Review"}]', 'Separate', acc.Id);

        System.runAs(rspUser()) {
        Test.startTest();
        CandidateSubmissionController.TemplateContext ctx =
            CandidateSubmissionController.getSubmissionTemplateContext(null, acc.Id);
        Test.stopTest();

        Assert.areEqual('Separate', ctx.defaultAttachmentMode);
        Assert.areEqual(stageMdtCount(), ctx.stages.size(), 'Unknown stage keys fall back to the MDT stage list');
        }
    }

    @isTest
    static void templateContextInvalidJsonFallsBackToMdtStages() {
        baseConfig();
        Candidate_Submission__c tmpl = newTemplate('not valid json', 'Merge', null);
        insert tmpl;
        Account acc = new Account(Name = 'BadJson3', Submission_Template__c = tmpl.Id);
        insert acc;

        System.runAs(rspUser()) {
        Test.startTest();
        CandidateSubmissionController.TemplateContext ctx =
            CandidateSubmissionController.getSubmissionTemplateContext(null, acc.Id);
        Test.stopTest();

        Assert.areEqual('Merge', ctx.defaultAttachmentMode);
        Assert.areEqual(stageMdtCount(), ctx.stages.size());
        }
    }

    @isTest
    static void templateContextUsesUnifiedJobTemplate() {
        baseConfig();
        Candidate_Submission__c tmplTemp = newTemplate('[{"stageKey":"Review","stageIndex":1}]', 'Separate', null);
        Candidate_Submission__c tmplPerm = newTemplate('[{"stageKey":"Review","stageIndex":1}]', 'Merge', null);
        insert new List<Candidate_Submission__c>{ tmplTemp, tmplPerm };
        Account jobAcc = new Account(Name = 'JobAcc3', Temporary_Submission_Template__c = tmplTemp.Id,
                                     Submission_Template__c = tmplPerm.Id);
        insert jobAcc;
        Contact job = new Contact(LastName = 'Job3', AccountId = jobAcc.Id, Title = 'Contract Full Time');
        insert job;

        System.runAs(rspUser()) {
        Test.startTest();
        CandidateSubmissionController.TemplateContext ctx =
            CandidateSubmissionController.getSubmissionTemplateContext(job.Id, jobAcc.Id);
        Test.stopTest();

        Assert.areEqual('Separate', ctx.defaultAttachmentMode, 'Contract job must use the temporary template');
        Assert.isNotNull(ctx.stages);
        }
    }

    @isTest
    static void templateContextPicksTemplateByJobTypeForGivenAccount() {
        baseConfig();
        Candidate_Submission__c tmplTemp = newTemplate('[{"stageKey":"Review"}]', 'Separate', null);
        Candidate_Submission__c tmplPerm = newTemplate('[{"stageKey":"Review"}]', 'Merge', null);
        insert new List<Candidate_Submission__c>{ tmplTemp, tmplPerm };
        Account acc = new Account(Name = 'ClientAcc3', Temporary_Submission_Template__c = tmplTemp.Id,
                                  Submission_Template__c = tmplPerm.Id);
        Account jobAcc = new Account(Name = 'NoTmplJobAcc3');
        insert new List<Account>{ acc, jobAcc };
        Contact tempJob = new Contact(LastName = 'TempJob3', AccountId = jobAcc.Id, Title = 'Per Diem / PRN');
        Contact permJob = new Contact(LastName = 'PermJob3', AccountId = jobAcc.Id, Title = 'Permanent Full Time');
        insert new List<Contact>{ tempJob, permJob };

        System.runAs(rspUser()) {
        Test.startTest();
        CandidateSubmissionController.TemplateContext tempCtx =
            CandidateSubmissionController.getSubmissionTemplateContext(tempJob.Id, acc.Id);
        CandidateSubmissionController.TemplateContext permCtx =
            CandidateSubmissionController.getSubmissionTemplateContext(permJob.Id, acc.Id);
        Test.stopTest();

        Assert.areEqual('Separate', tempCtx.defaultAttachmentMode);
        Assert.areEqual('Merge', permCtx.defaultAttachmentMode);
        }
    }

    @isTest
    static void templateContextFallsBackToJobsOwnAccount() {
        baseConfig();
        // Stage keys that match no configured stage, so the unified resolver yields nothing
        Candidate_Submission__c lookupTmpl = newTemplate('[{"stageKey":"Legacy_Stage_X"}]', 'Merge', null);
        insert lookupTmpl;
        Account emptyAcc = new Account(Name = 'EmptyAcc3');
        Account jobAccLookup = new Account(Name = 'JobAccLookup3', Submission_Template__c = lookupTmpl.Id);
        Account jobAccLegacy = new Account(Name = 'JobAccLegacy3');
        insert new List<Account>{ emptyAcc, jobAccLookup, jobAccLegacy };
        insert newTemplate('[{"stageKey":"Legacy_Stage_X"}]', 'Separate', jobAccLegacy.Id);
        Contact job1 = new Contact(LastName = 'JobL3', AccountId = jobAccLookup.Id);
        Contact job2 = new Contact(LastName = 'JobG3', AccountId = jobAccLegacy.Id);
        insert new List<Contact>{ job1, job2 };

        System.runAs(rspUser()) {
        Test.startTest();
        CandidateSubmissionController.TemplateContext viaLookup =
            CandidateSubmissionController.getSubmissionTemplateContext(job1.Id, emptyAcc.Id);
        CandidateSubmissionController.TemplateContext viaLegacy =
            CandidateSubmissionController.getSubmissionTemplateContext(job2.Id, emptyAcc.Id);
        CandidateSubmissionController.TemplateContext none =
            CandidateSubmissionController.getSubmissionTemplateContext(null, emptyAcc.Id);
        Test.stopTest();

        Assert.areEqual('Merge', viaLookup.defaultAttachmentMode);
        Assert.areEqual('Separate', viaLegacy.defaultAttachmentMode);
        Assert.isNull(none.defaultAttachmentMode, 'Account without any template has no attachment mode');
        }
    }

    // ── metadata-driven getters ──────────────────────────────────────────────

    @isTest
    static void licenseQuestionsMirrorActiveMetadata() {
        Integer expected = [SELECT Id FROM License_Question__mdt WHERE Is_Active__c = true WITH USER_MODE].size();
        System.runAs(rspUser()) {
        Test.startTest();
        List<CandidateSubmissionController.LicenseQuestionWrapper> qs = CandidateSubmissionController.getLicenseQuestions();
        Test.stopTest();
        Assert.areEqual(expected, qs.size());
        }
    }

    @isTest
    static void confidentialFieldsAndSave() {
        Contact c = cand();
        Integer expected = [SELECT Id FROM Candidate_Confidential_Field__mdt WHERE Stage_Key__c = 'ConfidentialInfo' WITH USER_MODE].size();

        System.runAs(rspUser()) {
        Test.startTest();
        List<Map<String, Object>> fields = CandidateSubmissionController.getConfidentialFields(c.Id, null);
        CandidateSubmissionController.saveConfidentialInfo(c.Id, new Map<String, Object>{
            'Birthdate' => '1990-05-17', 'Title' => 'Registered Nurse', 'Not_A_Real_Field__c' => 'x'
        });
        Test.stopTest();

        Assert.areEqual(expected, fields.size());
        Contact after = [SELECT Birthdate, Title FROM Contact WHERE Id = :c.Id WITH USER_MODE];
        Assert.areEqual(Date.newInstance(1990, 5, 17), after.Birthdate);
        Assert.areEqual('Registered Nurse', after.Title);

        CandidateSubmissionController.saveConfidentialInfo(c.Id, new Map<String, Object>{ 'Birthdate' => 'not-a-date' });
        Assert.areEqual(Date.newInstance(1990, 5, 17), [SELECT Birthdate FROM Contact WHERE Id = :c.Id WITH USER_MODE].Birthdate,
            'An unparsable date is ignored instead of wiping the value');
        }
    }

    @isTest
    static void confidentialPdfReplacesOldDocumentAndPreview() {
        Contact c = cand();
        Candidate_Submission__c sub = newDraft(c.Id);
        Id oldDoc = newFile('ConfidentialInfo', 'ConfidentialInfo.pdf', 'old', sub.Id);
        Attachment preview = new Attachment(ParentId = sub.Id, Name = 'InlinePreview_' + oldDoc + '.pdf', Body = Blob.valueOf('p'));
        insert preview;

        System.runAs(rspUser()) {
        Test.startTest();
        Map<String, Id> res = CandidateSubmissionController.generateConfidentialInfoPdf(c.Id, sub.Id, '', oldDoc);
        Map<String, Id> noSub = CandidateSubmissionController.generateConfidentialInfoPdf(c.Id, null, 'SSN_Stage', null);
        Test.stopTest();

        Id newDoc = res.get('contentDocumentId');
        Assert.areNotEqual(oldDoc, newDoc);
        Assert.areEqual(0, [SELECT COUNT() FROM ContentDocument WHERE Id = :oldDoc WITH USER_MODE]);
        Assert.areEqual(0, [SELECT COUNT() FROM Attachment WHERE Id = :preview.Id WITH USER_MODE]);
        Assert.areEqual(1, linkCount(newDoc, sub.Id));
        Assert.areEqual('ConfidentialInfo.pdf', [SELECT Title FROM ContentDocument WHERE Id = :newDoc WITH USER_MODE].Title);
        Assert.areEqual('SSN_Stage.pdf', [SELECT Title FROM ContentDocument WHERE Id = :noSub.get('contentDocumentId') WITH USER_MODE].Title);
        }
    }

    // ── documents ────────────────────────────────────────────────────────────

    @isTest
    static void candidateDocumentsDeriveExtensionFromContentType() {
        Contact c = cand();
        Candidate_Submission__c sub = newDraft(c.Id);
        Id fileId = newFile('Resume File', 'Resume File.PDF', 'r', c.Id);
        // same file linked to the submission as well must only be listed once
        insert new ContentDocumentLink(ContentDocumentId = fileId, LinkedEntityId = sub.Id, ShareType = 'V');
        Map<String, String> typeByName = new Map<String, String>{
            'pdfdoc' => 'application/pdf', 'pngdoc' => 'image/png', 'jpgdoc' => 'image/jpeg', 'gifdoc' => 'image/gif',
            'worddoc' => 'application/msword', 'xlsdoc' => 'application/vnd.ms-excel', 'txtdoc' => 'text/plain',
            'zipdoc' => 'application/zip', 'blankdoc' => null
        };
        List<Attachment> atts = new List<Attachment>();
        for (String n : typeByName.keySet()) {
            atts.add(new Attachment(ParentId = c.Id, Name = n, ContentType = typeByName.get(n), Body = Blob.valueOf(n)));
        }
        atts.add(new Attachment(ParentId = sub.Id, Name = 'Letter.DOCX', Body = Blob.valueOf('l')));
        insert atts;

        System.runAs(rspUser()) {
        Test.startTest();
        List<CandidateSubmissionController.DocumentWrapper> docs =
            CandidateSubmissionController.getCandidateDocuments(c.Id, null, sub.Id);
        List<CandidateSubmissionController.DocumentWrapper> none =
            CandidateSubmissionController.getCandidateDocuments(null, null, null);
        Test.stopTest();

        Map<String, String> extByTitle = new Map<String, String>();
        Integer fileRows = 0;
        for (CandidateSubmissionController.DocumentWrapper d : docs) {
            extByTitle.put(d.title, d.extension);
            if (d.sourceType == 'File') fileRows++;
        }
        Assert.areEqual(1, fileRows, 'A file linked to several entities is listed once');
        Assert.areEqual('pdf', extByTitle.get('Resume File'));
        Assert.areEqual('pdf', extByTitle.get('pdfdoc'));
        Assert.areEqual('png', extByTitle.get('pngdoc'));
        Assert.areEqual('jpg', extByTitle.get('jpgdoc'));
        Assert.areEqual('gif', extByTitle.get('gifdoc'));
        Assert.areEqual('docx', extByTitle.get('worddoc'));
        Assert.areEqual('xlsx', extByTitle.get('xlsdoc'));
        Assert.areEqual('txt', extByTitle.get('txtdoc'));
        Assert.areEqual('', extByTitle.get('zipdoc'));
        Assert.areEqual('', extByTitle.get('blankdoc'));
        Assert.areEqual('docx', extByTitle.get('Letter'));
        Assert.isTrue(none.isEmpty());
        }
    }

    @isTest
    static void referenceDocumentsCarryLinkedEntity() {
        Contact c = cand();
        Candidate_Reference__c ref = new Candidate_Reference__c(Candidate__c = c.Id);
        insert ref;
        Id fileId = newFile('Ref Letter', 'Ref Letter.pdf', 'x', ref.Id);
        insert new List<Attachment>{
            new Attachment(ParentId = ref.Id, Name = 'Signed.pdf', Body = Blob.valueOf('s')),
            new Attachment(ParentId = ref.Id, Name = 'Scan', ContentType = 'image/png', Body = Blob.valueOf('i'))
        };

        System.runAs(rspUser()) {
        Test.startTest();
        List<CandidateSubmissionController.DocumentWrapper> docs =
            CandidateSubmissionController.getReferenceDocuments(new List<Id>{ ref.Id });
        Test.stopTest();

        Assert.areEqual(3, docs.size());
        Map<String, CandidateSubmissionController.DocumentWrapper> byTitle = new Map<String, CandidateSubmissionController.DocumentWrapper>();
        for (CandidateSubmissionController.DocumentWrapper d : docs) {
            Assert.areEqual(ref.Id, d.linkedEntityId);
            byTitle.put(d.title, d);
        }
        Assert.areEqual(fileId, byTitle.get('Ref Letter').contentDocumentId);
        Assert.areEqual('File', byTitle.get('Ref Letter').sourceType);
        Assert.areEqual('pdf', byTitle.get('Signed').extension);
        Assert.areEqual('png', byTitle.get('Scan').extension);
        Assert.isTrue(CandidateSubmissionController.getReferenceDocuments(new List<Id>()).isEmpty());
        Assert.isTrue(CandidateSubmissionController.getReferenceDocuments(null).isEmpty());
        }
    }

    @isTest
    static void candidateReferencesMapEveryField() {
        jobApplicantIsSubmissionConfig();
        Contact c = cand();
        Contact other = manager();
        Candidate_Reference__c ref = new Candidate_Reference__c(
            Candidate__c = c.Id, Reference_First_Name__c = 'Rita', Reference_Last_Name__c = 'Ref',
            Reference_Email__c = 'rita@example.com', Length_Under_Supervision__c = '2 years',
            Supervision_Start_Date__c = Date.newInstance(2020, 1, 1), Supervision_End_Date__c = Date.newInstance(2022, 1, 1),
            Under_Supervision_Current__c = false, Candidate_Position_Title__c = 'RN',
            Position_Start_Date__c = Date.newInstance(2019, 6, 1), Position_End_Date__c = Date.newInstance(2022, 6, 1),
            Position_Current__c = true, Competence_Rating__c = 'Excellent', Strengths__c = 'Calm',
            Challenges__c = 'None', Would_Rehire__c = 'Yes', Notes__c = 'Great', Generated_Reference_File_Id__c = '069000000000001');
        insert new List<Candidate_Reference__c>{ ref, new Candidate_Reference__c(Candidate__c = other.Id) };
        Candidate_Submission__c ja = new Candidate_Submission__c(Candidate__c = c.Id);
        insert ja;

        System.runAs(rspUser()) {
        Test.startTest();
        List<CandidateSubmissionController.CandidateReferenceWrapper> rows =
            CandidateSubmissionController.getCandidateReferences(c.Id, null);
        List<CandidateSubmissionController.CandidateReferenceWrapper> viaApplicant =
            CandidateSubmissionController.getCandidateReferences(null, ja.Id);
        List<CandidateSubmissionController.CandidateReferenceWrapper> none =
            CandidateSubmissionController.getCandidateReferences(null, null);
        Test.stopTest();

        Assert.areEqual(1, rows.size(), 'Only the candidate\'s own references are returned');
        CandidateSubmissionController.CandidateReferenceWrapper r = rows[0];
        Assert.areEqual(ref.Id, r.referenceId);
        Assert.areEqual(c.Id, r.candidateId);
        Assert.areEqual('Rita', r.referenceFirstName);
        Assert.areEqual('Ref', r.referenceLastName);
        Assert.areEqual('rita@example.com', r.referenceEmail);
        Assert.areEqual('2 years', r.lengthUnderSupervision);
        Assert.areEqual(Date.newInstance(2020, 1, 1), r.supervisionStartDate);
        Assert.areEqual(Date.newInstance(2022, 1, 1), r.supervisionEndDate);
        Assert.isFalse(r.underSupervisionCurrent);
        Assert.areEqual('RN', r.candidatePositionTitle);
        Assert.areEqual(Date.newInstance(2019, 6, 1), r.positionStartDate);
        Assert.areEqual(Date.newInstance(2022, 6, 1), r.positionEndDate);
        Assert.isTrue(r.positionCurrent);
        Assert.areEqual('Excellent', r.competenceRating);
        Assert.areEqual('Calm', r.strengths);
        Assert.areEqual('None', r.challenges);
        Assert.areEqual('Yes', r.wouldRehire);
        Assert.areEqual('Great', r.notes);
        Assert.areEqual('069000000000001', r.generatedFileId);
        Assert.areEqual(1, viaApplicant.size(), 'Candidate is resolved through the job applicant');
        Assert.areEqual(ref.Id, viaApplicant[0].referenceId);
        Assert.isTrue(none.isEmpty());
        }
    }

    @isTest
    static void referencePdfIsGeneratedLinkedAndCached() {
        Contact c = cand();
        Candidate_Reference__c ref = new Candidate_Reference__c(Candidate__c = c.Id,
            Reference_First_Name__c = 'Mary Ann', Reference_Last_Name__c = 'O\'Neil');
        insert ref;

        System.runAs(rspUser()) {
        Test.startTest();
        CandidateSubmissionController.ReferencePdfResult first = CandidateSubmissionController.generateReferencePdf(ref.Id, null);
        CandidateSubmissionController.ReferencePdfResult cached = CandidateSubmissionController.generateReferencePdf(ref.Id, c.Id);
        CandidateSubmissionController.ReferencePdfResult separate = CandidateSubmissionController.generateReferencePdfNoLink(ref.Id, c.Id);
        Test.stopTest();

        Assert.areEqual('Reference_Mary Ann_O_Neil.pdf', first.fileName);
        Assert.areEqual(ref.Id, first.referenceId);
        Assert.areEqual(1, linkCount(first.contentDocumentId, ref.Id));
        Assert.areEqual(String.valueOf(first.contentDocumentId),
            [SELECT Generated_Reference_File_Id__c FROM Candidate_Reference__c WHERE Id = :ref.Id WITH USER_MODE].Generated_Reference_File_Id__c);
        Assert.areEqual(first.contentDocumentId, cached.contentDocumentId, 'Second call reuses the cached file');
        Assert.areNotEqual(first.contentDocumentId, separate.contentDocumentId, 'No-link mode always regenerates');
        Assert.areEqual(0, linkCount(separate.contentDocumentId, ref.Id), 'No-link mode does not attach to the reference');
        }
    }

    @isTest
    static void referencePdfRejectsInvalidReferences() {
        Candidate_Reference__c orphan = new Candidate_Reference__c(Reference_First_Name__c = 'No Candidate');
        Candidate_Reference__c gone = new Candidate_Reference__c(Candidate__c = cand().Id);
        insert new List<Candidate_Reference__c>{ orphan, gone };
        delete gone;

        Integer failures = 0;
        System.runAs(rspUser()) {
            try { CandidateSubmissionController.generateReferencePdf(null, null); } catch (AuraHandledException e) { failures++; }
            try { CandidateSubmissionController.generateReferencePdf(orphan.Id, null); } catch (AuraHandledException e) { failures++; }
            try { CandidateSubmissionController.generateReferencePdfNoLink(gone.Id, null); } catch (AuraHandledException e) { failures++; }
        }
        Assert.areEqual(3, failures);
        Assert.areEqual(0, [SELECT COUNT() FROM ContentVersion WITH USER_MODE], 'No file is created for invalid references');
    }

    @isTest
    static void combinedReferencePdfStoredOnSubmissionOrContact() {
        Contact c = cand();
        Candidate_Submission__c sub = newDraft(c.Id);
        Candidate_Reference__c ref = new Candidate_Reference__c(Candidate__c = c.Id);
        insert ref;
        List<Id> refIds = new List<Id>{ ref.Id };
        // A References.pdf saved by an older version as a classic attachment
        insert new Attachment(ParentId = sub.Id, Name = 'References.pdf', Body = Blob.valueOf('legacy'));

        System.runAs(rspUser()) {
        Test.startTest();
        Map<String, String> first = CandidateSubmissionController.generateCombinedReferencePdf(refIds, c.Id, sub.Id);
        Map<String, String> second = CandidateSubmissionController.generateCombinedReferencePdf(refIds, c.Id, sub.Id);
        Map<String, String> onContact = CandidateSubmissionController.generateCombinedReferencePdf(refIds, c.Id, null);
        Test.stopTest();

        Assert.areEqual('References.pdf', first.get('fileName'));
        Assert.isTrue(second.get('contentDocumentId').startsWith('069'), 'Stored as a File');
        Assert.areEqual('References.pdf', fileTitle(second.get('contentDocumentId')));
        Assert.areEqual(1, linkCount((Id) second.get('contentDocumentId'), sub.Id));
        Assert.areEqual(0, linkCount((Id) first.get('contentDocumentId'), sub.Id), 'The older PDF is replaced');
        Assert.areEqual(0, [SELECT COUNT() FROM Attachment WHERE ParentId = :sub.Id WITH USER_MODE], 'Older classic attachment is replaced; none are written');
        Assert.areEqual(1, linkCount((Id) onContact.get('contentDocumentId'), c.Id));

        Boolean threw = false;
        try { CandidateSubmissionController.generateCombinedReferencePdf(new List<Id>(), c.Id, null); }
        catch (AuraHandledException e) { threw = true; }
        Assert.isTrue(threw, 'Empty reference list is rejected');
        }
    }

    // ── uploads / links ──────────────────────────────────────────────────────

    @isTest
    static void uploadFileReplacesSameNamedAttachmentAndFile() {
        Contact c = cand();
        Attachment oldAtt = new Attachment(ParentId = c.Id, Name = 'cv.pdf', Body = Blob.valueOf('old'));
        insert oldAtt;
        Id oldFile = newFile('cv', 'cv.pdf', 'old file', c.Id);
        Id keepFile = newFile('other', 'other.pdf', 'keep', c.Id);

        System.runAs(rspUser()) {
        Test.startTest();
        String newId = CandidateSubmissionController.uploadFile(b64('new'), 'cv.pdf', 'application/pdf', c.Id);
        Test.stopTest();

        Assert.isTrue(newId.startsWith('069'), 'Stored as a File');
        ContentVersion created = [SELECT Title, VersionData FROM ContentVersion WHERE ContentDocumentId = :newId AND IsLatest = true WITH USER_MODE];
        Assert.areEqual('new', created.VersionData.toString());
        Assert.areEqual('cv.pdf', created.Title);
        Assert.areEqual(1, linkCount((Id) newId, c.Id));
        Assert.areEqual(0, [SELECT COUNT() FROM Attachment WHERE Id = :oldAtt.Id WITH USER_MODE]);
        Assert.areEqual(0, [SELECT COUNT() FROM ContentDocument WHERE Id = :oldFile WITH USER_MODE]);
        Assert.areEqual(1, [SELECT COUNT() FROM ContentDocument WHERE Id = :keepFile WITH USER_MODE]);

        Boolean threw = false;
        try { CandidateSubmissionController.uploadFile('', 'x.pdf', 'application/pdf', c.Id); }
        catch (AuraHandledException e) { threw = true; }
        Assert.isTrue(threw);
        }
    }

    @isTest
    static void inlinePreviewCreatesUpdatesAndPrunesPreviews() {
        Contact c = cand();
        Candidate_Submission__c sub = newDraft(c.Id);
        Id docId = newFile('Resume', 'Resume.pdf', 'v1', c.Id);
        Id deletedDoc = newFile('Gone', 'Gone.pdf', 'g', null);
        delete [SELECT Id FROM ContentDocument WHERE Id = :deletedDoc WITH USER_MODE];
        Attachment existing = new Attachment(ParentId = sub.Id, Name = 'Keep.pdf', Body = Blob.valueOf('k'));
        insert existing;
        Id latestVersion = [SELECT Id FROM ContentVersion WHERE ContentDocumentId = :docId AND IsLatest = true WITH USER_MODE].Id;

        System.runAs(rspUser()) {
        Test.startTest();
        String previewId = CandidateSubmissionController.createInlinePreviewAttachment(docId, sub.Id);
        String passthrough = CandidateSubmissionController.createInlinePreviewAttachment(existing.Id, sub.Id);
        Test.stopTest();

        Assert.areEqual(String.valueOf(latestVersion), previewId, 'A File is previewed through its latest version');
        Assert.areEqual(String.valueOf(existing.Id), passthrough, 'Attachments are already previewable');
        Assert.areEqual(1, [SELECT COUNT() FROM Attachment WITH USER_MODE], 'Previewing writes nothing');

        Integer failures = 0;
        try { CandidateSubmissionController.createInlinePreviewAttachment(null, sub.Id); } catch (AuraHandledException e) { failures++; }
        try { CandidateSubmissionController.createInlinePreviewAttachment(c.Id, sub.Id); } catch (AuraHandledException e) { failures++; }
        try { CandidateSubmissionController.createInlinePreviewAttachment(deletedDoc, sub.Id); } catch (AuraHandledException e) { failures++; }
        Assert.areEqual(3, failures);
        }
    }

    @isTest
    static void uploadAndLinkFileUnlinksStaleSubmissionCopy() {
        Contact c = cand();
        Candidate_Submission__c sub = newDraft(c.Id);

        System.runAs(rspUser()) {
        Test.startTest();
        Id firstDoc = CandidateSubmissionController.uploadAndLinkFile(b64('one'), 'BLS.pdf', 'application/pdf', c.Id, sub.Id);
        Id secondDoc = CandidateSubmissionController.uploadAndLinkFile(b64('two'), 'BLS.pdf', 'application/pdf', c.Id, sub.Id);
        Test.stopTest();

        Assert.areNotEqual(firstDoc, secondDoc);
        Assert.areEqual(0, linkCount(firstDoc, sub.Id), 'Older upload is unlinked from the submission');
        Assert.areEqual(1, linkCount(firstDoc, c.Id), 'Older upload stays on the contact');
        Assert.areEqual(1, linkCount(secondDoc, sub.Id));
        Assert.areEqual(1, linkCount(secondDoc, c.Id));

        Boolean threw = false;
        try { CandidateSubmissionController.uploadAndLinkFile(b64('x'), 'x.pdf', 'application/pdf', c.Id, null); }
        catch (AuraHandledException e) { threw = true; }
        Assert.isTrue(threw);
        }
    }

    @isTest
    static void uploadToSubmissionOnlyDoesNotTouchContact() {
        Contact c = cand();
        Candidate_Submission__c sub = newDraft(c.Id);

        System.runAs(rspUser()) {
        Test.startTest();
        Id firstDoc = CandidateSubmissionController.uploadToSubmissionOnly(b64('one'), 'ACLS', 'application/pdf', sub.Id);
        Id secondDoc = CandidateSubmissionController.uploadToSubmissionOnly(b64('two'), 'ACLS', 'application/pdf', sub.Id);
        Test.stopTest();

        Assert.areEqual(0, linkCount(firstDoc, sub.Id));
        Assert.areEqual(1, linkCount(secondDoc, sub.Id));
        Assert.areEqual(0, linkCount(secondDoc, c.Id));

        Boolean threw = false;
        try { CandidateSubmissionController.uploadToSubmissionOnly(b64('x'), '', 'application/pdf', sub.Id); }
        catch (AuraHandledException e) { threw = true; }
        Assert.isTrue(threw);
        }
    }

    @isTest
    static void linkExistingFileReplacesPreviousStageFile() {
        Contact c = cand();
        Candidate_Submission__c sub = newDraft(c.Id);
        Id oldStageDoc = newFile('Resume', 'Resume.pdf', 'old', sub.Id);
        Id sourceDoc = newFile('Jane CV', 'Jane CV.pdf', 'new', c.Id);
        Attachment att = new Attachment(ParentId = c.Id, Name = 'scan.jpg', Body = Blob.valueOf('img'));
        insert att;

        System.runAs(rspUser()) {
        Test.startTest();
        String linked = CandidateSubmissionController.linkExistingFileToSubmission(sourceDoc, sub.Id, 'Resume');
        String linkedAgain = CandidateSubmissionController.linkExistingFileToSubmission(sourceDoc, sub.Id, 'Resume');
        String copied = CandidateSubmissionController.linkExistingFileToSubmission(att.Id, sub.Id, 'Photo_ID');
        Test.stopTest();

        Assert.areEqual(String.valueOf(sourceDoc), linked);
        Assert.areEqual(linked, linkedAgain);
        Assert.areEqual(1, linkCount(sourceDoc, sub.Id), 'Linking twice does not duplicate the link');
        Assert.areEqual(0, linkCount(oldStageDoc, sub.Id), 'Previous file for the stage is unlinked');
        Assert.isTrue(copied.startsWith('069'), 'A classic attachment is copied to the submission as a File');
        Assert.areEqual('Photo_ID.jpg', fileTitle(copied));
        Assert.areEqual(1, linkCount((Id) copied, sub.Id));

        Integer failures = 0;
        try { CandidateSubmissionController.linkExistingFileToSubmission(c.Id, sub.Id, 'Resume'); } catch (AuraHandledException e) { failures++; }
        try { CandidateSubmissionController.linkExistingFileToSubmission(sourceDoc, sub.Id, ''); } catch (AuraHandledException e) { failures++; }
        Assert.areEqual(2, failures);
        }
    }

    @isTest
    static void copyFileToSubmissionMapsExtensionsAndReplaces() {
        Contact c = cand();
        Candidate_Submission__c sub = newDraft(c.Id);
        Id gifDoc = newFile('badge', 'badge.gif', 'g', c.Id);
        Id docxDoc = newFile('letterx', 'letterx.docx', 'dx', c.Id);
        // A source file already on the submission with the same name as the copy
        Id selfDoc = newFile('Resume.pdf', 'Resume.pdf', 'r', sub.Id);
        Attachment pngAtt = new Attachment(ParentId = c.Id, Name = 'card.PNG', Body = Blob.valueOf('png'));
        Attachment noExt = new Attachment(ParentId = c.Id, Name = 'card', Body = Blob.valueOf('pdfish'));
        insert new List<Attachment>{ pngAtt, noExt };

        System.runAs(rspUser()) {
        Test.startTest();
        String gifCopy = CandidateSubmissionController.copyFileToSubmission(gifDoc, sub.Id, 'G');
        String docxCopy = CandidateSubmissionController.copyFileToSubmission(docxDoc, sub.Id, 'DX');
        String selfCopy = CandidateSubmissionController.copyFileToSubmission(selfDoc, sub.Id, 'Resume');
        String firstPng = CandidateSubmissionController.copyFileToSubmission(pngAtt.Id, sub.Id, 'BLS_Card');
        String secondPng = CandidateSubmissionController.copyFileToSubmission(pngAtt.Id, sub.Id, 'BLS_Card');
        String noExtCopy = CandidateSubmissionController.copyFileToSubmission(noExt.Id, sub.Id, 'Card');
        Test.stopTest();

        Assert.areEqual('G.gif', fileTitle(gifCopy));
        Assert.areEqual('DX.docx', fileTitle(docxCopy));
        Assert.areEqual('Resume.pdf', fileTitle(selfCopy));
        Assert.areEqual(1, [SELECT COUNT() FROM ContentDocument WHERE Id = :selfDoc WITH USER_MODE], 'The source file is never removed');
        Assert.areEqual(0, [SELECT COUNT() FROM ContentDocument WHERE Id = :firstPng WITH USER_MODE], 'Same-named copy is replaced');
        ContentVersion png = [SELECT Title, VersionData FROM ContentVersion WHERE ContentDocumentId = :secondPng AND IsLatest = true WITH USER_MODE];
        Assert.areEqual('BLS_Card.png', png.Title);
        Assert.areEqual('png', png.VersionData.toString());
        Assert.areEqual(1, linkCount((Id) secondPng, sub.Id));
        Assert.areEqual('Card.pdf', fileTitle(noExtCopy), 'Default extension is pdf');
        Assert.areEqual(0, [SELECT COUNT() FROM Attachment WHERE ParentId = :sub.Id WITH USER_MODE], 'No classic attachments are written');

        Integer failures = 0;
        try { CandidateSubmissionController.copyFileToSubmission(c.Id, sub.Id, 'X'); } catch (AuraHandledException e) { failures++; }
        try { CandidateSubmissionController.copyFileToSubmission(null, sub.Id, 'X'); } catch (AuraHandledException e) { failures++; }
        Assert.areEqual(2, failures);
        }
    }

    @isTest
    static void unlinkDeleteAndRemoveSubmissionFiles() {
        Contact c = cand();
        Candidate_Submission__c sub = newDraft(c.Id);
        Id unlinkDoc = newFile('U', 'U.pdf', 'u', c.Id);
        Id removeDoc = newFile('R', 'R.pdf', 'r', c.Id);
        Id deleteDoc = newFile('D', 'D.pdf', 'd', sub.Id);
        insert new List<ContentDocumentLink>{
            new ContentDocumentLink(ContentDocumentId = unlinkDoc, LinkedEntityId = sub.Id, ShareType = 'V'),
            new ContentDocumentLink(ContentDocumentId = removeDoc, LinkedEntityId = sub.Id, ShareType = 'V')
        };
        Attachment a1 = new Attachment(ParentId = sub.Id, Name = 'a1.pdf', Body = Blob.valueOf('1'));
        Attachment a2 = new Attachment(ParentId = sub.Id, Name = 'a2.pdf', Body = Blob.valueOf('2'));
        Attachment a3 = new Attachment(ParentId = sub.Id, Name = 'a3.pdf', Body = Blob.valueOf('3'));
        insert new List<Attachment>{ a1, a2, a3 };

        System.runAs(rspUser()) {
        Test.startTest();
        CandidateSubmissionController.unlinkSubmissionFile(unlinkDoc, sub.Id);
        CandidateSubmissionController.unlinkSubmissionFile(a1.Id, sub.Id);
        CandidateSubmissionController.removeSubmissionDocument(sub.Id, removeDoc);
        CandidateSubmissionController.removeSubmissionDocument(sub.Id, a2.Id);
        CandidateSubmissionController.deleteSubmissionFile(deleteDoc);
        CandidateSubmissionController.deleteSubmissionFile(a3.Id);
        // null inputs are no-ops
        CandidateSubmissionController.unlinkSubmissionFile(null, sub.Id);
        CandidateSubmissionController.removeSubmissionDocument(null, a1.Id);
        CandidateSubmissionController.deleteSubmissionFile(null);
        Test.stopTest();

        Assert.areEqual(0, linkCount(unlinkDoc, sub.Id));
        Assert.areEqual(1, linkCount(unlinkDoc, c.Id), 'Unlink keeps the file on the contact');
        Assert.areEqual(0, linkCount(removeDoc, sub.Id));
        Assert.areEqual(1, [SELECT COUNT() FROM ContentDocument WHERE Id = :removeDoc WITH USER_MODE]);
        Assert.areEqual(0, [SELECT COUNT() FROM ContentDocument WHERE Id = :deleteDoc WITH USER_MODE]);
        Assert.areEqual(0, [SELECT COUNT() FROM Attachment WHERE ParentId = :sub.Id WITH USER_MODE]);
        }
    }

    // ── saveSubmission ───────────────────────────────────────────────────────

    @isTest
    static void saveSubmissionCreatesCombinedSubmissionAndQueuesEmail() {
        baseConfig();
        Contact c = cand();
        Contact am = manager();
        Account acc = setupAccount();
        Id resumeDoc = newFile('Resume', 'Resume.pdf', 'resume', c.Id);
        User u = rspUser();

        Map<String, Object> payload = new Map<String, Object>{
            'candidateId' => c.Id, 'accountId' => acc.Id, 'accountManagerId' => am.Id,
            'isCombineEnabled' => 'TRUE', 'mergedPdfBase64' => b64('%PDF merged'),
            'individualDocIds' => new List<Object>{ resumeDoc, null, '00P000000000000' },
            'documents' => new Map<String, Object>{ 'Resume' => resumeDoc },
            'stageStatus' => new Map<String, Object>{ 'Has_Resume__c' => true, 'References__c' => 'Completed' }
        };

        Id subId;
        Integer queued;
        System.runAs(u) {
            Test.startTest();
            subId = CandidateSubmissionController.saveSubmission(JSON.serialize(payload));
            queued = Limits.getQueueableJobs();
            Test.stopTest();
        }

        Candidate_Submission__c sub = [SELECT Name, Candidate__c, Account__c, Account_Manager__c, Has_Resume__c,
                                       References__c, Default_Attachment_Mode__c, Document_Selection_JSON__c
                                       FROM Candidate_Submission__c WHERE Id = :subId WITH SYSTEM_MODE];
        Assert.areEqual(c.Id, sub.Candidate__c);
        Assert.areEqual(acc.Id, sub.Account__c);
        Assert.areEqual(am.Id, sub.Account_Manager__c);
        Assert.isTrue(sub.Has_Resume__c);
        Assert.areEqual('Completed', sub.References__c);
        Assert.areEqual('Merge', sub.Default_Attachment_Mode__c);
        // CandidateSubmissionTrigger names new (non-template) submissions on insert
        Assert.areEqual(c.Name + ' - Submission', sub.Name);
        Assert.areEqual(1, linkCount(resumeDoc, subId), 'Individual files are linked to the submission');
        Assert.areEqual(1, queued, 'Account manager with an email triggers the email queueable');

        Map<String, Object> state = (Map<String, Object>) JSON.deserializeUntyped(sub.Document_Selection_JSON__c);
        Assert.areEqual(true, state.get('isCombineEnabled'));
        String packageDocId = (String) state.get('finalMergedAttachmentId');
        Assert.isNotNull(packageDocId);
        Assert.areEqual('Candidate_Submission_Package.pdf', [SELECT Title FROM ContentDocument WHERE Id = :packageDocId WITH USER_MODE].Title);
        Assert.areEqual(1, linkCount((Id) packageDocId, subId));
        Assert.areEqual(String.valueOf(resumeDoc), String.valueOf(((Map<String, Object>) state.get('documents')).get('Resume')));
    }

    @isTest
    static void saveSubmissionUpdatesDraftPreservesProgressAndCleansUp() {
        baseConfig();
        Contact c = cand();
        Contact noEmailAm = new Contact(LastName = 'NoEmailAm3');
        insert noEmailAm;
        Account acc = setupAccount();
        Candidate_Submission__c draft = new Candidate_Submission__c(Candidate__c = c.Id, Approval_Status__c = 'Draft',
            Has_Resume__c = true, Account_Manager__c = noEmailAm.Id, Document_Selection_JSON__c = '{"currentStage":"Resume"}');
        insert draft;
        Attachment preview = new Attachment(ParentId = draft.Id, Name = 'InlinePreview_x.pdf', Body = Blob.valueOf('p'));
        Attachment oldPacket = new Attachment(ParentId = draft.Id, Name = 'Submission_Packet_old.pdf', Body = Blob.valueOf('o'));
        Attachment keep = new Attachment(ParentId = draft.Id, Name = 'References.pdf', Body = Blob.valueOf('k'));
        insert new List<Attachment>{ preview, oldPacket, keep };
        Id oldPackage = newFile('Candidate_Submission_Package', 'Candidate_Submission_Package.pdf', 'old', draft.Id);
        Id ssnDoc = newFile('SSN', 'SSN.pdf', 's', draft.Id);
        User u = rspUser();
        // The controller matches stage keys against the describe field map, whose keys carry the namespace
        String hasResumeKey = Candidate_Submission__c.Has_Resume__c.getDescribe().getName();

        Map<String, Object> payload = new Map<String, Object>{
            'candidateId' => c.Id, 'submissionId' => draft.Id, 'accountId' => acc.Id,
            'isCombineEnabled' => false,
            'stageStatus' => new Map<String, Object>{ hasResumeKey => false, 'Not_A_Field__c' => true }
        };

        Id subId;
        Integer queued;
        System.runAs(u) {
            Test.startTest();
            subId = CandidateSubmissionController.saveSubmission(JSON.serialize(payload));
            queued = Limits.getQueueableJobs();
            Test.stopTest();
        }

        Assert.areEqual(draft.Id, subId, 'The existing draft is updated, not duplicated');
        Candidate_Submission__c sub = [SELECT Name, Has_Resume__c, Default_Attachment_Mode__c, Approval_Status__c,
                                       Document_Selection_JSON__c FROM Candidate_Submission__c WHERE Id = :subId WITH SYSTEM_MODE];
        Assert.isTrue(sub.Has_Resume__c, 'A completed stage is never downgraded by the wizard');
        Assert.areEqual('Separate', sub.Default_Attachment_Mode__c);
        Assert.areEqual('Draft', sub.Approval_Status__c);
        Assert.areEqual(c.Name + ' - ' + acc.Name, sub.Name);
        Map<String, Object> state = (Map<String, Object>) JSON.deserializeUntyped(sub.Document_Selection_JSON__c);
        Assert.areEqual('Resume', state.get('currentStage'), 'Existing draft state is merged, not replaced');
        Assert.areEqual(false, state.get('isCombineEnabled'));
        Assert.isNull(state.get('finalMergedAttachmentId'));
        Assert.areEqual(0, [SELECT COUNT() FROM Attachment WHERE Id IN (:preview.Id, :oldPacket.Id) WITH USER_MODE]);
        Assert.areEqual(1, [SELECT COUNT() FROM Attachment WHERE Id = :keep.Id WITH USER_MODE]);
        Assert.areEqual(0, linkCount(oldPackage, subId), 'Stale merged package is unlinked');
        Assert.areEqual(1, linkCount(ssnDoc, subId), 'Original documents are kept');
        Assert.areEqual(0, queued, 'Account manager without email must not queue an email');
    }

    @isTest
    static void saveSubmissionRejectsBadPayloads() {
        Integer failures = 0;
        System.runAs(rspUser()) {
            try { CandidateSubmissionController.saveSubmission('{"accountId":null}'); } catch (AuraHandledException e) { failures++; }
            try { CandidateSubmissionController.saveSubmission('not json'); } catch (AuraHandledException e) { failures++; }
        }
        Assert.areEqual(2, failures);
        Assert.areEqual(0, [SELECT COUNT() FROM Candidate_Submission__c WITH USER_MODE]);
    }

    // ── merge / base64 ───────────────────────────────────────────────────────

    @isTest
    static void mergePdfsKeepsOnlyPdfInputs() {
        Contact c = cand();
        Id pdfDoc = newFile('A', 'A.pdf', 'first pdf', c.Id);
        Id txtDoc = newFile('B', 'B.txt', 'text', c.Id);
        Attachment pdfAtt = new Attachment(ParentId = c.Id, Name = 'scan', ContentType = 'application/pdf', Body = Blob.valueOf('att pdf'));
        Attachment imgAtt = new Attachment(ParentId = c.Id, Name = 'photo.png', ContentType = 'image/png', Body = Blob.valueOf('img'));
        insert new List<Attachment>{ pdfAtt, imgAtt };

        System.runAs(rspUser()) {
        Test.startTest();
        String merged = CandidateSubmissionController.mergePDFsServerSide(new List<Id>{ txtDoc, pdfDoc, imgAtt.Id, pdfAtt.Id }, c.Id);
        Test.stopTest();

        Assert.areEqual(b64('first pdf'), merged, 'First PDF is used as the merge base');
        List<ContentDocumentLink> out = [
            SELECT ContentDocument.Title FROM ContentDocumentLink
            WHERE LinkedEntityId = :c.Id AND ContentDocument.Title LIKE 'Merged_%' WITH USER_MODE
        ];
        Assert.areEqual(1, out.size(), 'Merged PDF is saved as a File on the contact');
        Assert.isTrue(out[0].ContentDocument.Title.startsWith('Merged_2PDFs_'));

        Integer failures = 0;
        try { CandidateSubmissionController.mergePDFsServerSide(new List<Id>{ txtDoc, imgAtt.Id }, c.Id); } catch (AuraHandledException e) { failures++; }
        try { CandidateSubmissionController.mergePDFsServerSide(new List<Id>(), c.Id); } catch (AuraHandledException e) { failures++; }
        try { CandidateSubmissionController.mergePDFsServerSide(new List<Id>{ pdfDoc }, null); } catch (AuraHandledException e) { failures++; }
        Assert.areEqual(3, failures);
        }
    }

    @isTest
    static void documentBase64MapHandlesFilesAttachmentsAndOthers() {
        Contact c = cand();
        Id doc = newFile('F', 'F.pdf', 'file body', c.Id);
        Attachment att = new Attachment(ParentId = c.Id, Name = 'a.pdf', Body = Blob.valueOf('att body'));
        insert att;

        System.runAs(rspUser()) {
            Map<Id, String> res = CandidateSubmissionController.getDocumentBase64Map(new List<Id>{ doc, att.Id, c.Id });
            Assert.areEqual(2, res.size(), 'Unsupported id types are ignored');
            Assert.areEqual(b64('file body'), res.get(doc));
            Assert.areEqual(b64('att body'), res.get(att.Id));
            Assert.isTrue(CandidateSubmissionController.getDocumentBase64Map(null).isEmpty());
        }
    }

    // ── drafts ───────────────────────────────────────────────────────────────

    @isTest
    static void draftSubmissionLifecycle() {
        baseConfig();
        Contact c = cand();
        Account acc = setupAccount();
        Candidate_Submission__c submitted = new Candidate_Submission__c(Candidate__c = c.Id, Approval_Status__c = submittedStatus(),
                                                                        Document_Selection_JSON__c = '{"a":1}');
        insert submitted;

        System.runAs(rspUser()) {
        Test.startTest();
        Map<String, Object> created = CandidateSubmissionController.getOrCreateDraftSubmission(c.Id, null, acc.Id, null);
        Map<String, Object> resumed = CandidateSubmissionController.getOrCreateDraftSubmission(c.Id, null, acc.Id, null);
        Map<String, Object> specific = CandidateSubmissionController.getOrCreateDraftSubmission(null, null, null, submitted.Id);
        Test.stopTest();

        Assert.isFalse((Boolean) created.get('isExisting'));
        Assert.areNotEqual(submitted.Id, created.get('submissionId'), 'Submitted records are never reused as drafts');
        Assert.areEqual(acc.Id, [SELECT Account__c FROM Candidate_Submission__c WHERE Id = :(Id) created.get('submissionId') WITH USER_MODE].Account__c);
        Assert.isTrue((Boolean) resumed.get('isExisting'));
        Assert.areEqual(created.get('submissionId'), resumed.get('submissionId'));
        Assert.areEqual(submitted.Id, specific.get('submissionId'));
        Assert.areEqual(submittedStatus(), specific.get('approvalStatus'));
        Assert.areEqual('{"a":1}', specific.get('documentSelectionJson'));

        Boolean threw = false;
        try { CandidateSubmissionController.getOrCreateDraftSubmission(null, null, null, null); }
        catch (AuraHandledException e) { threw = true; }
        Assert.isTrue(threw);
        }
    }

    @isTest
    static void saveDraftStateSetsAttachmentMode() {
        Candidate_Submission__c sub = newDraft(cand().Id);
        System.runAs(rspUser()) {
            CandidateSubmissionController.saveDraftState(sub.Id, '{"isCombineEnabled":true}');
            Assert.areEqual('Merge', [SELECT Default_Attachment_Mode__c FROM Candidate_Submission__c WHERE Id = :sub.Id WITH USER_MODE].Default_Attachment_Mode__c);
            CandidateSubmissionController.saveDraftState(sub.Id, '{"isCombineEnabled":false}');
            Assert.areEqual('Separate', [SELECT Default_Attachment_Mode__c FROM Candidate_Submission__c WHERE Id = :sub.Id WITH USER_MODE].Default_Attachment_Mode__c);
            CandidateSubmissionController.saveDraftState(sub.Id, 'plain text');
            Candidate_Submission__c after = [SELECT Default_Attachment_Mode__c, Document_Selection_JSON__c FROM Candidate_Submission__c WHERE Id = :sub.Id WITH USER_MODE];
            Assert.areEqual('plain text', after.Document_Selection_JSON__c, 'Unparsable state is still persisted');
            Assert.areEqual('Separate', after.Default_Attachment_Mode__c);
        }
    }

    @isTest
    static void resumePdfReplacesOldResumeAndPreview() {
        Contact c = cand();
        Candidate_Submission__c sub = newDraft(c.Id);
        Id oldResume = newFile('RSPB_Resume', 'RSPB_Resume.pdf', 'old', c.Id);
        Attachment preview = new Attachment(ParentId = sub.Id, Name = 'InlinePreview_' + oldResume + '.pdf', Body = Blob.valueOf('p'));
        insert preview;

        System.runAs(rspUser()) {
        Test.startTest();
        Map<String, String> res = CandidateSubmissionController.generateResumePdfForSubmission(c.Id, sub.Id, 'Jane', null, oldResume);
        Test.stopTest();

        Assert.areEqual('RSPB_Resume.pdf', res.get('fileName'));
        Id newDoc = (Id) res.get('attachmentId');
        Assert.areEqual(1, linkCount(newDoc, c.Id));
        Assert.areEqual(0, [SELECT COUNT() FROM ContentDocument WHERE Id = :oldResume WITH USER_MODE]);
        Assert.areEqual(0, [SELECT COUNT() FROM Attachment WHERE Id = :preview.Id WITH USER_MODE]);

        Boolean threw = false;
        try { CandidateSubmissionController.generateResumePdfForSubmission(c.Id, null, 'Jane', 'tmpl23', null); }
        catch (AuraHandledException e) { threw = true; }
        Assert.isTrue(threw);
        }
    }

    @isTest
    static void cleanupKeepsOnlyRequestedAttachments() {
        Candidate_Submission__c sub = newDraft(cand().Id);
        Attachment keep = new Attachment(ParentId = sub.Id, Name = 'keep.pdf', Body = Blob.valueOf('k'));
        Attachment drop1 = new Attachment(ParentId = sub.Id, Name = 'drop1.pdf', Body = Blob.valueOf('1'));
        Attachment drop2 = new Attachment(ParentId = sub.Id, Name = 'drop2.pdf', Body = Blob.valueOf('2'));
        insert new List<Attachment>{ keep, drop1, drop2 };

        System.runAs(rspUser()) {
            CandidateSubmissionController.cleanupIntermediateAttachments(sub.Id, new List<String>{ ' ' + keep.Id + ' ', 'not-an-id', '' });
            List<Attachment> left = [SELECT Id FROM Attachment WHERE ParentId = :sub.Id WITH USER_MODE];
            Assert.areEqual(1, left.size());
            Assert.areEqual(keep.Id, left[0].Id);

            CandidateSubmissionController.cleanupIntermediateAttachments(sub.Id, null);
            Assert.areEqual(0, [SELECT COUNT() FROM Attachment WHERE ParentId = :sub.Id WITH USER_MODE]);
        }
    }

    @isTest
    static void startOverReplacesDraft() {
        baseConfig();
        Contact c = cand();
        Contact applicant = manager();
        Account acc = setupAccount();
        Candidate_Submission__c old = newDraft(c.Id);

        System.runAs(rspUser()) {
        Test.startTest();
        Id fresh = CandidateSubmissionController.startOverSubmission(old.Id, c.Id, applicant.Id, acc.Id);
        Id freshAgain = CandidateSubmissionController.startOverSubmission(old.Id, c.Id, null, null);
        Test.stopTest();

        Assert.areEqual(0, [SELECT COUNT() FROM Candidate_Submission__c WHERE Id = :old.Id WITH USER_MODE]);
        Candidate_Submission__c sub = [SELECT Candidate__c, Account__c, Approval_Status__c FROM Candidate_Submission__c WHERE Id = :fresh WITH USER_MODE];
        Assert.areEqual(c.Id, sub.Candidate__c);
        Assert.areEqual(acc.Id, sub.Account__c);
        Assert.isNull(sub.Approval_Status__c, 'Start over yields a blank draft');
        Assert.areNotEqual(fresh, freshAgain, 'Already-deleted draft does not block a new start');

        Boolean threw = false;
        try { CandidateSubmissionController.startOverSubmission(null, null, null, null); }
        catch (AuraHandledException e) { threw = true; }
        Assert.isTrue(threw);
        }
    }

    // ── quick submission ─────────────────────────────────────────────────────

    @isTest
    static void checkExistingSubmissionDetectsNonDraftForCandidate() {
        jobApplicantIsSubmissionConfig();
        Contact c = cand();
        Candidate_Submission__c ja = new Candidate_Submission__c(Candidate__c = c.Id, Approval_Status__c = 'Draft');
        insert ja;

        System.runAs(rspUser()) {
            Assert.isFalse(CandidateSubmissionController.checkExistingSubmission(null));
            Assert.isFalse(CandidateSubmissionController.checkExistingSubmission(ja.Id), 'Drafts do not count');
            insert new Candidate_Submission__c(Candidate__c = c.Id, Approval_Status__c = submittedStatus());
            Assert.isTrue(CandidateSubmissionController.checkExistingSubmission(ja.Id));
        }
    }

    @isTest
    static void quickSubmissionPreselectsMatchingDocuments() {
        jobApplicantIsSubmissionConfig();
        Contact c = cand();
        Candidate_Submission__c ja = new Candidate_Submission__c(Candidate__c = c.Id, Approval_Status__c = submittedStatus());
        insert ja;
        Id resumeDoc = newFile('Jane_Resume_2024', 'Jane_Resume_2024.pdf', 'r', c.Id);
        Id refDoc = newFile('Professional References', 'Professional References.pdf', 'p', c.Id);

        System.runAs(rspUser()) {
        Test.startTest();
        Id subId = CandidateSubmissionController.performQuickSubmission(ja.Id);
        Test.stopTest();

        Assert.areNotEqual(ja.Id, subId);
        Candidate_Submission__c sub = [SELECT Candidate__c, Approval_Status__c, Document_Selection_JSON__c
                                       FROM Candidate_Submission__c WHERE Id = :subId WITH USER_MODE];
        Assert.areEqual(c.Id, sub.Candidate__c);
        Assert.areEqual('Draft', sub.Approval_Status__c);
        Map<String, Object> state = (Map<String, Object>) JSON.deserializeUntyped(sub.Document_Selection_JSON__c);
        Assert.areEqual('Review', state.get('lastFilledStage'));
        Map<String, Object> docs = (Map<String, Object>) state.get('documents');
        Map<String, Object> status = (Map<String, Object>) state.get('stageStatus');
        Assert.areEqual(String.valueOf(resumeDoc), String.valueOf(docs.get('Resume')));
        if (stageMdtCount() == 0) {
            Assert.areEqual(String.valueOf(refDoc), String.valueOf(docs.get('References')));
            Assert.areEqual('Completed', status.get('References__c'));
            Assert.areEqual(true, status.get('Resume__c'));
            Assert.isFalse(docs.containsKey('BLS_Card'), 'No document matches the BLS Card stage');
        }
        }
    }
}
