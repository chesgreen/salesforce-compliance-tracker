trigger ComplianceItemTrigger on Compliance_Item__c (after insert, after update) { // NOPMD - AvoidLogicInTrigger flags any trigger body; all logic is in ComplianceItemSharing
    ComplianceItemSharing.handleTrigger(Trigger.operationType, Trigger.new, Trigger.oldMap);
}