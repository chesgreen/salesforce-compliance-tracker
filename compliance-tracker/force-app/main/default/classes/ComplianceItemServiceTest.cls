/**
 * @description Unit tests for ComplianceItemService. Runs as a read-only reviewer (access
 *              through the Apex reviewer shares) and an outsider (no access to the items)
 *              to prove that user mode enforces the Phase 2E security model.
 */
@SuppressWarnings('PMD.MethodNamingConventions, PMD.ApexUnitTestClassShouldHaveRunAs')
@IsTest
private class ComplianceItemServiceTest {

    private static final String REVIEW_SUBJECT = ComplianceItemService.REVIEW_SUBJECT_PREFIX + ': ';
    private static final String EXPECTED_ERROR =
        'This review task is already closed or is not assigned to you.';

    @TestSetup
    static void setup() {
        Profile platformProfile = [SELECT Id FROM Profile WHERE Name = 'Standard Platform User' LIMIT 1];
        PermissionSet userPermSet = [SELECT Id FROM PermissionSet WHERE Name = 'Compliance_Tracker_User' LIMIT 1];
        User reviewer = newUser('Reviewer', platformProfile.Id);
        User outsider = newUser('Outsider', platformProfile.Id);

        // Setup objects in their own runAs block, so there's no mixed-DML error.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert new List<User>{ reviewer, outsider };
            insert new List<PermissionSetAssignment>{
                new PermissionSetAssignment(AssigneeId = reviewer.Id, PermissionSetId = userPermSet.Id),
                new PermissionSetAssignment(AssigneeId = outsider.Id, PermissionSetId = userPermSet.Id)
            };
        }

        Compliance_Item__c itemA = newItem('Svc Test A', 'Not Started', reviewer.Id);
        Compliance_Item__c itemB = newItem('Svc Test B', 'Not Started', reviewer.Id);
        Compliance_Item__c overdue = newItem('Svc Test Overdue', 'Overdue', reviewer.Id);
        Compliance_Item__c closed = newItem('Svc Test Closed', 'Non-Compliant', null);
        Compliance_Item__c hidden = newItem('Svc Test Hidden', 'Not Started', null);
        insert new List<Compliance_Item__c>{ itemA, itemB, overdue, closed, hidden };

        Task doneTask = newTask(REVIEW_SUBJECT + 'A (done)', reviewer.Id, itemA.Id, 2);
        doneTask.Status = 'Completed';

        insert new List<Task>{
            newTask(REVIEW_SUBJECT + 'A', reviewer.Id, itemA.Id, 3),
            newTask(REVIEW_SUBJECT + 'B', reviewer.Id, itemB.Id, 1),
            doneTask,
            newTask('Call the vendor', reviewer.Id, itemA.Id, 1),
            newTask(REVIEW_SUBJECT + 'Hidden', outsider.Id, hidden.Id, 5)
        };
        Test.getEventBus().deliver(); // run the share-sync event trigger for the setup items
    }

    // ---------- getMyOpenReviews ----------

    @IsTest
    static void getMyOpenReviews_reviewer_returnsOpenReviewTasksSoonestFirst() {
        List<ComplianceItemService.ReviewItem> rows;
        System.runAs(getUser('Reviewer')) {
            Test.startTest();
            rows = ComplianceItemService.getMyOpenReviews();
            Test.stopTest();
        }
        Assert.areEqual(2, rows.size(), 'Only the two open review tasks should be returned');
        Assert.areEqual('Svc Test B', rows[0].itemName, 'Soonest task due date comes first');
        Assert.areEqual('Svc Test A', rows[1].itemName, 'Later task comes second');
        Assert.isTrue(rows[0].canOpenItem, 'Reviewer can read the item through the reviewer share');
        Assert.areEqual('Low', rows[0].riskLevel, 'Item fields are filled in');
        Assert.areEqual(Date.today().addDays(1), rows[0].taskDueDate, 'Task due date is returned');
    }

    @IsTest
    static void getMyOpenReviews_itemNotReadable_returnsRowWithoutItemDetails() {
        Id hiddenId = [SELECT Id FROM Compliance_Item__c WHERE Name = 'Svc Test Hidden'].Id;
        List<ComplianceItemService.ReviewItem> rows;
        System.runAs(getUser('Outsider')) {
            Test.startTest();
            rows = ComplianceItemService.getMyOpenReviews();
            Test.stopTest();
        }
        Assert.areEqual(1, rows.size(), 'The task is still listed even though the item is not readable');
        Assert.isFalse(rows[0].canOpenItem, 'canOpenItem flags the missing access');
        Assert.isNull(rows[0].itemName, 'No item details leak to a user without access');
        Assert.areEqual(hiddenId, rows[0].itemId, 'The task still points at its item');
    }

    @IsTest
    static void getMyOpenReviews_moreThan200Tasks_returnsAtMost200() {
        User reviewer = getUser('Reviewer');
        Id itemId = [SELECT Id FROM Compliance_Item__c WHERE Name = 'Svc Test A'].Id;
        List<Task> tasks = new List<Task>();
        for (Integer i = 0; i < 200; i++) {
            tasks.add(newTask(REVIEW_SUBJECT + 'Bulk ' + i, reviewer.Id, itemId, 10));
        }
        insert tasks;

        List<ComplianceItemService.ReviewItem> rows;
        System.runAs(reviewer) {
            Test.startTest();
            rows = ComplianceItemService.getMyOpenReviews();
            Test.stopTest();
        }
        Assert.areEqual(200, rows.size(), '202 open review tasks are capped at 200 rows');
    }

    // ---------- markReviewed ----------

    @IsTest
    static void markReviewed_ownOpenTask_completesIt() {
        Id taskId = getTaskId(REVIEW_SUBJECT + 'B');
        List<ComplianceItemService.ReviewItem> rowsAfter;
        System.runAs(getUser('Reviewer')) {
            Test.startTest();
            ComplianceItemService.markReviewed(taskId);
            Test.stopTest();
            rowsAfter = ComplianceItemService.getMyOpenReviews();
        }
        Task reviewTask = [SELECT Status, IsClosed FROM Task WHERE Id = :taskId];
        Assert.isTrue(reviewTask.IsClosed, 'The task is closed');
        Assert.areEqual('Completed', reviewTask.Status, 'The task status is Completed');
        Assert.areEqual(1, rowsAfter.size(), 'One open review task is left in the queue');
    }

    @IsTest
    static void markReviewed_someoneElsesTask_throws() {
        Id taskId = getTaskId(REVIEW_SUBJECT + 'Hidden');
        String message = markReviewedError('Reviewer', taskId);
        Assert.areEqual(EXPECTED_ERROR, message, 'A reviewer cannot close another user\'s task');
        Assert.isFalse([SELECT IsClosed FROM Task WHERE Id = :taskId].IsClosed, 'The task is unchanged');
    }

    @IsTest
    static void markReviewed_alreadyClosedTask_throws() {
        Id taskId = getTaskId(REVIEW_SUBJECT + 'A (done)');
        String message = markReviewedError('Reviewer', taskId);
        Assert.areEqual(EXPECTED_ERROR, message, 'A closed task cannot be closed again');
    }

    @IsTest
    static void markReviewed_notAReviewTask_throws() {
        Id taskId = getTaskId('Call the vendor');
        String message = markReviewedError('Reviewer', taskId);
        Assert.areEqual(EXPECTED_ERROR, message, 'Only review tasks can be marked reviewed');
        Assert.isFalse([SELECT IsClosed FROM Task WHERE Id = :taskId].IsClosed, 'The task is unchanged');
    }

    // ---------- getItemsNeedingAttention ----------

    @IsTest
    static void getItemsNeedingAttention_owner_returnsOpenOverdueItemsOnly() {
        Test.startTest();
        List<Compliance_Item__c> items = ComplianceItemService.getItemsNeedingAttention();
        Test.stopTest();
        Assert.areEqual(1, items.size(), 'Only the open Overdue item needs attention');
        Assert.areEqual('Svc Test Overdue', items[0].Name, 'The Overdue item is returned');
    }

    @IsTest
    static void getItemsNeedingAttention_respectsSharing() {
        List<Compliance_Item__c> reviewerItems;
        List<Compliance_Item__c> outsiderItems;
        Test.startTest();
        System.runAs(getUser('Reviewer')) {
            reviewerItems = ComplianceItemService.getItemsNeedingAttention();
        }
        System.runAs(getUser('Outsider')) {
            outsiderItems = ComplianceItemService.getItemsNeedingAttention();
        }
        Test.stopTest();
        Assert.areEqual(1, reviewerItems.size(), 'The reviewer sees the Overdue item shared with him');
        Assert.areEqual(0, outsiderItems.size(), 'The outsider sees nothing: OWD Private, no share');
    }

    // ---------- helpers ----------

    private static String markReviewedError(String lastName, Id taskId) {
        String message;
        System.runAs(getUser(lastName)) {
            Test.startTest();
            try {
                ComplianceItemService.markReviewed(taskId);
            } catch (AuraHandledException e) {
                message = e.getMessage();
            }
            Test.stopTest();
        }
        return message;
    }

    private static User getUser(String lastName) {
        return [SELECT Id FROM User WHERE FirstName = 'CTSvc' AND LastName = :lastName LIMIT 1];
    }

    private static Id getTaskId(String subject) {
        return [SELECT Id FROM Task WHERE Subject = :subject LIMIT 1].Id;
    }

    private static User newUser(String lastName, Id profileId) {
        String unique = 'ctsvc.' + lastName.toLowerCase() + '.'
            + String.valueOf(Math.abs(Crypto.getRandomInteger()));
        return new User(
            FirstName = 'CTSvc',
            LastName = lastName,
            Alias = ('cts' + lastName).left(8),
            Email = unique + '@example.com',
            Username = unique + '@ctsvc.test',
            ProfileId = profileId,
            TimeZoneSidKey = 'America/New_York',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
    }

    private static Compliance_Item__c newItem(String name, String status, Id reviewerId) {
        return new Compliance_Item__c(
            Name = name,
            Status__c = status,
            Risk_Level__c = 'Low',
            Due_Date__c = Date.today().addDays(90),
            Reviewer__c = reviewerId
        );
    }

    // Test data builder: an open (Not Started) task; set Status afterwards for a closed one.
    // Four parameters keep the setup readable, so PMD's limit is suppressed here only.
    @SuppressWarnings('PMD.ExcessiveParameterList')
    private static Task newTask(String subject, Id ownerId, Id whatId, Integer dueInDays) {
        return new Task(
            Subject = subject,
            OwnerId = ownerId,
            WhatId = whatId,
            ActivityDate = Date.today().addDays(dueInDays),
            Status = 'Not Started'
        );
    }
}