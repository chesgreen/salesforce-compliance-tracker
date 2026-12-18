/**
 * @description Unit tests for ComplianceItemRestResource (Phase 2D).
 *   Calls the endpoint the way the platform does (RestContext) as three users:
 *   RestReader (read-only perm set, reviewer of one item), RestManager (manager perm set),
 *   RestOutsider (no perm set = no object access). None has a role, so only the
 *   reviewer share gives the reader access.
 */
@IsTest
@SuppressWarnings('PMD.MethodNamingConventions')
private class ComplianceItemRestResourceTest {

    private static final String SHARED_ITEM = 'API Test Shared';
    private static final String PRIVATE_ITEM = 'API Test Private';
    private static final String REGULATION = 'OSHA 1910.178';
    private static final String CATEGORY = 'Workplace Safety';

    @TestSetup
    static void setup() {
        Id profileId = [SELECT Id FROM Profile WHERE Name = 'Standard Platform User' LIMIT 1].Id;
        User reader = newUser('RestReader', profileId);
        User manager = newUser('RestManager', profileId);
        User outsider = newUser('RestOutsider', profileId);
        insert new List<User>{ reader, manager, outsider };

        Map<String, Id> permSets = new Map<String, Id>();
        for (PermissionSet ps : [
            SELECT Id, Name FROM PermissionSet
            WHERE Name IN ('Compliance_Tracker_User', 'Compliance_Tracker_Manager')
        ]) {
            permSets.put(ps.Name, ps.Id);
        }
        insert new List<PermissionSetAssignment>{
            new PermissionSetAssignment(AssigneeId = reader.Id, PermissionSetId = permSets.get('Compliance_Tracker_User')),
            new PermissionSetAssignment(AssigneeId = manager.Id, PermissionSetId = permSets.get('Compliance_Tracker_Manager'))
        };

        // Compliance items aren't setup objects: insert them in a runAs block to avoid mixed DML
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert new List<Compliance_Item__c>{
                newItem(SHARED_ITEM, reader.Id), // reviewer = reader -> Apex managed Read share
                newItem(PRIVATE_ITEM, null)      // shared with nobody
            };
        }
    Test.getEventBus().deliver(); // run the share-sync event trigger for the setup items
    }

    // ---------- GET ----------

    @IsTest
    static void getList_reader_seesOnlyHisSharedItem() {
        RestResponse res;
        System.runAs(userNamed('RestReader')) {
            res = callGet('/compliance-items');
        }
        Map<String, Object> body = bodyOf(res);
        Assert.areEqual(200, res.statusCode, 'List should succeed: ' + body);
        Assert.areEqual(1, body.get('count'), 'Reader sees only the item he reviews');
        Map<String, Object> first = (Map<String, Object>) ((List<Object>) body.get('items'))[0];
        Assert.areEqual(SHARED_ITEM, first.get('name'), 'The shared item is the one listed');
    }

    @IsTest
    static void getOne_reader_returnsItemFields() {
        Id itemId = itemNamed(SHARED_ITEM);
        RestResponse res;
        System.runAs(userNamed('RestReader')) {
            res = callGet('/compliance-items/' + itemId);
        }
        Map<String, Object> body = bodyOf(res);
        Assert.areEqual(200, res.statusCode, 'Shared item should be returned: ' + body);
        Assert.areEqual(String.valueOf(itemId), body.get('id'), 'Same record');
        Assert.areEqual(REGULATION, body.get('regulation'), 'Regulation returned');
        Assert.areEqual('Low', body.get('riskLevel'), 'Risk level returned');
        Assert.areEqual('RestReader', String.valueOf(body.get('reviewerName')).substringAfter(' '), 'Reviewer name returned');
    }

    @IsTest
    static void getOne_itemNotShared_returns404() {
        Id itemId = itemNamed(PRIVATE_ITEM);
        RestResponse res;
        System.runAs(userNamed('RestReader')) {
            res = callGet('/compliance-items/' + itemId);
        }
        Assert.areEqual(404, res.statusCode, 'An item the reader cannot see is not found');
        Assert.areEqual('NOT_FOUND', bodyOf(res).get('errorCode'), 'Error code');
    }

    @IsTest
    static void getOne_badIds_return400() {
        User reader = userNamed('RestReader');
        RestResponse notAnId;
        RestResponse wrongObject;
        System.runAs(reader) {
            notAnId = callGet('/compliance-items/not-an-id');
            wrongObject = callGet('/compliance-items/' + reader.Id); // a real Id, but a User
        }
        Assert.areEqual(400, notAnId.statusCode, 'Malformed Id');
        Assert.areEqual('INVALID_ID', bodyOf(notAnId).get('errorCode'), 'Error code for a malformed Id');
        Assert.areEqual(400, wrongObject.statusCode, 'Id of another object');
        Assert.areEqual('INVALID_ID', bodyOf(wrongObject).get('errorCode'), 'Error code for another object');
    }

    @IsTest
    static void noObjectAccess_listIs403_itemIs404() {
        Id itemId = itemNamed(SHARED_ITEM);
        RestResponse listRes;
        RestResponse itemRes;
        System.runAs(userNamed('RestOutsider')) {
            listRes = callGet('/compliance-items');
            itemRes = callGet('/compliance-items/' + itemId);
        }
        Assert.areEqual(403, listRes.statusCode, 'No object access: list is forbidden');
        Assert.areEqual('INSUFFICIENT_ACCESS', bodyOf(listRes).get('errorCode'), 'List error code');
        Assert.areEqual(404, itemRes.statusCode, 'No object access: single item is not found');
    }

    // ---------- POST ----------

    @IsTest
    static void post_manager_creates201WithReviewerShare() {
        User reader = userNamed('RestReader');
        User manager = userNamed('RestManager');
        Map<String, Object> request = validRequest('API Test Created');
        request.put('reviewerId', reader.Id);
        RestResponse res;
        System.runAs(manager) {
            res = callPost(JSON.serialize(request));
        }
        Map<String, Object> body = bodyOf(res);
        Assert.areEqual(201, res.statusCode, 'Manager can create: ' + body);
        Assert.areEqual('Not Started', body.get('status'), 'Default status');
        Assert.areEqual('Medium', body.get('riskLevel'), 'Default risk level');
        Id newId = (Id) body.get('id');
        Assert.areEqual('/services/apexrest/compliance-items/' + newId, res.headers.get('Location'), 'Location header');
        Assert.areEqual(String.valueOf(reader.Id), body.get('reviewerId'), 'Reviewer saved on the item');

        Compliance_Item__c saved = [SELECT OwnerId, Category__c FROM Compliance_Item__c WHERE Id = :newId];
        Assert.areEqual(manager.Id, saved.OwnerId, 'The caller owns the new item');
        Assert.areEqual(CATEGORY, saved.Category__c, 'Category saved');
        Test.getEventBus().deliver();
        Integer shares = [
            SELECT COUNT() FROM Compliance_Item__Share
            WHERE ParentId = :newId AND UserOrGroupId = :reader.Id AND RowCause = 'Reviewer_Access__c'
        ];
        Assert.areEqual(1, shares, 'The sharing trigger gave the reviewer a Read share');
    }

    @IsTest
    static void post_readOnlyUser_returns403() {
        RestResponse res;
        System.runAs(userNamed('RestReader')) {
            res = callPost(JSON.serialize(validRequest('API Test By Reader')));
        }
        Assert.areEqual(403, res.statusCode, 'Read-only user cannot create');
        Assert.areEqual('INSUFFICIENT_ACCESS', bodyOf(res).get('errorCode'), 'Error code');
        Assert.areEqual(0, [SELECT COUNT() FROM Compliance_Item__c WHERE Name = 'API Test By Reader'], 'Nothing saved');
    }

    @IsTest
    static void post_missingFields_returns400() {
        RestResponse res;
        System.runAs(userNamed('RestManager')) {
            res = callPost('{}');
        }
        Map<String, Object> body = bodyOf(res);
        Assert.areEqual(400, res.statusCode, 'Missing fields are rejected');
        Assert.areEqual('INVALID_INPUT', body.get('errorCode'), 'Error code');
        Assert.isTrue(String.valueOf(body.get('message')).contains('name, category, dueDate'), 'Names the missing fields: ' + body);
    }

    @IsTest
    static void post_badDateOrReviewer_returns400() {
        Map<String, Object> badDate = validRequest('API Test Bad Date');
        badDate.put('dueDate', '12/31/2027');
        Map<String, Object> badReviewer = validRequest('API Test Bad Reviewer');
        badReviewer.put('reviewerId', 'abc');
        RestResponse dateRes;
        RestResponse reviewerRes;
        System.runAs(userNamed('RestManager')) {
            dateRes = callPost(JSON.serialize(badDate));
            reviewerRes = callPost(JSON.serialize(badReviewer));
        }
        Assert.areEqual(400, dateRes.statusCode, 'Bad date format');
        Assert.areEqual('dueDate must be a date in YYYY-MM-DD format.', bodyOf(dateRes).get('message'), 'Date message');
        Assert.areEqual(400, reviewerRes.statusCode, 'Bad reviewer Id');
        Assert.areEqual('reviewerId must be a User Id.', bodyOf(reviewerRes).get('message'), 'Reviewer message');
    }

    @IsTest
    static void post_unknownField_returns400() {
        Map<String, Object> request = validRequest('API Test Unknown Field');
        request.put('escalated', true); // read-only system field: not part of the contract
        RestResponse res;
        System.runAs(userNamed('RestManager')) {
            res = callPost(JSON.serialize(request));
        }
        Assert.areEqual(400, res.statusCode, 'Unknown fields are rejected');
        Assert.areEqual('INVALID_JSON', bodyOf(res).get('errorCode'), 'Error code');
        Assert.areEqual(0, [SELECT COUNT() FROM Compliance_Item__c WHERE Name = 'API Test Unknown Field'], 'Nothing saved');
    }

    @IsTest
    static void post_emptyBody_returns400() {
        RestResponse res;
        System.runAs(userNamed('RestManager')) {
            res = callPost('');
        }
        Assert.areEqual(400, res.statusCode, 'Empty body is rejected');
        Assert.areEqual('The request body must be a JSON object.', bodyOf(res).get('message'), 'Message');
    }

    @IsTest
    static void post_validationRule_returns400() {
        Map<String, Object> request = validRequest('API Test No Reviewer');
        request.put('status', 'Submitted for Review'); // Reviewer_Required_For_Review should block this
        RestResponse res;
        System.runAs(userNamed('RestManager')) {
            res = callPost(JSON.serialize(request));
        }
        Map<String, Object> body = bodyOf(res);
        Assert.areEqual(400, res.statusCode, 'Validation rule error becomes a 400: ' + body);
        Assert.areEqual('FIELD_CUSTOM_VALIDATION_EXCEPTION', body.get('errorCode'), 'Platform status code passed through');
        Assert.isTrue(String.valueOf(body.get('message')).contains('Choose a Reviewer'), 'The rule\'s own message: ' + body);
    }

    // Comparison for the reviewer-share finding: same manager, same data, plain (system-mode) insert
    @IsTest
    static void plainInsert_manager_createsReviewerShare() {
        User reader = userNamed('RestReader');
        Compliance_Item__c item = newItem('API Test Plain Insert', reader.Id);
        System.runAs(userNamed('RestManager')) {
            insert item;
        }
        Test.getEventBus().deliver();
        Integer shares = [
            SELECT COUNT() FROM Compliance_Item__Share
            WHERE ParentId = :item.Id AND UserOrGroupId = :reader.Id AND RowCause = 'Reviewer_Access__c'
        ];
        Assert.areEqual(1, shares, 'Plain insert by a non-admin creates the reviewer share');
    }
    
    // ---------- helpers ----------

    private static RestResponse callGet(String uri) {
        return call('GET', uri, null);
    }

    private static RestResponse callPost(String body) {
        return call('POST', '/compliance-items', body);
    }

    private static RestResponse call(String method, String uri, String body) {
        RestRequest req = new RestRequest();
        req.httpMethod = method;
        req.requestURI = uri;
        if (body != null) {
            req.requestBody = Blob.valueOf(body);
        }
        RestContext.request = req;
        RestContext.response = new RestResponse();
        if (method == 'GET') {
            ComplianceItemRestResource.doGet();
        } else {
            ComplianceItemRestResource.doPost();
        }
        return RestContext.response;
    }

    private static Map<String, Object> bodyOf(RestResponse res) {
        return (Map<String, Object>) JSON.deserializeUntyped(res.responseBody.toString());
    }

    private static Map<String, Object> validRequest(String name) {
        return new Map<String, Object>{
            'name' => name,
            'category' => CATEGORY,
            'regulation' => REGULATION,
            'dueDate' => String.valueOf(Date.today().addDays(90))
        };
    }

    private static User userNamed(String lastName) {
        return [SELECT Id FROM User WHERE FirstName = 'CTRest' AND LastName = :lastName LIMIT 1];
    }

    private static Id itemNamed(String name) {
        return [SELECT Id FROM Compliance_Item__c WHERE Name = :name LIMIT 1].Id;
    }

    private static User newUser(String lastName, Id profileId) {
        String username = lastName.toLowerCase() + '.' + Datetime.now().getTime() + '@ctrest.example.com';
        return new User(
            FirstName = 'CTRest',
            LastName = lastName,
            Alias = lastName.left(8),
            Email = username,
            Username = username,
            ProfileId = profileId,
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            TimeZoneSidKey = 'America/New_York'
        );
    }

    // Low / Not Started / due in 90 days keeps Flows 1-3 quiet
    private static Compliance_Item__c newItem(String name, Id reviewerId) {
        return new Compliance_Item__c(
            Name = name,
            Category__c = CATEGORY,
            Regulation__c = REGULATION,
            Status__c = 'Not Started',
            Risk_Level__c = 'Low',
            Due_Date__c = Date.today().addDays(90),
            Reviewer__c = reviewerId
        );
    }
}