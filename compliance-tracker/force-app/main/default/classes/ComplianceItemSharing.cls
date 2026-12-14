/**
 * Apex managed sharing for Compliance Items.
 * Gives the item's Reviewer Read access with the "Reviewer Access" sharing reason,
 * so the reviewer keeps access when the item changes owner (fixes test 25b).
 * without sharing: must manage shares on items the running user doesn't own.
 */
public without sharing class ComplianceItemSharing {

    public static final String REVIEWER_ROW_CAUSE =
        Schema.Compliance_Item__Share.RowCause.Reviewer_Access__c;

    public static void handleAfterInsert(List<Compliance_Item__c> newItems) {
        syncReviewerShares(newItems);
    }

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
            syncReviewerShares(changed);
        }
    }

    /** Rebuilds the Reviewer Access share for each item. Bulk-safe: 1 query, 1 delete, 1 insert. */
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
}