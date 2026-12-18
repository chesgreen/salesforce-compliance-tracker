/**
 * Apex managed sharing for Compliance Items.
 * Gives the item's Reviewer Read access with the "Reviewer Access" sharing reason,
 * so the reviewer keeps access when the item changes owner (fixes test 25b).
 * without sharing: must manage shares on items the running user doesn't own.
 */
public without sharing class ComplianceItemSharing {

    public static final String REVIEWER_ROW_CAUSE =
        Schema.Compliance_Item__Share.RowCause.Reviewer_Access__c;

    /**
     * Single entry point for ComplianceItemTrigger; routes each trigger event to its handler.
     * @param operation the trigger event (Trigger.operationType)
     * @param newItems the new versions of the records (Trigger.new)
     * @param oldMap the old versions by Id (Trigger.oldMap); null on insert
     */
    public static void handleTrigger(System.TriggerOperation operation,
                                     List<Compliance_Item__c> newItems,
                                     Map<Id, Compliance_Item__c> oldMap) {
        switch on operation {
            when AFTER_INSERT {
                handleAfterInsert(newItems);
            }
            when AFTER_UPDATE {
                handleAfterUpdate(newItems, oldMap);
            }
        }
    }

    /**
     * Creates the Reviewer Access share for newly inserted items.
     * @param newItems the inserted items
     */
    public static void handleAfterInsert(List<Compliance_Item__c> newItems) {
        publishShareSync(newItems);
    }

    /**
     * Rebuilds shares only for items whose Reviewer or Owner changed.
     * @param newItems the updated items
     * @param oldMap the items before the update, by Id
     */
    public static void handleAfterUpdate(List<Compliance_Item__c> newItems,
                                         Map<Id, Compliance_Item__c> oldMap) {
        List<Compliance_Item__c> changed = new List<Compliance_Item__c>();
        for (Compliance_Item__c item : newItems) {
            Compliance_Item__c old = oldMap.get(item.Id);
            if (item.Reviewer__c != old.Reviewer__c || item.OwnerId != old.OwnerId) {
                changed.add(item);
            }
        }
        if (!changed.isEmpty()) {
            publishShareSync(changed);
        }
    }

    /**
     * Rebuilds the Reviewer Access share for each item. Bulk-safe: 1 query, 1 delete, 1 insert.
     * Failed shares are logged rather than thrown, so the user's save is never rolled back.
     * @param items the items whose reviewer shares should be rebuilt
     */
    @SuppressWarnings('PMD.AvoidDebugStatements') // deliberate: only failure report until real logging is added
    public static void syncReviewerShares(List<Compliance_Item__c> items) {
        Set<Id> itemIds = new Map<Id, Compliance_Item__c>(items).keySet();

        delete [
            SELECT Id FROM Compliance_Item__Share
            WHERE ParentId IN :itemIds AND RowCause = :REVIEWER_ROW_CAUSE
        ];

        List<Compliance_Item__Share> shares = new List<Compliance_Item__Share>();
        for (Compliance_Item__c item : items) {
            if (item.Reviewer__c != null && item.Reviewer__c != item.OwnerId) {
                shares.add(new Compliance_Item__Share(
                    ParentId      = item.Id,
                    UserOrGroupId = item.Reviewer__c,
                    AccessLevel   = 'Read',
                    RowCause      = REVIEWER_ROW_CAUSE
                ));
            }
        }

        if (!shares.isEmpty()) {
            List<Database.SaveResult> results = Database.insert(shares, false);
            for (Integer i = 0; i < results.size(); i++) {
                if (!results[i].isSuccess()) {
                    System.debug(LoggingLevel.WARN, 'Reviewer share not created for '
                        + shares[i].ParentId + ': ' + results[i].getErrors()[0].getMessage());
                }
            }
        }
    }
    
    /**
     * @description Publishes one Reviewer_Share_Sync__e event per item. The event
     * trigger rebuilds the shares as the Automated Process user, because only users
     * with Modify All Data can create Apex managed shares (test 38).
     * @param items Compliance Items whose reviewer share must be rebuilt
     */
    @SuppressWarnings('PMD.AvoidDebugStatements')
    public static void publishShareSync(List<Compliance_Item__c> items) {
        List<Reviewer_Share_Sync__e> events = new List<Reviewer_Share_Sync__e>();
        for (Compliance_Item__c item : items) {
            events.add(new Reviewer_Share_Sync__e(Item_Id__c = item.Id));
        }
        for (Database.SaveResult result : EventBus.publish(events)) {
            if (!result.isSuccess()) {
                System.debug(LoggingLevel.WARN, 'Reviewer share sync event not published: ' + result.getErrors());
            }
        }
    }

    /**
     * @description Subscriber side: re-reads the items named in the events and
     * rebuilds their reviewer shares. Safe to run more than once for the same item.
     * @param syncEvents Reviewer_Share_Sync__e events delivered to the trigger
     */
    public static void handleShareSyncEvents(List<Reviewer_Share_Sync__e> syncEvents) {
        Set<Id> itemIds = new Set<Id>();
        for (Reviewer_Share_Sync__e syncEvent : syncEvents) {
            if (String.isNotBlank(syncEvent.Item_Id__c)) {
                itemIds.add(Id.valueOf(syncEvent.Item_Id__c));
            }
        }
        syncReviewerShares([
            SELECT Id, OwnerId, Reviewer__c
            FROM Compliance_Item__c
            WHERE Id IN :itemIds
        ]);
    }
}