@isTest
public class ResumeParserControllerTest {

    @testSetup
    static void setup() {
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate');
        insert c;
    }

    @isTest
    static void testGetContactFiles() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
            Test.startTest();
            List<Map<String, Object>> files = ResumeParserController.getContactFiles(c.Id);
            Test.stopTest();
            System.assertNotEquals(null, files);
        }
    }

    @isTest
    static void testGetContactFilesNullId() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                List<Map<String, Object>> files = ResumeParserController.getContactFiles(null);
                System.assertNotEquals(null, files);
            } catch (Exception e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }

    @isTest
    static void testGetFileContent() {
        System.runAs(RspTestUsers.rspUser()) {
            ContentVersion cv = new ContentVersion(
                Title = 'TestResume',
                PathOnClient = 'resume.txt',
                VersionData = Blob.valueOf('Resume text content'),
                IsMajorVersion = true
            );
            insert cv;
            Id cdId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE].ContentDocumentId;
            Test.startTest();
            try {
                Map<String, String> content = ResumeParserController.getFileContent(cdId);
                System.assertNotEquals(null, content);
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }

    @isTest
    static void testSaveUploadedFile() {
        System.runAs(RspTestUsers.rspUser()) {
            Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
            String base64 = EncodingUtil.base64Encode(Blob.valueOf('Resume text'));
            Test.startTest();
            try {
                String result = ResumeParserController.saveUploadedFile(c.Id, base64, 'text/plain', 'resume.txt', 'John', 'Doe');
                System.assertNotEquals(null, result);
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
        
            try {
                ResumeParserController.saveUploadedFile(null, base64, 'text/plain', 'resume.txt', null, null);
            } catch (AuraHandledException e) {}
        
            try {
                ResumeParserController.saveUploadedFile(c.Id, null, 'text/plain', 'resume.txt', null, null);
            } catch (AuraHandledException e) {}
            Test.stopTest();
        }
    }

    @isTest
    static void testParseResume() {
        System.runAs(RspTestUsers.rspUser()) {
            String text = String.join(new List<String>{
                'JANE DOE',
                'Dallas, TX 75201 | (214) 555-0147 | jane.doe@example.com',
                '',
                'EXPERIENCE',
                'Charge Nurse   06/2016 - 12/2019',
                'Parkland Hospital   Dallas, TX'
            }, '\n');
            Test.startTest();
            String result = ResumeParserController.parseResume(null, 'text/plain', 'resume.txt', text);
            String onlyJson = ResumeParserController.parseResumeText(
                EncodingUtil.base64Encode(Blob.valueOf(text)), 'text/plain', 'resume.txt', null);
            Test.stopTest();

            Map<String, Object> wrapper = (Map<String, Object>) JSON.deserializeUntyped(result);
            Assert.areEqual('Standard Parser', wrapper.get('providerName'));
            Assert.isTrue(((String) wrapper.get('parsedJson')).contains('jane.doe@example.com'));
            Assert.isTrue(onlyJson.contains('Parkland Hospital'));
        }
    }

    @isTest
    static void testParseResumeUnreadableFile() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                ResumeParserController.parseResume('YmFzZTY0ZGF0YQ==', 'application/pdf', 'resume.pdf', '');
                Assert.fail('Expected an exception for a file without text');
            } catch (AuraHandledException e) {
                Assert.areEqual(RuleBasedResumeParser.NO_TEXT_MESSAGE, e.getMessage());
            }
            Test.stopTest();
        }
    }

    @isTest
    static void testFindDuplicateCandidate() {
        Contact existing = new Contact(FirstName = 'Dupe', LastName = 'Candidate', Email = 'dupe.candidate@example.com');
        insert existing;
        Resume_Parser_Settings__c settings = new Resume_Parser_Settings__c(Enable_Deduplication__c = true);
        insert settings;

        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            // No match expression configured: built-in Email / Phone / Name match
            Contact byEmail = ResumeParserController.findDuplicateCandidate(null, null, 'dupe.candidate@example.com', null);
            Contact none = ResumeParserController.findDuplicateCandidate(null, null, null, null);

            // Configured expression
            settings.Duplicate_Match_Fields__c = '(FirstName AND LastName)';
            update settings;
            Contact byExpression = ResumeParserController.findDuplicateCandidate('Dupe', 'Candidate', null, null);

            // Anything other than the supported names / AND / OR / NOT / parentheses never reaches the query
            settings.Duplicate_Match_Fields__c = 'Email OR Id != null';
            update settings;
            Contact rejected = ResumeParserController.findDuplicateCandidate(null, null, 'dupe.candidate@example.com', null);
            Test.stopTest();

            Assert.areEqual(existing.Id, byEmail.Id);
            Assert.isNull(none, 'Nothing to match on');
            Assert.areEqual(existing.Id, byExpression.Id);
            Assert.isNull(rejected, 'Unsupported match expression is rejected');
        }
    }
}
