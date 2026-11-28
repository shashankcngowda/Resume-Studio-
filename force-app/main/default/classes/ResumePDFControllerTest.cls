@isTest
public class ResumePDFControllerTest {
    @isTest
    static void testConstructor() {
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate');
        insert c;
        PageReference pr = Page.Resumepdfgenerator;
        pr.getParameters().put('contactId', c.Id);
        pr.getParameters().put('templateId', 'tmpl1');
        Test.setCurrentPage(pr);
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFController ctrl = new ResumePDFController();
            Test.stopTest();
            System.assertNotEquals(null, ctrl);
        }
    }

    @isTest
    static void testConstructorNoContact() {
        PageReference pr = Page.Resumepdfgenerator;
        Test.setCurrentPage(pr);
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumePDFController ctrl = new ResumePDFController();
            Test.stopTest();
            System.assertNotEquals(null, ctrl);
        }
    }
}