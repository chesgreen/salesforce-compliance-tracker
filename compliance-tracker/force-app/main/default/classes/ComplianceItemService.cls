/**
 * @description Server-side logic for the Compliance Tracker Lightning web components
 *              (and later the Agentforce actions in Phase 2C). The class runs with
 *              sharing, and every query and update runs in user mode, so the caller's
 *              object, field and record access from Phase 2E is always enforced.
 */
public with sharing class ComplianceItemService {

    /** Flow 2 creates review tasks whose subject starts with this text. */
    @TestVisible
    private static final String REVIEW_SUBJECT_PREFIX = 'Review compliance evidence';

    private static final String REVIEW_SUBJECT_LIKE = REVIEW_SUBJECT_PREFIX + '%';
    private static final String COMPLETED_STATUS = 'Completed';
    private static final Integer MAX_ROWS = 200;

    /**
     * @description Open review tasks assigned to the current user, with the details of
     *              the Compliance Item each task belongs to. A task whose item the user
     *              can't read is still returned, with canOpenItem = false.
     * @return one ReviewItem per open review task, soonest task due date first
     */
    @AuraEnabled(cacheable=true)
    public static List<ReviewItem> getMyOpenReviews() {
        List<Task> tasks = [
            SELECT Id, Subject, ActivityDate, WhatId
            FROM Task
            WHERE OwnerId = :UserInfo.getUserId()
              AND IsClosed = false
              AND Subject LIKE :REVIEW_SUBJECT_LIKE
              AND WhatId != null
            WITH USER_MODE
            ORDER BY ActivityDate ASC NULLS LAST
            LIMIT :MAX_ROWS
        ];

        // The Id prefix tells the object type, even when the user can't read the record.
        List<Task> itemTasks = new List<Task>();
        Set<Id> itemIds = new Set<Id>();
        for (Task reviewTask : tasks) {
            if (reviewTask.WhatId.getSObjectType() == Compliance_Item__c.SObjectType) {
                itemTasks.add(reviewTask);
                itemIds.add(reviewTask.WhatId);
            }
        }

        // User mode: items the caller can't see are simply not returned.
        Map<Id, Compliance_Item__c> readableItems = new Map<Id, Compliance_Item__c>([
            SELECT Id, Name, Status__c, Risk_Level__c, Due_Date__c
            FROM Compliance_Item__c
            WHERE Id IN :itemIds
            WITH USER_MODE
        ]);

        List<ReviewItem> result = new List<ReviewItem>();
        for (Task reviewTask : itemTasks) {
            result.add(new ReviewItem(reviewTask, readableItems.get(reviewTask.WhatId)));
        }
        return result;
    }

    /**
     * @description Marks one of the current user's open review tasks as Completed.
     * @param taskId Id of the review task to close
     */
    @AuraEnabled
    public static void markReviewed(Id taskId) {
        List<Task> tasks = [
            SELECT Id
            FROM Task
            WHERE Id = :taskId
              AND OwnerId = :UserInfo.getUserId()
              AND IsClosed = false
              AND Subject LIKE :REVIEW_SUBJECT_LIKE
            WITH USER_MODE
            LIMIT 1
        ];
        if (tasks.isEmpty()) {
            throw auraError('This review task is already closed or is not assigned to you.');
        }
        Task reviewTask = tasks[0];
        reviewTask.Status = COMPLETED_STATUS;
        Database.update(reviewTask, AccessLevel.USER_MODE);
    }

    /**
     * @description Open Compliance Items that are Overdue or Escalated and visible to
     *              the current user, soonest due date first.
     * @return the matching Compliance Items (at most 200)
     */
    @AuraEnabled(cacheable=true)
    public static List<Compliance_Item__c> getItemsNeedingAttention() {
        return [
            SELECT Id, Name, Status__c, Risk_Level__c, Due_Date__c, Escalated__c,
                   Days_Until_Due__c, Owner.Name
            FROM Compliance_Item__c
            WHERE (Status__c = 'Overdue' OR Escalated__c = true)
              AND Status__c NOT IN ('Compliant', 'Non-Compliant')
            WITH USER_MODE
            ORDER BY Due_Date__c ASC NULLS LAST
            LIMIT :MAX_ROWS
        ];
    }

    private static AuraHandledException auraError(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }

    /**
     * @description One row of the reviewer's queue: the review task plus the item
     *              details the caller is allowed to see.
     */
    public class ReviewItem {
        @AuraEnabled public Id taskId;
        @AuraEnabled public String taskSubject;
        @AuraEnabled public Date taskDueDate;
        @AuraEnabled public Id itemId;
        @AuraEnabled public Boolean canOpenItem;
        @AuraEnabled public String itemName;
        @AuraEnabled public String status;
        @AuraEnabled public String riskLevel;
        @AuraEnabled public Date itemDueDate;

        /**
         * @description Builds a row from a review task and its item.
         * @param reviewTask the open review task
         * @param item the task's Compliance Item, or null if the user can't read it
         */
        public ReviewItem(Task reviewTask, Compliance_Item__c item) {
            taskId = reviewTask.Id;
            taskSubject = reviewTask.Subject;
            taskDueDate = reviewTask.ActivityDate;
            itemId = reviewTask.WhatId;
            canOpenItem = item != null;
            if (item != null) {
                itemName = item.Name;
                status = item.Status__c;
                riskLevel = item.Risk_Level__c;
                itemDueDate = item.Due_Date__c;
            }
        }
    }
}