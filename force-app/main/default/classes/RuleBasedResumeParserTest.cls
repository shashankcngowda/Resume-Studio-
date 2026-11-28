@IsTest
private class RuleBasedResumeParserTest {

    private static final String NURSE_RESUME = String.join(new List<String>{
        'JANE A. DOE, RN, BSN',
        'Dallas, TX 75201 | (214) 555-0147 | jane.doe@example.com',
        'linkedin.com/in/janedoe',
        '',
        'PROFESSIONAL SUMMARY',
        'Compassionate ICU nurse with experience in critical care and telemetry.',
        '',
        'EXPERIENCE',
        'Registered Nurse - ICU          Jan 2020 - Present',
        'Baylor University Medical Center, Dallas, TX',
        '- Managed care for 2-3 critically ill patients per shift',
        '- Titrated vasoactive drips',
        'Charge Nurse   06/2016 - 12/2019',
        'Parkland Hospital   Dallas, TX',
        '- Supervised 10 staff nurses',
        '',
        'EDUCATION',
        'Bachelor of Science in Nursing',
        'University of Texas at Arlington, Arlington, TX   2012 - 2016',
        'GPA: 3.8',
        '',
        'SKILLS',
        'Epic, Cerner, IV Therapy, Ventilator Management, Communication',
        '',
        'LICENSES & CERTIFICATIONS',
        'Registered Nurse - Texas, License #RN123456, Exp 05/2026',
        'BLS - American Heart Association - Expires 08/2025',
        'ACLS',
        '',
        'LANGUAGES',
        'English (Native), Spanish (Fluent)',
        '',
        'REFERENCES',
        'Available upon request'
    }, '\n');

    @IsTest
    static void parsesPersonalInfo() {
        Map<String, Object> r = RuleBasedResumeParser.parse(NURSE_RESUME);
        Map<String, Object> p = (Map<String, Object>) r.get('personalInfo');
        Assert.areEqual('Jane', p.get('firstName'));
        Assert.areEqual('Doe', p.get('lastName'));
        Assert.areEqual('jane.doe@example.com', p.get('email'));
        Assert.areEqual('(214) 555-0147', p.get('phone'));
        Assert.areEqual('Dallas', p.get('city'));
        Assert.areEqual('TX', p.get('state'));
        Assert.areEqual('75201', p.get('pincode'));
        Assert.areEqual('USA', p.get('country'));
        Assert.isTrue(String.valueOf(p.get('linkedIn')).contains('linkedin.com/in/janedoe'));
    }

    @IsTest
    static void parsesWorkExperience() {
        Map<String, Object> r = RuleBasedResumeParser.parse(NURSE_RESUME);
        List<Object> jobs = (List<Object>) r.get('workExperience');
        Assert.areEqual(2, jobs.size());

        Map<String, Object> first = (Map<String, Object>) jobs[0];
        Assert.areEqual('Registered Nurse - ICU', first.get('title'));
        Assert.areEqual('Baylor University Medical Center', first.get('company'));
        Assert.areEqual('Dallas', first.get('city'));
        Assert.areEqual('01/01/2020', first.get('startDate'));
        Assert.areEqual('Present', first.get('endDate'));
        Assert.areEqual(true, first.get('isCurrent'));
        Assert.areEqual(2, ((List<Object>) first.get('responsibilities')).size());

        Map<String, Object> second = (Map<String, Object>) jobs[1];
        Assert.areEqual('Charge Nurse', second.get('title'));
        Assert.areEqual('Parkland Hospital', second.get('company'));
        Assert.areEqual('06/01/2016', second.get('startDate'));
        Assert.areEqual('12/01/2019', second.get('endDate'));
        Assert.areEqual(false, second.get('isCurrent'));

        Assert.areEqual('Registered Nurse - ICU', r.get('currentJobTitle'));
        Assert.areEqual('Baylor University Medical Center', r.get('currentCompany'));
        Assert.isTrue((Integer) r.get('totalExperienceYears') >= 9);
    }

    @IsTest
    static void parsesEducationSkillsCertsAndLanguages() {
        Map<String, Object> r = RuleBasedResumeParser.parse(NURSE_RESUME);

        List<Object> edu = (List<Object>) r.get('education');
        Assert.areEqual(1, edu.size());
        Map<String, Object> e = (Map<String, Object>) edu[0];
        Assert.areEqual('Bachelor of Science', e.get('degree'));
        Assert.areEqual('Nursing', e.get('field'));
        Assert.areEqual('University of Texas at Arlington', e.get('institution'));
        Assert.areEqual('01/01/2012', e.get('startYear'));
        Assert.areEqual('01/01/2016', e.get('endYear'));
        Assert.areEqual('3.8', e.get('grade'));

        Map<String, Object> skills = (Map<String, Object>) r.get('skills');
        List<Object> technical = (List<Object>) skills.get('technical');
        List<Object> soft = (List<Object>) skills.get('soft');
        Assert.isTrue(technical.contains('Epic'));
        Assert.isTrue(technical.contains('IV Therapy'));
        Assert.isTrue(soft.contains('Communication'));

        List<Object> certs = (List<Object>) r.get('certifications');
        Assert.areEqual(3, certs.size());
        Map<String, Object> license = (Map<String, Object>) certs[0];
        Assert.areEqual('Registered Nurse', license.get('name'));
        Assert.areEqual('Texas', license.get('issuer'));
        Assert.areEqual('RN123456', license.get('credentialId'));
        Assert.areEqual('05/01/2026', license.get('expiryDate'));
        Map<String, Object> bls = (Map<String, Object>) certs[1];
        Assert.areEqual('BLS', bls.get('name'));
        Assert.areEqual('American Heart Association', bls.get('issuer'));
        Assert.areEqual('08/01/2025', bls.get('expiryDate'));

        List<Object> langs = (List<Object>) r.get('languages');
        Assert.areEqual(2, langs.size());
        Assert.areEqual('Spanish', ((Map<String, Object>) langs[1]).get('language'));
        Assert.areEqual('Fluent', ((Map<String, Object>) langs[1]).get('proficiency'));

        Assert.isTrue(((List<Object>) r.get('references')).isEmpty());
        Assert.isTrue(((List<Object>) r.get('specialization')).contains('ICU'));
        Assert.isTrue(String.valueOf(r.get('summary')).startsWith('Compassionate ICU nurse'));
        Assert.isNotNull(r.get('candidateAiSummary'));
    }

    @IsTest
    static void parsesResumeWithoutHeadings() {
        String text = 'John Smith\njohn.smith@mail.com\n555.222.3333\n' +
                      'Software Engineer at Acme Technologies   2018 - 2022\n- Built REST APIs';
        Map<String, Object> r = RuleBasedResumeParser.parse(text);
        Map<String, Object> p = (Map<String, Object>) r.get('personalInfo');
        Assert.areEqual('John', p.get('firstName'));
        Assert.areEqual('Smith', p.get('lastName'));
        Assert.areEqual('555.222.3333', p.get('phone'));

        List<Object> jobs = (List<Object>) r.get('workExperience');
        Assert.areEqual(1, jobs.size());
        Map<String, Object> j = (Map<String, Object>) jobs[0];
        Assert.areEqual('Software Engineer', j.get('title'));
        Assert.areEqual('Acme Technologies', j.get('company'));
        Assert.areEqual(4, r.get('totalExperienceYears'));
    }

    @IsTest
    static void parsesCompanyFirstLayoutAndSpacedHeadings() {
        String text = String.join(new List<String>{
            'Mary Major',
            'W O R K   H I S T O R Y',
            'Mercy Hospital, St. Louis, MO',
            'Staff Nurse, Med-Surg | 03/2015 - 05/2018',
            'Provided care for post-operative patients.',
            'Skills: Wound care, Epic',
            'Projects',
            'Fall Prevention Initiative   2017 - 2018',
            '- Reduced patient falls by 30%'
        }, '\n');
        Map<String, Object> r = RuleBasedResumeParser.parse(text);
        List<Object> jobs = (List<Object>) r.get('workExperience');
        Assert.areEqual(1, jobs.size());
        Map<String, Object> j = (Map<String, Object>) jobs[0];
        Assert.areEqual('Mercy Hospital', j.get('company'));
        Assert.areEqual('MO', j.get('state'));
        Assert.areEqual('03/01/2015', j.get('startDate'));
        Assert.isTrue(String.valueOf(j.get('title')).startsWith('Staff Nurse'));

        // inline "Skills:" inside a job adds skills without ending the experience section
        List<Object> technical = (List<Object>) ((Map<String, Object>) r.get('skills')).get('technical');
        Assert.isTrue(technical.contains('Wound care'));

        List<Object> projects = (List<Object>) r.get('projects');
        Assert.areEqual(1, projects.size());
        Assert.areEqual('Fall Prevention Initiative', ((Map<String, Object>) projects[0]).get('name'));
    }

    @IsTest
    static void parsesIndianResumeLayout() {
        String text = String.join(new List<String>{
            'SHASHANK C N',
            'Bengaluru,Karnataka',
            '+91-6363568750   shashank@example.com',
            'PROJECTS',
            'Resume Studio | LWC, Apex, Flows',
            '- Built a managed package.',
            'EXPERIENCE',
            'Praxiom Services Jan 2026 - Present',
            'Salesforce Developer',
            'TECHNICAL SKILLS',
            'Languages: Java, C++, SQL',
            'Developer Tools: VS Code, GitHub',
            'CERTIFICATIONS',
            'Web Developments -Udemy',
            'EXTRACURRICULAR',
            'State level Kabaddi player'
        }, '\n');
        Map<String, Object> r = RuleBasedResumeParser.parse(text);
        Map<String, Object> p = (Map<String, Object>) r.get('personalInfo');
        Assert.areEqual('Shashank', p.get('firstName'));
        Assert.areEqual('Bengaluru', p.get('city'));
        Assert.areEqual('Karnataka', p.get('state'));
        Assert.areEqual('India', p.get('country'));
        Assert.areEqual('+91-6363568750', p.get('phone'));

        List<Object> technical = (List<Object>) ((Map<String, Object>) r.get('skills')).get('technical');
        Assert.isTrue(technical.contains('Java'));
        Assert.isTrue(technical.contains('GitHub'));
        Assert.isTrue(((List<Object>) r.get('languages')).isEmpty());

        List<Object> certs = (List<Object>) r.get('certifications');
        Assert.areEqual(1, certs.size());
        Assert.areEqual('Web Developments', ((Map<String, Object>) certs[0]).get('name'));
        Assert.areEqual('Udemy', ((Map<String, Object>) certs[0]).get('issuer'));

        Map<String, Object> project = (Map<String, Object>) ((List<Object>) r.get('projects'))[0];
        Assert.areEqual('Resume Studio', project.get('name'));
        Assert.areEqual(3, ((List<Object>) project.get('technologies')).size());

        Map<String, Object> job = (Map<String, Object>) ((List<Object>) r.get('workExperience'))[0];
        Assert.areEqual('Praxiom Services', job.get('company'));
        Assert.areEqual('Salesforce Developer', job.get('title'));
    }

    @IsTest
    static void normalizesDates() {
        Assert.areEqual('08/01/2019', RuleBasedResumeParser.normalizeDate('Aug 2019'));
        Assert.areEqual('03/05/2021', RuleBasedResumeParser.normalizeDate('March 5, 2021'));
        Assert.areEqual('09/01/2019', RuleBasedResumeParser.normalizeDate('Sept. \'19'));
        Assert.areEqual('03/01/2020', RuleBasedResumeParser.normalizeDate('3/2020'));
        Assert.areEqual('12/25/2020', RuleBasedResumeParser.normalizeDate('12/25/2020'));
        Assert.areEqual('01/01/2015', RuleBasedResumeParser.normalizeDate('2015'));
        Assert.areEqual('Present', RuleBasedResumeParser.normalizeDate('Current'));
        Assert.isNull(RuleBasedResumeParser.normalizeDate('sometime'));
        Assert.isNull(RuleBasedResumeParser.normalizeDate(null));
        Assert.areEqual('06/01/2024', RuleBasedResumeParser.normalizeDate('Summer 2024'));
        Assert.areEqual('03/21/2020', RuleBasedResumeParser.normalizeDate('21/03/2020'));
        Assert.areEqual('03/21/2020', RuleBasedResumeParser.normalizeDate('21-03-2020'));
    }

    @IsTest
    static void parsesDayFirstDatesSeasonsAndMonthRanges() {
        String text = String.join(new List<String>{
            'Senior Clinical Informatics Nurse    21/03/2020 – Present',
            'Apollo Hospitals | Hyderabad, TG',
            'Nurse Informatics Specialist    01/06/2017 – 02/03/2020',
            'Yashoda Hospitals | Secunderabad, TG',
            'Travel PTA with National Staffing Solutions (Summer 2024 – Present)',
            'Contract Physical Therapist, Park Rose Care Center, Tacoma, WA August-December 2024'
        }, '\n');
        List<Object> jobs = (List<Object>) RuleBasedResumeParser.parse(text).get('workExperience');
        Assert.areEqual(4, jobs.size());
        Map<String, Object> j1 = (Map<String, Object>) jobs[0];
        Assert.areEqual('03/21/2020', j1.get('startDate'));
        Assert.areEqual('Apollo Hospitals', j1.get('company'));
        Map<String, Object> j2 = (Map<String, Object>) jobs[1];
        Assert.areEqual('06/01/2017', j2.get('startDate'), 'whole resume is DD/MM, so 01/06 is 1 June');
        Map<String, Object> j3 = (Map<String, Object>) jobs[2];
        Assert.areEqual('Travel PTA', j3.get('title'));
        Assert.areEqual('National Staffing Solutions', j3.get('company'));
        Assert.areEqual('06/01/2024', j3.get('startDate'));
        Map<String, Object> j4 = (Map<String, Object>) jobs[3];
        Assert.areEqual('08/01/2024', j4.get('startDate'));
        Assert.areEqual('12/01/2024', j4.get('endDate'));
        Assert.areEqual('Park Rose Care Center', j4.get('company'));
    }

    @IsTest
    static void parsesFuzzyHeadingsSingleNameAndSettings() {
        String text = String.join(new List<String>{
            'NANDITHA, MS-SLP',
            'nanditha@example.com | 8971790345',
            'CLINICAL EXPERIENCE',
            'INOVA FAIRFAX HOSPITAL Woodburn, VA',
            'Graduate SLP Intern, Inpatient Care Jan 2025 – Apr 2025',
            'GALLAUDET UNIVERSITY HEARING & SPEECH CENTER Washington, D.C.',
            'Graduate SLP Intern Sep 2023 – Apr 2024',
            'EDUCATIONGallaudet University, Washington D.C.',
            'Core Technical & Delivery Skills:',
            'Epic, Net Health',
            'LANGUAGES',
            'Spanish (B1/Conversational)'
        }, '\n');
        Map<String, Object> r = RuleBasedResumeParser.parse(text);
        Map<String, Object> p = (Map<String, Object>) r.get('personalInfo');
        Assert.areEqual('Nanditha', p.get('fullName'));
        Assert.areEqual('Nanditha', p.get('lastName'));
        Assert.isNull(p.get('state'), '"MS-SLP" is a credential, not Mississippi');

        List<Object> jobs = (List<Object>) r.get('workExperience');
        Map<String, Object> j1 = (Map<String, Object>) jobs[0];
        Assert.areEqual('Graduate SLP Intern - Inpatient Care', j1.get('title'));
        Assert.areEqual('INOVA FAIRFAX HOSPITAL', j1.get('company'));
        Map<String, Object> j2 = (Map<String, Object>) jobs[1];
        Assert.areEqual('GALLAUDET UNIVERSITY HEARING & SPEECH CENTER', j2.get('company'));
        Assert.areEqual('DC', j2.get('state'));

        Map<String, Object> edu = (Map<String, Object>) ((List<Object>) r.get('education'))[0];
        Assert.areEqual('Gallaudet University', edu.get('institution'));
        List<Object> technical = (List<Object>) ((Map<String, Object>) r.get('skills')).get('technical');
        Assert.isTrue(technical.contains('Net Health'));
        Map<String, Object> lang = (Map<String, Object>) ((List<Object>) r.get('languages'))[0];
        Assert.areEqual('B1/Conversational', lang.get('proficiency'));
    }

    @IsTest
    static void parsesSideBySideSectionsAndSpecialties() {
        String text = String.join(new List<String>{
            'JAMES TURNER',
            '132 Cedar Road, Charlotte, NC | 704-555-0561 | james@example.com',
            'WORK EXPERIENCE',
            'Senior Physician Assistant, Family Medicine          Jan 2020 - Present',
            'Carolina Family Health Partners - Charlotte, NC',
            '• Supervise a team of 6 medical assistants.',
            'EDUCATION                                  SKILLS & LICENSE',
            'Master of Physician Assistant Studies (MPAS)       Core: Primary Care, Diagnostics',
            'DUKE UNIVERSITY SCHOOL OF MEDICINE | 2015 - 2017    License: North Carolina PA License #PA-034718 (Active)',
            'Bachelor of Science in Biology',
            'UNIVERSITY OF NORTH CAROLINA AT CHAPEL HILL | 2011 -',
            '2015',
            'CONTINUING EDUCATION                      AWARDS & HONORS',
            '• Advanced Diabetes Management Course (2021) • Provider of the Year (2023)'
        }, '\n');
        Map<String, Object> r = RuleBasedResumeParser.parse(text);
        List<Object> jobs = (List<Object>) r.get('workExperience');
        Assert.areEqual(1, jobs.size(), 'education must not be read as jobs');
        Map<String, Object> job = (Map<String, Object>) jobs[0];
        Assert.areEqual('Senior Physician Assistant - Family Medicine', job.get('title'));
        Assert.areEqual('Carolina Family Health Partners', job.get('company'));

        List<Object> edu = (List<Object>) r.get('education');
        Assert.areEqual(2, edu.size());
        Assert.areEqual('DUKE UNIVERSITY SCHOOL OF MEDICINE', ((Map<String, Object>) edu[0]).get('institution'));
        Assert.areEqual('01/01/2015', ((Map<String, Object>) edu[1]).get('endYear'), 'range split over two lines is rejoined');

        List<Object> technical = (List<Object>) ((Map<String, Object>) r.get('skills')).get('technical');
        Assert.isTrue(technical.contains('Primary Care'));
        Boolean licenseFound = false;
        for (Object o : (List<Object>) r.get('certifications')) {
            Map<String, Object> c = (Map<String, Object>) o;
            if (c.get('credentialId') == 'PA-034718') {
                licenseFound = true;
                Assert.areEqual('North Carolina PA License', c.get('name'));
            }
        }
        Assert.isTrue(licenseFound);
        Assert.areEqual(1, ((List<Object>) r.get('awards')).size());
    }

    @IsTest
    static void parsesInitialsSurnameAndPercentageGrades() {
        String text = String.join(new List<String>{
            'SHASHANK C N', 'Bengaluru, Karnataka', '+91-6363568750 shashank@example.com',
            'EDUCATION',
            'Nitte Meenakshi Institute of Technology 2021-2025',
            'Bachelor of technology in Information science - CGPA - 9.2 Bengaluru, Karnataka',
            'Global Times PU College 2019-2021',
            'Percentage - 98.6% Hassan, Karnataka',
            'S.A.V.S School 2018-2019',
            '93.5% Hassan, Karnataka'
        }, '\n');
        Map<String, Object> r = RuleBasedResumeParser.parse(text);
        Map<String, Object> p = (Map<String, Object>) r.get('personalInfo');
        Assert.areEqual('Shashank', p.get('firstName'));
        Assert.areEqual('C N', p.get('lastName'));
        List<Object> edu = (List<Object>) r.get('education');
        Assert.areEqual(3, edu.size());
        Assert.areEqual('9.2', ((Map<String, Object>) edu[0]).get('grade'));
        Assert.areEqual('98.6%', ((Map<String, Object>) edu[1]).get('grade'));
        Assert.areEqual('93.5%', ((Map<String, Object>) edu[2]).get('grade'));

        Map<String, Object> us = (Map<String, Object>) RuleBasedResumeParser.parse(
            'John A Smith\njohn@example.com\nEDUCATION\nBoston University, GPA: 3.8/4.0').get('personalInfo');
        Assert.areEqual('Smith', us.get('lastName'));
    }

    @IsTest
    static void parsesOcrLayoutWithDetachedDatesAndStrayReferences() {
        String text = String.join(new List<String>{
            'MAYA LIN',
            'New York, NY | t. 212-55     = maya lin. dmd@reallygre',
            'WORK EXPERIENCE',
            'Senior Cosmetic & Restorative Dentist',
            'Columbia University Dental Center - New York, NY',
            '• Supervise a team of 6 post-graduate dental fellows.',
            'Associate General Dentist',
            'Manhattan Family Dental Center - New York, NY',
            '• Managed a caseload of 15 restorative outpatient clients daily.',
            'Jan 2020 - Present',
            'Jun 2017 - Jan 2020',
            'EDUCATION',
            'Doctor of Dental Medicine (DMD)',
            'COLUMBIA UNIVERSITY COLLEGE OF DENTAL MEDICINE | 2013 - 2017',
            'Bachelor of Science in Biology',
            'HUNTER COLLEGE, CUNY | 2009 - 2013',
            'SKILLS & LICENSE',
            '• Digital Intraoral Scanning',
            'Coursework: Pre-Dentistry, Chemistry, Cell Biology',
            'AWARDS & HONORS',
            '• Columbia University Dental Clinician of the Year (2023)',
            'MARK DOWNEY, DDS - Manhattan Family Dental / Lead | P: 212-555-1204 | E:',
            'm.downey@manhattanfamily.com'
        }, '\n');
        Map<String, Object> r = RuleBasedResumeParser.parse(text);

        Map<String, Object> p = (Map<String, Object>) r.get('personalInfo');
        Assert.isNull(p.get('email'), 'a reference email must never become the candidate email');
        Assert.isNull(p.get('phone'), 'a reference phone must never become the candidate phone');

        List<Object> jobs = (List<Object>) r.get('workExperience');
        Assert.areEqual(2, jobs.size());
        Map<String, Object> j1 = (Map<String, Object>) jobs[0];
        Assert.areEqual('Senior Cosmetic & Restorative Dentist', j1.get('title'));
        Assert.areEqual('Columbia University Dental Center', j1.get('company'));
        Assert.areEqual('Present', j1.get('endDate'));
        Assert.areEqual(1, ((List<Object>) j1.get('responsibilities')).size());
        Map<String, Object> j2 = (Map<String, Object>) jobs[1];
        Assert.areEqual('Associate General Dentist', j2.get('title'));
        Assert.areEqual('06/01/2017', j2.get('startDate'));

        List<Object> edu = (List<Object>) r.get('education');
        Assert.areEqual('Doctor of Dental Medicine (DMD)', ((Map<String, Object>) edu[0]).get('degree'));
        Assert.isNull(((Map<String, Object>) edu[1]).get('city'));

        List<Object> technical = (List<Object>) ((Map<String, Object>) r.get('skills')).get('technical');
        Assert.areEqual(1, technical.size(), 'coursework is not a skill: ' + technical);
        Assert.areEqual(1, ((List<Object>) r.get('awards')).size());
        Assert.areEqual(2, ((List<Object>) r.get('references')).size());
    }

    @IsTest
    static void parsesQaTwoColumnOcrBrokenRangesAndSchoolQualifications() {
        // RP_005 / RP_006: education + skills joined on one OCR line
        String jessica = String.join(new List<String>{
            'JESSICA RABBIT', 'jessica@example.com',
            'EDUCATION                                                    SKILLS & LICENSE',
            'Master of Social Work (Clinical Concentration) • Hospice Care Pathways • Palliative Support Plans',
            'UNIVERSITY OF TEXAS AT AUSTIN | Jan 2015 - May 2017 • Grief & Bereavement Groups • Medicare Hospice Benefits',
            'BA Sociology • Family Systems Therapy • Resource Allocation Control',
            'UNIVERSITY OF TEXAS AT AUSTIN | Jan 2011 - Dec 2014        License: Texas Licensed Clinical Social Worker #LCSW-93028 (Active)',
            'AWARDS & HONORS',
            '• Austin Hospice Leadership Excellence Honors (2023)'
        }, '\n');
        Map<String, Object> r = RuleBasedResumeParser.parse(jessica);
        List<Object> edu = (List<Object>) r.get('education');
        Assert.areEqual(2, edu.size(), 'two schools: ' + edu);
        Map<String, Object> e1 = (Map<String, Object>) edu[0];
        Assert.areEqual('UNIVERSITY OF TEXAS AT AUSTIN', e1.get('institution'));
        Assert.areEqual('Master of Social Work', e1.get('degree'));
        Assert.areEqual('01/01/2015', e1.get('startYear'));
        Assert.areEqual('BA', ((Map<String, Object>) edu[1]).get('degree'));
        List<Object> technical = (List<Object>) ((Map<String, Object>) r.get('skills')).get('technical');
        Assert.isTrue(technical.contains('Hospice Care Pathways'), 'skills: ' + technical);
        Assert.areEqual(6, technical.size(), 'skills: ' + technical);

        // RP_004: range broken across lines + full degree name with abbreviation
        String emily = String.join(new List<String>{
            'EMILY CARTER', 'emily@example.com',
            'EDUCATION                                                            SKILLS & LICENSE',
            'Master of Science in Nursing (MSN)                               Core: Critical Care Nursing',
            'BOSTON COLLEGE, CONNELL SCHOOL OF NURSING | 2015 Assessment, Wound Care',
            '-2017                                                                Systems: Epic EMR (Expert), Cerner',
            'Bachelor of Science in Nursing (BSN)',
            'UNIVERSITY OF MASSACHUSETTS AMHERST | 2011 - 2015'
        }, '\n');
        List<Object> emilyEdu = (List<Object>) RuleBasedResumeParser.parse(emily).get('education');
        Map<String, Object> msn = (Map<String, Object>) emilyEdu[0];
        Assert.areEqual('Master of Science in Nursing (MSN)', msn.get('degree'));
        Assert.areEqual('Nursing', msn.get('field'));
        Assert.areEqual('01/01/2015', msn.get('startYear'));
        Assert.areEqual('01/01/2017', msn.get('endYear'));
        Assert.areEqual('Bachelor of Science in Nursing (BSN)', ((Map<String, Object>) emilyEdu[1]).get('degree'));

        // RP_003: "Grade 12 - PCMC | 2019-2021" before its college line
        String nanditha = String.join(new List<String>{
            'NANDITHA K', 'nanditha@example.com', 'EDUCATION:',
            'B.E. in Information Science and Engineering | 2021-2025',
            'SJCIT College of Engineering, Chikballapur, Karnataka , India.',
            'Percentage : 80.06%',
            'Grade 12 - PCMC | 2019-2021',
            'S B G N S Rural Composite PU college, Chikballapur, Karnataka , India.',
            'Percentage : 75%'
        }, '\n');
        List<Object> nEdu = (List<Object>) RuleBasedResumeParser.parse(nanditha).get('education');
        Assert.areEqual(2, nEdu.size());
        Map<String, Object> pu = (Map<String, Object>) nEdu[1];
        Assert.areEqual('Grade 12', pu.get('degree'));
        Assert.areEqual('PCMC', pu.get('field'));
        Assert.areEqual('01/01/2019', pu.get('startYear'));
        Assert.areEqual('01/01/2021', pu.get('endYear'));
        Assert.areEqual('S B G N S Rural Composite PU college', pu.get('institution'));
        Assert.areEqual('75%', pu.get('grade'));
        Assert.areEqual('80.06%', ((Map<String, Object>) nEdu[0]).get('grade'));
    }

    @IsTest
    static void addsDerivedFieldsForOrgMappings() {
        Map<String, Object> data = (Map<String, Object>) JSON.deserializeUntyped(
            '{"workExperience":[' +
            '{"title":"Senior Nurse","company":"Mass General","location":"Boston, MA","city":"Boston","state":"MA",' +
            '"startDate":"01/01/2020","endDate":"Present","isCurrent":true},' +
            '{"title":"Staff Nurse","company":"Tufts Medical","startDate":"06/01/2017","endDate":"01/01/2020","isCurrent":false}],' +
            '"education":[{"degree":"Bachelor of Science","field":"Nursing","institution":"UMass","city":"Amherst",' +
            '"state":"MA","startYear":"01/01/2011","endYear":"01/01/2015"}],' +
            '"previousTitles":"Kept From AI"}');
        RuleBasedResumeParser.addDerivedFields(data);
        Assert.areEqual('Tufts Medical', data.get('previousEmployers'), 'the current employer is not a previous one');
        Assert.areEqual('Kept From AI', data.get('previousTitles'), 'provider values are never overwritten');
        String jobs = (String) data.get('employmentSummaryText');
        Assert.isTrue(jobs.startsWith('Senior Nurse - Mass General, Boston, MA (01/01/2020 - Present)'), jobs);
        Assert.areEqual('Bachelor of Science in Nursing - UMass (01/01/2011 - 01/01/2015)', data.get('educationSummaryText'));
        Map<String, Object> e = (Map<String, Object>) ((List<Object>) data.get('education'))[0];
        Assert.areEqual('01/01/2015', e.get('eduEndDate'));
        Assert.areEqual('Amherst', e.get('eduCity'));
        Assert.areEqual('MA', e.get('eduState'));
        Assert.areEqual('Boston', ((Map<String, Object>) ((List<Object>) data.get('workExperience'))[0]).get('empCity'));

        String json = RuleBasedResumeParser.addDerivedFields('{"workExperience":[{"company":"Acme"}]}');
        Assert.isTrue(json.contains('"previousEmployers":"Acme"'), json);
        Assert.areEqual('not json', RuleBasedResumeParser.addDerivedFields('not json'));
    }

    @IsTest
    static void parsesUkLocation() {
        String text = String.join(new List<String>{
            'ALASTAIR MURRAY', '151 OLD FORT ROAD', 'SHOREHAM-BY-SEA', 'BN43 5HL',
            'Email: alastair@example.com', 'Key Skills:', 'Customer Success / Salesforce / SaaS'
        }, '\n');
        Map<String, Object> r = RuleBasedResumeParser.parse(text);
        Map<String, Object> p = (Map<String, Object>) r.get('personalInfo');
        Assert.areEqual('United Kingdom', p.get('country'));
        Assert.areEqual('BN43 5HL', p.get('pincode'));
        Assert.areEqual('Shoreham-By-Sea', p.get('city'));
        List<Object> technical = (List<Object>) ((Map<String, Object>) r.get('skills')).get('technical');
        Assert.areEqual(3, technical.size());
    }

    @IsTest
    static void resolvesText() {
        Assert.areEqual('given', RuleBasedResumeParser.resolveText(null, null, 'a.pdf', 'given'));
        String b64 = EncodingUtil.base64Encode(Blob.valueOf('plain resume'));
        Assert.areEqual('plain resume', RuleBasedResumeParser.resolveText(b64, 'text/plain', 'a.txt', null));
        Assert.isNull(RuleBasedResumeParser.resolveText(b64, 'application/pdf', 'scan.pdf', null));
        Assert.isNull(RuleBasedResumeParser.resolveText(null, null, null, null));
    }

    @IsTest
    static void throwsFriendlyErrorWhenNoText() {
        try {
            RuleBasedResumeParser.parseOrThrow('   ');
            Assert.fail('Expected an exception');
        } catch (AuraHandledException e) {
            Assert.areEqual(RuleBasedResumeParser.NO_TEXT_MESSAGE, e.getMessage());
        }
    }

    // ─── Integration with the upload-resume parser (ResumeParserController.parseResume) ───

    @IsTest
    static void uploadParserParsesResume() {
        System.runAs(RspTestUsers.rspUser()) {
            String html = '<html><body><p>Jane Doe</p><p>jane.doe@example.com</p>' +
                          '<h2>Experience</h2><p>Charge Nurse   2016 - 2019</p><p>Parkland Hospital</p></body></html>';
            Test.startTest();
            String res = ResumeParserController.parseResume(
                EncodingUtil.base64Encode(Blob.valueOf(html)), 'text/html', 'resume.html', null
            );
            Test.stopTest();

            Map<String, Object> wrapper = (Map<String, Object>) JSON.deserializeUntyped(res);
            Assert.areEqual('Standard Parser', wrapper.get('providerName'));
            Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped((String) wrapper.get('parsedJson'));
            Map<String, Object> p = (Map<String, Object>) parsed.get('personalInfo');
            Assert.areEqual('Jane', p.get('firstName'));
            Assert.areEqual('jane.doe@example.com', p.get('email'));
            Map<String, Object> job = (Map<String, Object>) ((List<Object>) parsed.get('workExperience'))[0];
            Assert.areEqual('Charge Nurse', job.get('title'));
            Assert.areEqual('Parkland Hospital', job.get('company'));

            // parseResumeText returns only the parsed JSON
            String onlyJson = ResumeParserController.parseResumeText(
                EncodingUtil.base64Encode(Blob.valueOf(html)), 'text/html', 'resume.html', null);
            Assert.isTrue(onlyJson.contains('jane.doe@example.com'));
        }
    }

    @IsTest
    static void uploadParserReportsUnreadableFile() {
        System.runAs(RspTestUsers.rspUser()) {
            try {
                ResumeParserController.parseResume(
                    EncodingUtil.base64Encode(Blob.valueOf('binary')), 'image/png', 'photo.png', null
                );
                Assert.fail('Expected an exception');
            } catch (AuraHandledException e) {
                Assert.areEqual(RuleBasedResumeParser.NO_TEXT_MESSAGE, e.getMessage());
            }
        }
    }

    // ─── Integration with the home parser (no callout mock: proves no external call is made) ───

    private static Resume_Parser_Mapping__mdt mapping(String field, String node) {
        return new Resume_Parser_Mapping__mdt(
            Target_Object__c = 'Contact', Field_API_Name__c = field, JSON_Node_Path__c = node,
            Always_Update__c = true, Update_if_Empty__c = false
        );
    }

    private static void useRuleBasedMappings() {
        HomeResumeParserController.testMappings = new List<Resume_Parser_Mapping__mdt>{
            mapping('FirstName', 'personalInfo.firstName'),
            mapping('LastName', 'personalInfo.lastName'),
            mapping('Email', 'personalInfo.email')
        };
    }

    @IsTest
    static void homeParserCreatesContact() {
        System.runAs(RspTestUsers.rspUser()) {
            useRuleBasedMappings();
            Test.startTest();
            Map<String, Object> res = HomeResumeParserController.parseAndCreateContact(
                null, 'text/plain', 'jane.txt', NURSE_RESUME, null, null, null, null
            );
            Test.stopTest();

            Id contactId = (Id) res.get('contactId');
            Assert.isNotNull(contactId);
            Contact c = [SELECT FirstName, LastName, Email FROM Contact WHERE Id = :contactId WITH USER_MODE];
            Assert.areEqual('Jane', c.FirstName);
            Assert.areEqual('Doe', c.LastName);
            Assert.areEqual('jane.doe@example.com', c.Email);
            Assert.areEqual(HomeResumeParserController.PARSER_LABEL, res.get('keyUsed'));
        }
    }

    @IsTest
    static void homeParserReportsUnreadableFile() {
        System.runAs(RspTestUsers.rspUser()) {
            useRuleBasedMappings();
            String scanned = EncodingUtil.base64Encode(Blob.valueOf('%PDF-1.4 binary image data'));
            try {
                HomeResumeParserController.parseAndCreateContact(
                    scanned, 'application/pdf', 'scan.pdf', null, null, null, null, null
                );
                Assert.fail('Expected an exception');
            } catch (AuraHandledException e) {
                Assert.areEqual(RuleBasedResumeParser.NO_TEXT_MESSAGE, e.getMessage());
            }
        }
    }
}
