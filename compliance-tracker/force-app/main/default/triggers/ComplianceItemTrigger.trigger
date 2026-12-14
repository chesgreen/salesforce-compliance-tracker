trigger ComplianceItemTrigger on Compliance_Item__c (after insert, after update) {
    if (Trigger.isInsert) {
        ComplianceItemSharing.handleAfterInsert(Trigger.new);
    } else if (Trigger.isUpdate) {
        ComplianceItemSharing.handleAfterUpdate(Trigger.new, Trigger.oldMap);
    }
}