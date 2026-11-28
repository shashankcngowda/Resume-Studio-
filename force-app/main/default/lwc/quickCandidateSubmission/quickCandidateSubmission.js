import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { CloseActionScreenEvent } from 'lightning/actions';
import { NavigationMixin } from 'lightning/navigation';
import performQuickSubmission from '@salesforce/apex/CandidateSubmissionController.performQuickSubmission';
import checkExistingSubmission from '@salesforce/apex/CandidateSubmissionController.checkExistingSubmission';

export default class QuickCandidateSubmission extends NavigationMixin(LightningElement) {
    @track isLoading = true;
    @track errorMessage = null;
    _recordId;

    @api 
    get recordId() {
        return this._recordId;
    }
    set recordId(value) {
        if (value && value !== this._recordId) {
            this._recordId = value;
            this.processSubmission();
        }
    }

    processSubmission() {
        this.isLoading = true;
        this.errorMessage = null;

        checkExistingSubmission({ jobApplicantId: this.recordId })
            .then((hasExisting) => {
                if (!hasExisting) {
                    this.isLoading = false;
                    this.errorMessage = "The applicant doesn't have the files to fetch because there is no prior candidate submission. You can use Resume Studio to create the candidate submission.";
                    return 'STOP';
                }
                return performQuickSubmission({ jobApplicantId: this.recordId });
            })
            .then((submissionId) => {
                if (submissionId === 'STOP') return;
                
                this.isLoading = false;
                
                // Show success toast
                this.dispatchEvent(
                    new ShowToastEvent({
                        title: 'Success',
                        message: 'Quick submission drafted successfully.',
                        variant: 'success'
                    })
                );

                // Close the quick action modal
                this.dispatchEvent(new CloseActionScreenEvent());

                // Navigate to the candidate submission wizard via the submission record page
                // It will open the record page where candidateSubmissionReview is hosted.
                this[NavigationMixin.Navigate]({
                    type: 'standard__recordPage',
                    attributes: {
                        recordId: submissionId,
                        objectApiName: 'Candidate_Submission__c',
                        actionName: 'view'
                    }
                });
            })
            .catch((error) => {
                this.isLoading = false;
                this.errorMessage = error.body ? error.body.message : (error.message || 'Unknown Error');
                console.error('Error in Quick Submission:', error);
            });
    }

    closeAction() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }
}