/**
 * ResumePDFControllerTest3
 * Behavioural tests for the ResumePDFController Visualforce controller.
 * Candidate data is supplied through the packaged Resume_Data__c JSON store
 * (RspLayoutController.forceStoreParsedJson = true), so no external
 * Employment / Education objects are required.
 */
@isTest
private class ResumePDFControllerTest3 {

    @testSetup
    static void setup() {
        insert new Contact(FirstName = 'Marie', LastName = 'Curie', Email = 'marie@example.com', Title = 'Chemist');
    }

    private static Contact getContact() {
        return [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
    }

    private static PageReference openPage(Id contactId, Map<String, String> extraParams) {
        PageReference pr = new PageReference('/apex/Resumepdfgenerator');
        if (contactId != null) pr.getParameters().put('contactId', contactId);
        if (extraParams != null) pr.getParameters().putAll(extraParams);
        Test.setCurrentPage(pr);
        return pr;
    }

    private static void storeResumeData(Id contactId, Map<String, Object> contactJson,
                                        List<Map<String, Object>> emp, List<Map<String, Object>> edu) {
        insert new Resume_Data__c(
            Contact__c         = contactId,
            Contact_JSON__c    = contactJson == null ? null : JSON.serialize(contactJson),
            Employment_JSON__c = emp == null ? null : JSON.serialize(emp),
            Education_JSON__c  = edu == null ? null : JSON.serialize(edu)
        );
        RspLayoutController.forceStoreParsedJson = true;
    }

    // ---------------------------------------------------------------------
    // Related histories with explicit ID ordering
    // ---------------------------------------------------------------------

    @isTest
    static void histories_areOrderedByExplicitIdParams() {
        Contact c = getContact();
        storeResumeData(c.Id, null,
            new List<Map<String, Object>>{
                new Map<String, Object>{ 'id' => 'E1', 'positionTitle' => 'Analyst', 'organizationName' => 'Acme &amp; Co',
                    'city' => 'Boston', 'state' => 'MA', 'startDate' => '2018-03-01', 'endDate' => '2019-06-15',
                    'description' => '<ul><li>Built APIs</li></ul>' },
                new Map<String, Object>{ 'id' => 'E2', 'positionTitle' => 'Lead', 'organizationName' => 'Globex',
                    'startDate' => '2020-11-30', 'endDate' => 'Present',
                    'jobDuties' => 'Overview line\n- Led team\n* Shipped product\nClosing line' },
                new Map<String, Object>{ 'positionTitle' => 'Intern' }
            },
            new List<Map<String, Object>>{
                new Map<String, Object>{ 'id' => 'D1', 'degree' => 'BSc', 'major' => 'Physics', 'school' => 'Sorbonne',
                    'city' => 'Paris', 'state' => 'IDF', 'startDate' => '2012-09-01', 'endDate' => '2016-02-29', 'gpa' => '3.8' },
                new Map<String, Object>{ 'id' => 'D2', 'degree' => 'PhD', 'school' => 'ETH', 'endDate' => '2021-04-30' },
                new Map<String, Object>{ 'degree' => 'Certificate' }
            });
        openPage(c.Id, new Map<String, String>{ 'empOrder' => 'E2, E1,', 'eduOrder' => 'D2,D1', 'templateId' => 'tmpl2' });

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFController ctrl = new ResumePDFController();
            Test.stopTest();

            Assert.areEqual('tmpl2', ctrl.templateId);
            Assert.areEqual(3, ctrl.employmentList.size());
            Assert.areEqual('Lead', ctrl.employmentList[0].jobTitle, 'E2 is first per empOrder');
            Assert.areEqual('Analyst', ctrl.employmentList[1].jobTitle);
            Assert.areEqual('Intern', ctrl.employmentList[2].jobTitle, 'Entries without an id sort last');

            ResumePDFController.EmploymentItem analyst = ctrl.employmentList[1];
            Assert.areEqual('Acme & Co', analyst.company, 'HTML entities are unescaped');
            Assert.areEqual('Boston', analyst.city);
            Assert.areEqual('MA', analyst.state);
            Assert.isTrue(analyst.dateRange.startsWith('03/2018'), 'Day 01 is hidden: ' + analyst.dateRange);
            Assert.isTrue(analyst.dateRange.endsWith('06/15/2019'), 'Mid-month day is kept: ' + analyst.dateRange);
            Assert.areEqual(1, analyst.bullets.size());
            Assert.isTrue(analyst.bullets[0].contains('<ul style="padding-left: 20px;'), 'Rich text lists get inline styles');
            Assert.isTrue(analyst.bullets[0].contains('<li style="margin-bottom: 3px;">Built APIs</li>'));

            ResumePDFController.EmploymentItem lead = ctrl.employmentList[0];
            Assert.isTrue(lead.dateRange.startsWith('11/2020'), 'Last day of a 30-day month is hidden: ' + lead.dateRange);
            Assert.isTrue(lead.dateRange.endsWith('Present'));
            Assert.isTrue(lead.description.startsWith('Overview line'), 'Job duties are used when there is no description');
            String html = lead.bullets[0];
            Assert.isTrue(html.startsWith('<div style="margin-bottom: 4px;">Overview line</div><ul'), html);
            Assert.isTrue(html.contains('Led team</li>'), html);
            Assert.isTrue(html.contains('Shipped product</li></ul><div style="margin-bottom: 4px;">Closing line</div>'), html);
            Assert.areEqual('', ctrl.employmentList[2].dateRange);
            Assert.isTrue(ctrl.employmentList[2].bullets.isEmpty());

            Assert.areEqual(3, ctrl.educationList.size());
            Assert.areEqual('PhD', ctrl.educationList[0].degree, 'D2 is first per eduOrder');
            Assert.isTrue(ctrl.educationList[0].dateRange.endsWith('04/2021'), 'End-only range, last day of April hidden: ' + ctrl.educationList[0].dateRange);
            ResumePDFController.EducationItem bsc = ctrl.educationList[1];
            Assert.areEqual('Physics', bsc.major);
            Assert.areEqual('Sorbonne', bsc.school);
            Assert.areEqual('Paris', bsc.city);
            Assert.areEqual('IDF', bsc.state);
            Assert.areEqual('GPA: 3.8', bsc.description);
            Assert.isTrue(bsc.dateRange.startsWith('09/2012'), bsc.dateRange);
            Assert.isTrue(bsc.dateRange.endsWith('02/2016'), 'Leap-year Feb 29 is a month end: ' + bsc.dateRange);
            Assert.areEqual('Certificate', ctrl.educationList[2].degree);
            Assert.areEqual('', ctrl.educationList[2].description);
        }
    }

    // ---------------------------------------------------------------------
    // Related histories ordered by the saved history text
    // ---------------------------------------------------------------------

    @isTest
    static void histories_fallBackToSavedHistoryTextOrder() {
        Contact c = getContact();
        storeResumeData(c.Id,
            new Map<String, Object>{
                'employmentHistory' => 'Dev / Beta\n2019\n\nLead / Alpha\n2020',
                'educationHistory'  => 'MSc in CS\nMIT\n2018\n\nBSc\nStanford\n2014\n\nOnline courses at Coursera'
            },
            new List<Map<String, Object>>{
                new Map<String, Object>{ 'positionTitle' => 'Lead', 'organizationName' => 'Alpha' },
                new Map<String, Object>{ 'positionTitle' => 'Unlisted' },
                new Map<String, Object>{ 'positionTitle' => 'Dev', 'organizationName' => 'Beta' }
            },
            new List<Map<String, Object>>{
                new Map<String, Object>{ 'degree' => 'Cert', 'school' => 'Coursera' },
                new Map<String, Object>{ 'degree' => 'BSc', 'school' => 'Stanford', 'endDate' => '2019-02-28' },
                new Map<String, Object>{ 'degree' => 'MSc', 'major' => 'CS', 'school' => 'MIT' }
            });
        openPage(c.Id, null);

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFController ctrl = new ResumePDFController();
            Test.stopTest();

            Assert.areEqual('tmpl1', ctrl.templateId, 'Default template');
            Assert.areEqual(new List<String>{ 'Dev', 'Lead', 'Unlisted' }, new List<String>{
                ctrl.employmentList[0].jobTitle, ctrl.employmentList[1].jobTitle, ctrl.employmentList[2].jobTitle });
            Assert.areEqual(new List<String>{ 'MSc', 'BSc', 'Cert' }, new List<String>{
                ctrl.educationList[0].degree, ctrl.educationList[1].degree, ctrl.educationList[2].degree },
                'Matched by degree/major/school key, then by school name alone');
            Assert.isTrue(ctrl.educationList[1].dateRange.endsWith('02/2019'), 'Non-leap Feb 28 is a month end: ' + ctrl.educationList[1].dateRange);
        }
    }

    // ---------------------------------------------------------------------
    // Text-field fallback parsing, lists, custom fields, logo, photo
    // ---------------------------------------------------------------------

    @isTest
    static void textFallback_parsesHistoriesListsAndCustomFields() {
        Contact c = getContact();
        storeResumeData(c.Id,
            new Map<String, Object>{
                'summary' => 'Pioneer &amp; scientist<!--CF_JSON_START-->[{"label":"Clearance","value":"TS"},{"label":"NoValue"}]<!--CF_JSON_END-->',
                'skills' => '<p>Chemistry</p><p>Physics</p><br/>Radiology; Math | Teaching',
                'boardCertifications' => 'Nobel 1903; Nobel 1911',
                'languagesSpoken' => 'Polish, French',
                'employmentHistory' => 'Engineer - Acme\n2020-01-01 - 2021-12-31\nBuilt stuff\n\n'
                                     + 'Consultant\n2019-05\n- Advised\n\n'
                                     + 'Professor / Sorbonne - Paris\n03/01/2015 - 03/15/2016',
                'educationHistory' => 'BSc Physics\nState University\n2010-09-01 - 2014-05-31 | GPA 3.5\n\n'
                                    + 'MBA\nWharton\n2016-05\n\n'
                                    + 'PhD\nOxford - 2015-01-01 - 2019-06-30\n\n'
                                    + 'MSc\nETH - 2012-07-15\n\n'
                                    + 'Diploma\nCity College-2009\n\n'
                                    + 'Certificate\nOnline Academy\n\n'
                                    + 'Highschool'
            },
            null, null);
        Blob img = Blob.valueOf('img');
        insert new Attachment(ParentId = c.Id, Name = 'rsp_photo.png', Body = img, ContentType = 'image/png');
        openPage(c.Id, new Map<String, String>{ 'logoUrl' => 'https://cdn.example.com/logo.png' });

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFController ctrl = new ResumePDFController();
            Test.stopTest();

            // Header / contact fields from the Contact record
            Assert.areEqual('Marie Curie', ctrl.fullName);
            Assert.areEqual('MC', ctrl.initials);
            Assert.areEqual('Chemist', ctrl.title);
            Assert.areEqual('https://cdn.example.com/logo.png', ctrl.logoUrl, 'Absolute logo URLs are used as-is');
            Assert.isNull(ctrl.contact);

            // Custom fields embedded in the summary
            Assert.areEqual('Pioneer & scientist', ctrl.summary);
            Assert.areEqual(1, ctrl.extraFieldsList.size(), 'Entries without a value are skipped');
            Assert.areEqual('Clearance', ctrl.extraFieldsList[0].label);
            Assert.areEqual('TS', ctrl.extraFieldsList[0].value);

            // Lists
            Assert.areEqual(new List<String>{ 'Chemistry', 'Physics', 'Radiology', 'Math', 'Teaching' }, ctrl.skillsList);
            Assert.areEqual(new List<String>{ 'Nobel 1903', 'Nobel 1911' }, ctrl.certsList);
            Assert.areEqual(new List<String>{ 'Polish', 'French' }, ctrl.langsList);
            List<List<String>> rows = ctrl.skillRows;
            Assert.areEqual(2, rows.size(), 'Five skills fill one row of four plus a padded row');
            Assert.areEqual(new List<String>{ 'Chemistry', 'Physics', 'Radiology', 'Math' }, rows[0]);
            Assert.areEqual(new List<String>{ 'Teaching', '', '', '' }, rows[1]);

            // Employment parsed from text
            Assert.areEqual(3, ctrl.employmentList.size());
            Assert.areEqual('Engineer', ctrl.employmentList[0].jobTitle);
            Assert.areEqual('Acme', ctrl.employmentList[0].company);
            Assert.areEqual('01/2020 - 12/2021', ctrl.employmentList[0].dateRange);
            Assert.isTrue(ctrl.employmentList[0].description.contains('Built stuff'));
            Assert.areEqual('Consultant', ctrl.employmentList[1].jobTitle);
            Assert.isNull(ctrl.employmentList[1].company);
            Assert.areEqual('05/2019', ctrl.employmentList[1].dateRange);
            Assert.areEqual('Professor', ctrl.employmentList[2].jobTitle);
            Assert.areEqual('Sorbonne', ctrl.employmentList[2].company, 'Location suffix after " - " is dropped');
            Assert.areEqual('03/2015 - 03/15/2016', ctrl.employmentList[2].dateRange, 'US dates: day 01 hidden, others kept');
            Assert.isTrue(ctrl.employmentList[2].bullets.isEmpty());

            // Education parsed from text
            List<ResumePDFController.EducationItem> edu = ctrl.educationList;
            Assert.areEqual(7, edu.size());
            Assert.areEqual('State University', edu[0].school);
            Assert.areEqual('09/2010 - 05/2014', edu[0].dateRange, 'Text after | is dropped');
            Assert.areEqual('Wharton', edu[1].school);
            Assert.areEqual('05/2016', edu[1].dateRange);
            Assert.areEqual('Oxford', edu[2].school);
            Assert.areEqual('01/2015 - 06/2019', edu[2].dateRange);
            Assert.areEqual('ETH', edu[3].school);
            Assert.areEqual('07/15/2012', edu[3].dateRange);
            Assert.areEqual('City College', edu[4].school);
            Assert.areEqual('2009', edu[4].dateRange);
            Assert.areEqual('Online Academy', edu[5].school);
            Assert.isNull(edu[5].dateRange);
            Assert.areEqual('Highschool', edu[6].degree);
            Assert.isNull(edu[6].school);

            // Photo resolved from the rsp-prefixed attachment (an older photo) and embedded as a data URL
            Assert.isTrue(ctrl.showPhoto);
            Assert.isTrue(ctrl.photoUrl.startsWith('data:image/'), ctrl.photoUrl);
        }
    }

    @isTest
    static void malformedCustomFieldsAndResumeDataAreIgnored() {
        Contact c = getContact();
        storeResumeData(c.Id,
            new Map<String, Object>{ 'summary' => 'Summary text <!--CF_JSON_START-->{oops<!--CF_JSON_END-->' },
            null, null);
        openPage(c.Id, new Map<String, String>{ 'resumeData' => '{not json', 'photoUrl' => 'https://img.example.com/p.jpg', 'showPhoto' => 'true' });

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFController ctrl = new ResumePDFController();
            Test.stopTest();

            Assert.areEqual('Summary text', ctrl.summary, 'Custom-field block is stripped even when unparsable');
            Assert.isTrue(ctrl.extraFieldsList.isEmpty());
            Assert.areEqual('Marie Curie', ctrl.fullName, 'Invalid resumeData leaves Contact values in place');
            Assert.areEqual('https://img.example.com/p.jpg', ctrl.photoUrl, 'Explicit photo URL is kept');
            Assert.isTrue(ctrl.showPhoto);
            Assert.isTrue(ctrl.skillRows.isEmpty(), 'No skills means no rows');
            Assert.areEqual('', ctrl.logoUrl, 'No logo parameter means no logo');
        }
    }

    @isTest
    static void noRspAttachmentHidesPhotoAndRelativeLogoGetsOrgDomain() {
        Contact c = getContact();
        RspLayoutController.forceStoreParsedJson = false;
        openPage(c.Id, new Map<String, String>{ 'logoUrl' => '/resource/brand_logo', 'showPhoto' => 'true' });

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFController ctrl = new ResumePDFController();
            Test.stopTest();

            Assert.areEqual(System.URL.getOrgDomainUrl().toExternalForm() + '/resource/brand_logo', ctrl.logoUrl);
            Assert.isFalse(ctrl.showPhoto, 'Without an rsp attachment the photo is hidden');
            Assert.isTrue(ctrl.employmentList.isEmpty());
            Assert.isTrue(ctrl.educationList.isEmpty());
            Assert.areEqual('marie@example.com', ctrl.email);
        }
    }

    // ---------------------------------------------------------------------
    // Error handling
    // ---------------------------------------------------------------------

    @isTest
    static void unknownContactLeavesControllerEmpty() {
        Contact gone = new Contact(LastName = 'Gone');
        insert gone;
        Id goneId = gone.Id;
        delete gone;
        RspLayoutController.forceStoreParsedJson = false;
        openPage(goneId, null);

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFController ctrl = new ResumePDFController();
            Test.stopTest();

            Assert.isNull(ctrl.fullName, 'Load failure is caught and nothing is populated');
            Assert.isTrue(ctrl.employmentList.isEmpty());
            Assert.isFalse(ctrl.showPhoto);
            Assert.areEqual('tmpl1', ctrl.templateId);
        }
    }

    @isTest
    static void twoArgumentConstructorDoesNotLoadAnything() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFController ctrl = new ResumePDFController('a', 'b');
            Test.stopTest();

            Assert.isNull(ctrl.employmentList);
            Assert.isNull(ctrl.templateId);
            Assert.isTrue(ctrl.skillRows.isEmpty(), 'skillRows tolerates a null skills list');
        }
    }
}
