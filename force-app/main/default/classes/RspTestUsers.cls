/**
 * Test helper: Resume Studio code runs in USER_MODE (CRUD/FLS enforced), so tests must run as a
 * user that holds the packaged permission sets, exactly like a real Resume Studio user.
 *
 * Usage:
 *     System.runAs(RspTestUsers.rspUser()) { ... }
 */
@isTest
public class RspTestUsers {

    private static User cached;

    /** A user with the running user's profile plus the RSP_User and Resume_Studio_Related_Lists permission sets. */
    public static User rspUser() {
        if (cached != null) return cached;
        String unique = String.valueOf(Datetime.now().getTime()) + String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        User u = new User(
            Alias = 'rspuser', Email = 'rsp.user.' + unique + '@example.com', EmailEncodingKey = 'UTF-8',
            FirstName = 'Rsp', LastName = 'TestUser', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            ProfileId = UserInfo.getProfileId(), TimeZoneSidKey = 'America/Los_Angeles',
            Username = 'rsp.user.' + unique + '@example.com'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            List<PermissionSetAssignment> psas = new List<PermissionSetAssignment>();
            for (PermissionSet ps : [
                SELECT Id FROM PermissionSet WHERE Name IN ('RSP_User', 'Resume_Studio_Related_Lists') WITH USER_MODE
            ]) {
                psas.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id));
            }
            insert psas;
        }
        cached = u;
        return u;
    }
}
