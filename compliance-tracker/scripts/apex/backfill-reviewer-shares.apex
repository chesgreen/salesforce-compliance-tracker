// One-time back-fill (2B.2c): create Reviewer Access shares for existing Compliance Items.
List<Compliance_Item__c> items = [SELECT Id, OwnerId, Reviewer__c FROM Compliance_Item__c];
ComplianceItemSharing.syncReviewerShares(items);
System.debug('Items processed: ' + items.size());
System.debug('Reviewer shares now: ' + [SELECT COUNT() FROM Compliance_Item__Share WHERE RowCause = :ComplianceItemSharing.REVIEWER_ROW_CAUSE]);
