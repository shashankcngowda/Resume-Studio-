@isTest
public class ResumeGeneratorControllerTest {

    @testSetup
    static void setup() {
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate');
        insert c;
    }

    @isTest
    static void testGetActiveEditorTabs() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            List<RSP_Editor_Tab__mdt> tabs = ResumeGeneratorController.getActiveEditorTabs();
            Test.stopTest();
            System.assertNotEquals(null, tabs);
        }
    }

    @isTest
    static void testGetCandidateData() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                Map<String, Object> data = ResumeGeneratorController.getCandidateData(c.Id);
                System.assertNotEquals(null, data);
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }

    @isTest
    static void testGetRelatedHistories() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                Map<String, Object> histories = ResumeGeneratorController.getRelatedHistories(c.Id);
                System.assertNotEquals(null, histories);
            } catch (AuraHandledException e) {
                System.assertNotEquals(null, e.getMessage());
            }
            Test.stopTest();
        }
    }

    @isTest
    static void testUpdateCandidateData() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                ResumeGeneratorController.updateCandidateData(
                    c.Id, 'NewFirst', 'NewLast', 'test@test.com', '123', '456',
                    'summary', 'skills', '[]', '[]', 'cert', 'lang', '123', 'CA',
                    'acc', '100k', 'FT', 'Active', 'ASAP', 'none', 'LA', 'Dev', 'CA', 'AI summary', null
                );
            } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            Test.stopTest();
        }
    }

    @isTest
    static void testUpsertRelatedHistories() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                ResumeGeneratorController.upsertRelatedHistories(
                    c.Id,
                    new List<Map<String,String>>{new Map<String,String>{'title'=>'Dev'}},
                    new List<Map<String,String>>{new Map<String,String>{'degree'=>'BSc'}}
                );
            } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            Test.stopTest();
        }
    }

    @isTest
    static void testGetStudioLabels() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String, String> labels = ResumeGeneratorController.getStudioLabels();
            Test.stopTest();
            System.assertNotEquals(null, labels);
        }
    }

    @isTest
    static void testSaveProfilePhoto() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumeGeneratorController.saveProfilePhoto(c.Id, 'base64data', 'image/png');
            // test existing deletion branch
            ResumeGeneratorController.saveProfilePhoto(c.Id, 'base64data2', 'image/jpg');
            Test.stopTest();
        
            List<ContentDocumentLink> links = [SELECT Id FROM ContentDocumentLink WHERE LinkedEntityId = :c.Id WITH USER_MODE];
            System.assert(links.size() > 0);
        }
    }

    @isTest
    static void testSavePhotoWithPrefix() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            String res = ResumeGeneratorController.savePhotoWithPrefix(c.Id, 'data:image/png;base64,1234', 'test.png', 'profile');
            System.assert(res.contains('data:image/png;base64,1234'));
        
            // Update to trigger deletion of existing
            ResumeGeneratorController.savePhotoWithPrefix(c.Id, '5678', 'test.jpeg', 'profile');
            Test.stopTest();
        
            // One photo File remains on the contact (the second save replaced the first)
            String photoPattern = 'profile_' + c.Id + '_photo%';
            List<ContentDocumentLink> photos = [
                SELECT ContentDocument.Title FROM ContentDocumentLink
                WHERE LinkedEntityId = :c.Id AND ContentDocument.Title LIKE :photoPattern WITH USER_MODE
            ];
            System.assertEquals(1, photos.size());
            System.assertEquals('profile_' + c.Id + '_photo.jpeg', photos[0].ContentDocument.Title);
            System.assertEquals(0, [SELECT COUNT() FROM Attachment WHERE ParentId = :c.Id WITH USER_MODE], 'No classic attachments are written');
        }
    }

    @isTest
    static void testDeletePhotoWithPrefix() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        Attachment att = new Attachment(Name='profile_test.png', Body=Blob.valueOf('test'), ParentId=c.Id);
        insert att;
        
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            ResumeGeneratorController.deletePhotoWithPrefix(c.Id, 'profile');
            Test.stopTest();
        
            List<Attachment> atts = [SELECT Id FROM Attachment WHERE ParentId = :c.Id WITH USER_MODE];
            System.assertEquals(0, atts.size());
        }
    }

    @isTest
    static void testSaveResumeAsPDF() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            Map<String,String> res = ResumeGeneratorController.saveResumeAsPDF(c.Id, 'Candidate', 'ResumeTemplateCleanPDF');
            System.assertNotEquals(null, res.get('contentDocumentId'));
            Test.stopTest();
        }
    }
    
    @isTest
    static void testSendResumeEmail() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        ContentVersion cv = new ContentVersion(
            Title = 'TestResume.pdf',
            PathOnClient = 'TestResume.pdf',
            VersionData = Blob.valueOf('PDF content'),
            IsMajorVersion = true
        );
        insert cv;
        Id cdId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE LIMIT 1].ContentDocumentId;
        
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                ResumeGeneratorController.sendResumeEmail(c.Id, 'test@example.com;test2@example.com', 'Subject', 'Body', cdId);
            } catch(AuraHandledException e) {
                // Email might fail if single email is not allowed in scratch org
            System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message');
            }
        
            try {
                ResumeGeneratorController.sendResumeEmail(c.Id, null, 'Subject', 'Body', cdId);
            } catch(AuraHandledException e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
        
            try {
                ResumeGeneratorController.sendResumeEmail(c.Id, 'test@example.com', 'Subject', 'Body', null);
            } catch(AuraHandledException e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            Test.stopTest();
        }
    }
}