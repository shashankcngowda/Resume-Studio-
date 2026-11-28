import { LightningElement, api } from 'lwc';

export default class CandidateSubmissionStageConfidentialInfo extends LightningElement {
    @api candidateId;
    @api submissionId;
    @api documentId;
    @api isReadOnly;
}