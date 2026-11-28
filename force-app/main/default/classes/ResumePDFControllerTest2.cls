@isTest
public class ResumePDFControllerTest2 {
    
    @testSetup
    static void setup() {
        Account acc = new Account(Name = 'Test Account');
        insert acc;
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate', Email = 'test@example.com', AccountId = acc.Id);
        insert c;
    }

    @isTest
    static void testAllParams() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        
        PageReference pageRef = new PageReference('/apex/ResumePDF');
        Test.setCurrentPage(pageRef);
        
        pageRef.getParameters().put('contactId', c.Id);
        pageRef.getParameters().put('templateId', 'tmpl2');
        pageRef.getParameters().put('showPhoto', 'true');
        pageRef.getParameters().put('logoUrl', '/resource/logo');
        
        String jsonData = '{' +
            '"firstName":"John", "lastName":"Doe", "title":"Dev", "email":"x@x.com", "phone":"123", "mobile":"456",' +
            '"currentLocation":"NY", "linkedInUrl":"http://x", "summary":"Sum", "skills":"Apex, JS", ' +
            '"professionalDiscipline":"IT", "yearsOfExperience":"5", "boardCertifications":"Cert1, Cert2", ' +
            '"languagesSpoken":"EN, ES", "licenseNumber":"123", "licenseIssuingState":"NY", "employmentType":"Full", ' +
            '"primarySpecialty":"Apex", "availabilityStatus":"Ready", "availableToStart":"Now", ' +
            '"statesWillWork":"NY", "desiredPay":"100k", "recommendation":"Yes", "mostProudAccomplishment":"Win", ' +
            '"employmentHistory":"Job 1 - Acme\\n2020-2022\\n- did things\\n\\nJob 2 / Corp\\n2022-present\\n* did more", ' +
            '"educationHistory":"BSc - Univ - 2019"' +
        '}';
        pageRef.getParameters().put('resumeData', jsonData);
        
        pageRef.getParameters().put('hiddenFields', 'email,phone,mobile,title,summary,skills,boardCertifications,languagesSpoken,linkedInUrl,currentLocation,yearsOfExperience,licenseNumber,licenseIssuingState,employmentHistory,educationHistory');
        
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFController ctrl = new ResumePDFController();
            Test.stopTest();
        
            System.assertNotEquals(null, ctrl.fullName);
        }
    }
}