trigger ReviewerShareSyncTrigger on Reviewer_Share_Sync__e (after insert) { // NOPMD - one-line hand-off; logic lives in ComplianceItemSharing
    ComplianceItemSharing.handleShareSyncEvents(Trigger.new);
}