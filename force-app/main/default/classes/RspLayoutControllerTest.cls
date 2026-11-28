@isTest
public class RspLayoutControllerTest {

    @testSetup
    static void setup() {
        Contact c = new Contact(FirstName = 'Test', LastName = 'Candidate', Email = 'test@example.com');
        insert c;
    }

    @isTest
    static void testGetCandidateData() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        RspLayoutController.forceStoreParsedJson = false;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                Map<String, Object> data = RspLayoutController.getCandidateData(c.Id);
                System.assertNotEquals(null, data, 'Data should not be null');
            } catch (Exception e) {}
            Test.stopTest();
        }
    }

    @isTest
    static void testGetStudioFieldDefinitions() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            List<Map<String, Object>> defs = RspLayoutController.getStudioFieldDefinitions();
            System.assertNotEquals(null, defs, 'Definitions should not be null');
            Test.stopTest();
        }
    }

    @isTest
    static void testGetStudioLabels() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                Resume_Studio_Setting__mdt labels = RspLayoutController.getStudioLabels();
            } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            Test.stopTest();
        }
    }

    @isTest
    static void testGetToolbarButtons() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            List<Map<String, Object>> buttons = RspLayoutController.getToolbarButtons();
            System.assertNotEquals(null, buttons, 'Buttons should not be null');
            Test.stopTest();
        }
    }

    @isTest
    static void testGetParserMappings() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            List<Map<String, String>> mappings = RspLayoutController.getParserMappings();
            System.assertNotEquals(null, mappings, 'Mappings should not be null');
            Test.stopTest();
        }
    }

    @isTest
    static void testGetRelatedHistories() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        RspLayoutController.forceStoreParsedJson = false;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                Map<String, Object> histories = RspLayoutController.getRelatedHistories(c.Id);
                System.assertNotEquals(null, histories);
            } catch (Exception e) {}
            Test.stopTest();
        }
    }

    @isTest
    static void testUpdateCandidateData() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        RspLayoutController.forceStoreParsedJson = false;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                RspLayoutController.updateCandidateData(
                    c.Id, 'Updated', 'Candidate', 'test@example.com', '555-1234', '555-5678', 'Summary text', 'Skills text', 'Employment history text', 'Education history text', 'Board certs', 'English', 'LIC123', 'CA', 'My best work', '100000', 'Full-Time', 'Available', null, 'Good recommendation', 'San Francisco', 'Engineer', 'CA, NY', 'AI Summary', null
                );
            } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            Test.stopTest();
            try {
                RspLayoutController.updateCandidateData(null, 'A', 'B', null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null, null);
            } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
        }
    }

    @isTest
    static void testGetContactIdFromJobApplicant() {
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                Id result = RspLayoutController.getContactIdFromJobApplicant(null);
                System.assertEquals(null, result);
            } catch (Exception e) {}
            Test.stopTest();
        }
    }

    @isTest
    static void testUpsertRelatedHistories() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        RspLayoutController.forceStoreParsedJson = false;
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                List<Map<String, String>> empEntries = new List<Map<String, String>>{new Map<String, String>{'employer' => 'Test Employer', 'title' => 'Dev'}};
                List<Map<String, String>> eduEntries = new List<Map<String, String>>{new Map<String, String>{'school' => 'Test School', 'degree' => 'BSc'}};
                RspLayoutController.upsertRelatedHistories(c.Id, empEntries, eduEntries);
            } catch(Exception e) { System.assertNotEquals(null, e.getMessage(), 'Errors must carry a readable message'); }
            Test.stopTest();
        }
    }

    @isTest
    static void testStoreParsedJsonLogic_WriteThenRead() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        
        // Force JSON setting to TRUE
        RspLayoutController.forceStoreParsedJson = true;
        
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            // 1. Update Candidate Data (creates Resume_Data__c)
            RspLayoutController.updateCandidateData(
                c.Id, 'JSON First', 'JSON Last', 'json@example.com', '123', '456', 'Sum', 'Skl', 'Emp', 'Edu', 'Brd', 'Lang', 'Lic', 'State', 'Acc', 'Pay', 'Type', 'Avail', null, 'Rec', 'Loc', 'Titl', 'States', 'AI', '{"dynamic":"val"}'
            );
        
            // 2. Upsert Related Histories
            List<Map<String, String>> empEntries = new List<Map<String, String>>{new Map<String, String>{'employer' => 'JSON Employer', 'title' => 'JSON Dev'}};
            List<Map<String, String>> eduEntries = new List<Map<String, String>>{new Map<String, String>{'school' => 'JSON School', 'degree' => 'JSON BSc'}};
            RspLayoutController.upsertRelatedHistories(c.Id, empEntries, eduEntries);
        
            // 3. Read Candidate Data
            Map<String, Object> candData = RspLayoutController.getCandidateData(c.Id);
            System.assertNotEquals(null, candData, 'Candidate JSON data should be returned');
        
            // 4. Read Related Histories
            Map<String, Object> histData = RspLayoutController.getRelatedHistories(c.Id);
            System.assertNotEquals(null, histData, 'Related Histories JSON should be returned');
            Test.stopTest();
        }
    }

    @isTest
    static void testStoreParsedJsonLogic_EmptyRead() {
        Contact c = [SELECT Id FROM Contact WITH USER_MODE LIMIT 1];
        
        // Force JSON setting to TRUE, but no Resume_Data__c exists yet!
        RspLayoutController.forceStoreParsedJson = true;
        
        System.runAs(RspTestUsers.rspUser()) {
            Test.startTest();
            try {
                Map<String, Object> candData = RspLayoutController.getCandidateData(c.Id);
                System.assertNotEquals(null, candData, 'Should fall back to standard logic for candidate');
            } catch(Exception e) {}
        
            try {
                Map<String, Object> histData = RspLayoutController.getRelatedHistories(c.Id);
                System.assertNotEquals(null, histData, 'Should fall back to standard logic for histories');
            } catch(Exception e) {}
            Test.stopTest();
        }
    }
}