@SuppressWarnings('PMD.MethodNamingConventions, PMD.ApexUnitTestClassShouldHaveRunAs') // scenario_expectedResult test names; runAs only where user context is under test
@IsTest
private class ComplianceItemSharingTest {

    private static final String ROW_CAUSE = ComplianceItemSharing.REVIEWER_ROW_CAUSE;

    @TestSetup
    static void setup() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard Platform User' LIMIT 1];
        String suffix = String.valueOf(Datetime.now().getTime());
        User reviewer = makeUser(p.Id, 'Reviewer', suffix);
        User manager  = makeUser(p.Id, 'Manager', suffix);
        insert new List<User>{ reviewer, manager };

        Map<String, Id> psIds = new Map<String, Id>();
        for (PermissionSet ps : [SELECT Id, Name FROM PermissionSet
                                 WHERE Name IN ('Compliance_Tracker_User', 'Compliance_Tracker_Manager')]) {
            psIds.put(ps.Name, ps.Id);
        }
        insert new List<PermissionSetAssignment>{
            new PermissionSetAssignment(AssigneeId = reviewer.Id, PermissionSetId = psIds.get('Compliance_Tracker_User')),
            new PermissionSetAssignment(AssigneeId = manager.Id,  PermissionSetId = psIds.get('Compliance_Tracker_Manager'))
        };
    }

    // ---------- helpers ----------
    private static User makeUser(Id profileId, String role, String suffix) {
        return new User(
            LastName = 'CTTest ' + role, Alias = ('ct' + role).left(8),
            Email = 'cttest.' + role.toLowerCase() + '@example.com',
            Username = 'cttest.' + role.toLowerCase() + '.' + suffix + '@example.com',
            ProfileId = profileId, TimeZoneSidKey = 'America/New_York', LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US');
    }
    private static User getUser(String role) {
        return [SELECT Id FROM User WHERE LastName = :('CTTest ' + role) LIMIT 1];
    }
    private static Compliance_Item__c newItem(String name, Id reviewerId) {
        return new Compliance_Item__c(Name = name, Reviewer__c = reviewerId, Risk_Level__c = 'Low',
            Status__c = 'Not Started', Due_Date__c = Date.today().addDays(90));
    }
    private static Integer reviewerShares(Id itemId, Id userId) {
        return [SELECT COUNT() FROM Compliance_Item__Share
                WHERE ParentId = :itemId AND UserOrGroupId = :userId AND RowCause = :ROW_CAUSE];
    }

    // ---------- tests ----------
    @IsTest
    static void insertWithReviewer_createsReadShare() {
        User reviewer = getUser('Reviewer');
        Compliance_Item__c item = newItem('Share Test – Insert', reviewer.Id);
        Test.startTest();
        insert item;
        Test.stopTest();
        Compliance_Item__Share s = [SELECT AccessLevel FROM Compliance_Item__Share
                                    WHERE ParentId = :item.Id AND RowCause = :ROW_CAUSE];
        Assert.areEqual('Read', s.AccessLevel, 'Reviewer should get Read access');
    }

    @IsTest
    static void noReviewer_noShare() {
        Compliance_Item__c item = newItem('Share Test – No Reviewer', null);
        insert item;
        Assert.areEqual(0, [SELECT COUNT() FROM Compliance_Item__Share
                            WHERE ParentId = :item.Id AND RowCause = :ROW_CAUSE]);
    }

    @IsTest
    static void reviewerIsOwner_noShare() {
        Compliance_Item__c item = newItem('Share Test – Owner Reviews', UserInfo.getUserId());
        insert item;
        Assert.areEqual(0, reviewerShares(item.Id, UserInfo.getUserId()),
            'A record cannot be shared with its own owner');
    }

    @IsTest
    static void reviewerChange_movesShare() {
        User reviewer = getUser('Reviewer');
        User manager  = getUser('Manager');
        Compliance_Item__c item = newItem('Share Test – Reviewer Change', reviewer.Id);
        insert item;
        Test.startTest();
        item.Reviewer__c = manager.Id;
        update item;
        Test.stopTest();
        Assert.areEqual(0, reviewerShares(item.Id, reviewer.Id), 'Old reviewer share removed');
        Assert.areEqual(1, reviewerShares(item.Id, manager.Id), 'New reviewer share added');
    }

    @IsTest
    static void reviewerCleared_removesShare() {
        User reviewer = getUser('Reviewer');
        Compliance_Item__c item = newItem('Share Test – Reviewer Cleared', reviewer.Id);
        insert item;
        item.Reviewer__c = null;
        update item;
        Assert.areEqual(0, reviewerShares(item.Id, reviewer.Id));
    }

    /** Test 25b in code: the reviewer keeps access after the owner changes. */
    @IsTest
    static void ownerChange_reviewerKeepsAccess() {
        User reviewer = getUser('Reviewer');
        User manager  = getUser('Manager');
        Compliance_Item__c item = newItem('Share Test – Transfer', reviewer.Id);
        insert item;
        Test.startTest();
        item.OwnerId = manager.Id;
        update item;
        Test.stopTest();
        Assert.areEqual(1, reviewerShares(item.Id, reviewer.Id), 'Share survives the transfer');
        System.runAs(reviewer) {
            List<Compliance_Item__c> visible = [SELECT Id FROM Compliance_Item__c
                                                WHERE Id = :item.Id WITH USER_MODE];
            Assert.areEqual(1, visible.size(), 'Reviewer can still read the item after transfer');
        }
    }

    @IsTest
    static void transferToReviewer_noShareAndNoError() {
        User reviewer = getUser('Reviewer');
        Compliance_Item__c item = newItem('Share Test – Transfer to Reviewer', reviewer.Id);
        insert item;
        item.OwnerId = reviewer.Id;
        update item;
        Assert.areEqual(0, reviewerShares(item.Id, reviewer.Id), 'Owner needs no extra share');
    }

    @IsTest
    static void bulkInsert200_onePerItem() {
        User reviewer = getUser('Reviewer');
        List<Compliance_Item__c> items = new List<Compliance_Item__c>();
        for (Integer i = 0; i < 200; i++) {
            items.add(newItem('Share Test – Bulk ' + i, reviewer.Id));
        }
        Test.startTest();
        insert items;
        Test.stopTest();
        Assert.areEqual(200, [SELECT COUNT() FROM Compliance_Item__Share
                              WHERE UserOrGroupId = :reviewer.Id AND RowCause = :ROW_CAUSE]);
    }
}