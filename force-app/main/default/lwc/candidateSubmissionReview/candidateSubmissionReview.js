import { LightningElement, api, wire, track } from 'lwc';
import { getRecord, getFieldValue, getRecordNotifyChange } from 'lightning/uiRecordApi';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { RefreshEvent } from 'lightning/refresh';
import updateSubmissionStatus from '@salesforce/apex/CandidateSubmissionReviewController.updateSubmissionStatus';
import sendEmailAndUpdateStatus from '@salesforce/apex/CandidateSubmissionReviewController.sendEmailAndUpdateStatus';
import getEmailDefaults from '@salesforce/apex/CandidateSubmissionReviewController.getEmailDefaults';
import searchContacts from '@salesforce/apex/CandidateSubmissionReviewController.searchContacts';
import getEmailTemplateFolders from '@salesforce/apex/CandidateSubmissionReviewController.getEmailTemplateFolders';
import getEmailTemplatesByFolder from '@salesforce/apex/CandidateSubmissionReviewController.getEmailTemplatesByFolder';
import renderEmailTemplate from '@salesforce/apex/CandidateSubmissionReviewController.renderEmailTemplate';
import getDefaultTemplateForAction from '@salesforce/apex/CandidateSubmissionReviewController.getDefaultTemplateForAction';
import getSubmissionStageStatus from '@salesforce/apex/CandidateSubmissionReviewController.getSubmissionStageStatus';
import getSubmissionContext     from '@salesforce/apex/CandidateSubmissionReviewController.getSubmissionContext';
import getReviewButtonConfigs   from '@salesforce/apex/CandidateSubmissionReviewController.getReviewButtonConfigs';

import APPROVAL_STATUS_FIELD from '@salesforce/schema/Candidate_Submission__c.Approval_Status__c';
import CANDIDATE_FIELD from '@salesforce/schema/Candidate_Submission__c.Candidate__c';

export default class CandidateSubmissionReview extends LightningElement {
    _recordId;
    @api
    get recordId() { return this._recordId; }
    set recordId(value) {
        this._recordId = value;
        if (value && !this._stageStatusLoaded && !this.isLoadingStageStatus) {
            this._stageStatusLoaded = true;
            this.loadStageStatus();
        }
    }
    submission = null;

    @track comments = '';
    @track isUpdating = false;

    // Stage status
    @track stageStatusList = [];
    @track isLoadingStageStatus = false;
    _stageStatusLoaded = false;

    // Header context
    @track submissionContext = {};

    // Modal State
    @track showEmailModal = false;
    @track showWizard = false;
    @track emailAction = '';
    @track emailActionLabel = '';

    // Recipients
    @track toRecipients = [];
    @track ccRecipients = [];
    @track bccRecipients = [];

    // Contact Search
    @track contactSearchTerm = '';
    @track contactSuggestions = [];
    @track activeSearchField = '';
    @track isSearchingContacts = false;
    get showContactSuggestionsTo() { return this.activeSearchField === 'to' && this.showContactSuggestions; }
    get showContactSuggestionsCc() { return this.activeSearchField === 'cc' && this.showContactSuggestions; }
    get showContactSuggestionsBcc() { return this.activeSearchField === 'bcc' && this.showContactSuggestions; }
    @track showContactSuggestions = false;

    // Template Picker
    @track templateFolders = [];
    @track folderTemplates = [];
    @track selectedFolderId = '';
    @track selectedTemplateId = '';

    // Email Content
    @track emailSubject = '';
    @track emailBody = '';
    @track isSendingEmail = false;

    @wire(getRecord, { recordId: '$recordId', fields: [APPROVAL_STATUS_FIELD, CANDIDATE_FIELD] })
    wiredSubmission(result) {
        this.submission = result;
    }

    @track buttonConfigs = {};
    @wire(getReviewButtonConfigs)
    wiredButtonConfigs({ error, data }) {
        if (data) {
            this.buttonConfigs = data;
        } else if (error) {
            console.error('Error loading button configs:', error);
        }
    }

    loadStageStatus() {
        if (!this.recordId) return;
        this.isLoadingStageStatus = true;
        Promise.all([
            getSubmissionStageStatus({ submissionId: this.recordId }),
            getSubmissionContext({ submissionId: this.recordId })
        ])
        .then(([stages, ctx]) => {
            this.stageStatusList = (stages || []).map(s => ({
                ...s,
                iconName:    s.completed ? 'utility:check' : 'utility:close',
                iconVariant: s.completed ? 'success' : 'error',
                statusLabel: s.completed ? 'Included' : 'Skipped',
                statusClass: s.completed
                    ? 'csr-stage-status csr-stage-status--included'
                    : 'csr-stage-status csr-stage-status--skipped',
                rowClass: s.completed
                    ? 'csr-stage-row csr-stage-row--done'
                    : 'csr-stage-row csr-stage-row--missing'
            }));
            this.submissionContext = ctx || {};
        })
        .catch(err => {
            console.error('[Review] Failed to load:', err);
            this._stageStatusLoaded = false; // Reset so next wire re-fire can retry
        })
        .finally(() => { this.isLoadingStageStatus = false; });
    }

    // ─── Context getters ─────────────────────────────────────────────────────

    get isDataLoaded() {
        // Data is loaded once the Apex context call returns
        return Object.keys(this.submissionContext).length > 0;
    }

    get submissionName() {
        return (this.submissionContext && this.submissionContext.submissionName) || '';
    }

    get submissionUrl() {
        return this.recordId ? `/${this.recordId}` : '#';
    }

    get jobApplicantId() {
        return (this.submissionContext && this.submissionContext.jobApplicantId) || null;
    }

    get candidateId() {
        return (this.submissionContext && this.submissionContext.candidateId) || null;
    }

    get wizardRecordId() {
        return this.jobApplicantId || this.candidateId;
    }

    get candidateName() {
        return (this.submissionContext && this.submissionContext.candidateName) || 'Unknown Candidate';
    }

    get candidateInitials() {
        const name = this.candidateName;
        if (!name || name === 'Unknown Candidate') return '?';
        const parts = name.trim().split(/\s+/);
        if (parts.length >= 2) return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase();
        return parts[0][0].toUpperCase();
    }

    get accountName() {
        return (this.submissionContext && this.submissionContext.accountName) || '—';
    }

    get accountManagerName() {
        return (this.submissionContext && this.submissionContext.accountManagerName) || '—';
    }

    get jobName() {
        return (this.submissionContext && this.submissionContext.jobName) || '—';
    }

    get clientName() {
        return this.accountName;
    }

    get submittedDate() {
        const raw = (this.submissionContext && this.submissionContext.createdDate) || '';
        if (!raw) return '—';
        try {
            return new Date(raw).toLocaleDateString('en-US', {
                month: 'short', day: 'numeric', year: 'numeric'
            });
        } catch (e) {
            return '—';
        }
    }

    get approvalStatus() {
        return (this.submissionContext && this.submissionContext.approvalStatus) || 'Unknown';
    }

    get reviewerComments() {
        return (this.submissionContext && this.submissionContext.reviewerComments) || '';
    }

    // ─── Display helpers ─────────────────────────────────────────────────────

    get displayStatus() {
        if (!this.approvalStatus || this.approvalStatus === 'Unknown') return 'Pending Submission';
        return this.approvalStatus;
    }

    get statusBadgeClass() {
        const status = this.displayStatus;
        if (status === 'Approved' || status === 'Submitted' || status === 'Submitted to Account manager')
            return 'csr-status-badge csr-status-badge--success';
        if (status === 'Rejected by AM' || status === 'Needs Resubmit')
            return 'csr-status-badge csr-status-badge--error';
        if (status === 'Draft')
            return 'csr-status-badge csr-status-badge--warning';
        return 'csr-status-badge csr-status-badge--neutral';
    }

    get statusIcon() {
        const status = this.displayStatus;
        if (status === 'Approved') return 'utility:check';
        if (status === 'Submitted' || status === 'Submitted to Account manager' || status === 'Resubmitted to Account Manager') return 'utility:forward';
        if (status === 'Rejected by AM' || status === 'Needs Resubmit') return 'utility:close';
        if (status === 'Draft') return 'utility:edit';
        return 'utility:clock';
    }

    get isSubmitted() {
        return this.approvalStatus === 'Draft' || this.approvalStatus === 'Submitted' || this.approvalStatus === 'Submitted to Account manager' || this.approvalStatus === 'Needs Resubmit' || this.approvalStatus === 'Resubmitted to Account Manager';
    }

    get showNotQueuedMessage() {
        return !this.isSubmitted && this.approvalStatus !== 'Submitted to Client Recruiter';
    }

    get isDraft() {
        return this.approvalStatus === 'Draft';
    }

    get isSubmittedToAM() {
        return this.approvalStatus === 'Submitted' || this.approvalStatus === 'Submitted to Account manager' || this.approvalStatus === 'Resubmitted to Account Manager';
    }

    get hasReviewActions() {
        if (!this.isSubmitted) return false;
        if (this.showOpenWizardButton) return true;
        if (this.isDraft && this.showSubmitToAMButton) return true;
        if (this.isSubmittedToAM && (this.showNeedsResubmitButton || this.showRejectButton || this.showSubmitToClientButton)) return true;
        return false;
    }

    get showOpenWizardButton() {
        const isValidStatus = this.approvalStatus === 'Draft' || this.approvalStatus === 'Needs Resubmit';
        return isValidStatus && this.buttonConfigs.Open_Wizard !== false;
    }

    get showSubmitToAMButton() {
        return this.buttonConfigs.Submit_to_AM !== false;
    }

    get showNeedsResubmitButton() {
        return this.buttonConfigs.Needs_Resubmit !== false;
    }

    get showRejectButton() {
        return this.buttonConfigs.Reject !== false;
    }

    get showSubmitToClientButton() {
        return this.buttonConfigs.Submit_to_Client !== false;
    }

    get completedStageCount() {
        return this.stages.filter(s => s.completed).length;
    }

    get totalStageCount() {
        return this.stages.length;
    }

    get stages() {
        return this.stageStatusList;
    }

    get shouldShowReviewerNotes() {
        return this.emailAction === 'Rejected by AM' || this.emailAction === 'Needs Resubmit';
    }

    // ─── Event handlers ──────────────────────────────────────────────────────

    handleCommentChange(event) {
        this.comments = event.target.value;
    }

    handleRichTextChange(event) {
        this.emailBody = event.target.value;
    }

    // ─── Button Actions (Open Modal) ─────────────────────────────────────────

    handleOpenWizard() {
        this.showWizard = true;
    }

    handleCloseWizard() {
        this.showWizard = false;
        // Optionally trigger a refresh so the review screen updates if they changed anything
        this._stageStatusLoaded = false;
        this.loadStageStatus();
    }

    handleSubmitToAM() {
        this.openEmailModal('Submitted to Account manager', 'Submit to Account Manager');
    }

    handleApprove() {
        this.openEmailModal('Approved', 'Submit to Client');
    }

    handleReject() {
        this.openEmailModal('Rejected by AM', 'Reject Submission');
    }

    handleResubmit() {
        this.openEmailModal('Needs Resubmit', 'Request Resubmit');
    }

    openEmailModal(action, label) {
        this.emailAction = action;
        this.emailActionLabel = label;
        this.toRecipients = [];
        this.ccRecipients = [];
        this.bccRecipients = [];
        this.emailSubject = '';
        this.emailBody = '';
        this.comments = '';
        this.selectedFolderId = '';
        this.selectedTemplateId = '';
        this.folderTemplates = [];
        this.showEmailModal = true;
        this.isUpdating = true;

        Promise.all([
            getEmailDefaults({ recordId: this.recordId, action: action }),
            getEmailTemplateFolders(),
            getDefaultTemplateForAction({ recordId: this.recordId, action: action })
        ])
        .then(([defaults, folders, defaultTemplate]) => {
            if (defaults.to) this.toRecipients = defaults.to;
            if (defaults.cc) this.ccRecipients = defaults.cc;
            if (defaults.bcc) this.bccRecipients = defaults.bcc;
            // Apex Map<String,String> uses lowercase keys: 'id' / 'name'
            this.templateFolders = folders.map(f => ({ label: f.name, value: f.id }));

            if (defaultTemplate) {
                this.selectedFolderId = defaultTemplate.folderId;
                this.selectedTemplateId = defaultTemplate.templateId;
                this.emailSubject = defaultTemplate.subject;
                this.emailBody = defaultTemplate.body;
                
                // Load the templates for that folder so the dropdown populates
                getEmailTemplatesByFolder({ folderId: this.selectedFolderId })
                    .then(templates => {
                        this.folderTemplates = templates.map(t => ({ label: t.Name, value: t.Id }));
                        this._syncSelects();
                    });
            }
        })
        .catch(error => {
            this.showToast('Error', 'Failed to load email defaults.', 'error');
            console.error(error);
        })
        .finally(() => {
            this.isUpdating = false;
        });
    }

    closeEmailModal() {
        this.showEmailModal = false;
    }

    get isTemplatePickerDisabled() {
        return !this.folderTemplates || this.folderTemplates.length === 0;
    }

    // ─── Sending ─────────────────────────────────────────────────────────────

    handleSendEmailFromModal(event) {
        const emailDetails = event.detail;
        
        if (!emailDetails.toAddress) {
            this.showToast('Error', 'Please provide at least one recipient in the To field.', 'error');
            return;
        }

        if (this.emailAction === 'Rejected by AM' || this.emailAction === 'Needs Resubmit') {
            if (!emailDetails.comments) {
                this.showToast('Error', 'Please provide Reviewer Notes detailing the decision.', 'error');
                return;
            }
        }

        const modal = this.template.querySelector('c-candidate-submission-email-modal');
        if (modal) modal.setSendingState(true);

        sendEmailAndUpdateStatus({
            recordId: this.recordId,
            status: this.emailAction,
            comments: emailDetails.comments || '',
            toAddress: emailDetails.toAddress || '',
            ccAddress: emailDetails.ccAddress || '',
            bccAddress: emailDetails.bccAddress || '',
            subject: emailDetails.subject || '',
            body: emailDetails.body || ''
        })
        .then(() => {
            this.showToast('Success', `Submission marked as ${this.emailAction}. The email is being sent.`, 'success');
            this.closeEmailModal();
            this._stageStatusLoaded = false;
            this.loadStageStatus();
            
            // Notify LDS that the record has been changed so @wire fetches new data
            if (this.recordId) {
                getRecordNotifyChange([{ recordId: this.recordId }]);
            }
            this.dispatchEvent(new RefreshEvent());
        })
        .catch(error => {
            this.showToast('Error', error.body ? error.body.message : error.message, 'error');
        })
        .finally(() => {
            if (modal) modal.setSendingState(false);
        });
    }

    // ─── Sending ─────────────────────────────────────────────────────────────



    showToast(title, message, variant) {
        if (title !== 'Existing Submission Found') return;
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    handleWizardSuccess(event) {
        if (event && event.preventDefault) {
            event.preventDefault();
        }
        this.showWizard = false;
        // Refresh the page data
        this.dispatchEvent(new RefreshEvent());
        // Legacy refresh removed to prevent LDS hang
        // try {
        //     eval("$A.get('e.force:refreshView').fire();");
        // } catch(e) {}
    }

    // ─── Sync native <select> values after render ────────────────────────────
    renderedCallback() {
        this._syncSelects();
    }

    _syncSelects() {
        if (!this.showEmailModal) return;
        // Native <select> doesn't two-way bind in LWC — set value programmatically
        const folderSel = this.template.querySelector('[data-id="folder-select"]');
        if (folderSel && this.selectedFolderId) {
            folderSel.value = this.selectedFolderId;
        }
        const templateSel = this.template.querySelector('[data-id="template-select"]');
        if (templateSel && this.selectedTemplateId) {
            templateSel.value = this.selectedTemplateId;
        }
    }
}
