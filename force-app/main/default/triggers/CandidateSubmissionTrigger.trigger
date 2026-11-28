trigger CandidateSubmissionTrigger on Candidate_Submission__c (before insert, before update) {
    if (Trigger.isBefore) {
        if (Trigger.isInsert) {
            CandidateSubmissionTriggerHandler.handleBeforeInsert(Trigger.new);
        } else if (Trigger.isUpdate) {
            CandidateSubmissionTriggerHandler.handleBeforeUpdate(Trigger.new, Trigger.oldMap);
        }
    }
}