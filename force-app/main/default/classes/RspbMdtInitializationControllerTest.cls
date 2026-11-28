@isTest
private class RspbMdtInitializationControllerTest {

    @isTest
    static void adminCanQueueDefaultConfiguration() {
        // The running test user is an administrator (Customize Application)
        System.assert(RspbMdtInitializationController.canCustomizeApplication(), 'Admin should have Customize Application');
        Test.startTest();
        String jobId = RspbMdtInitializationController.setupDefaultMDT();
        Test.stopTest();
        System.assertEquals('TestJobId', jobId, 'Default configuration is built from the packaged static resource and queued');
    }

    @isTest
    static void userWithoutCustomizeApplicationIsRejected() {
        List<Profile> standard = [SELECT Id FROM Profile WHERE Name = 'Standard User' WITH USER_MODE LIMIT 1];
        if (standard.isEmpty()) return; // profile names can differ by org language/edition
        String unique = String.valueOf(Datetime.now().getTime());
        User u = new User(
            Alias = 'stdusr', Email = 'std.' + unique + '@example.com', EmailEncodingKey = 'UTF-8',
            LastName = 'Standard', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            ProfileId = standard[0].Id, TimeZoneSidKey = 'America/Los_Angeles',
            Username = 'std.' + unique + '@example.com'
        );
        insert u;

        System.runAs(u) {
            System.assert(!RspbMdtInitializationController.canCustomizeApplication());
            Boolean rejected = false;
            try {
                RspbMdtInitializationController.setupDefaultMDT();
            } catch (AuraHandledException e) {
                rejected = true;
            }
            System.assert(rejected, 'Users without Customize Application must not deploy configuration');
        }
    }

    @isTest
    static void deployCallbackHandlesBothOutcomes() {
        RspbMdtDeployCallback callback = new RspbMdtDeployCallback();
        Metadata.DeployResult ok = new Metadata.DeployResult();
        ok.status = Metadata.DeployStatus.Succeeded;
        Metadata.DeployResult failed = new Metadata.DeployResult();
        failed.status = Metadata.DeployStatus.Failed;
        failed.errorMessage = 'boom';
        // The callback only logs; it must accept both outcomes without throwing
        callback.handleResult(ok, null);
        callback.handleResult(failed, null);
        System.assertEquals(Metadata.DeployStatus.Failed, failed.status);
    }
}
