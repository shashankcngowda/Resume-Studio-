import { LightningElement, api, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

import getInitialData from '@salesforce/apex/CandidateSubmissionController.getInitialData';
import getInitialDataWithJobApplicant from '@salesforce/apex/CandidateSubmissionController.getInitialDataWithJobApplicant';
import saveSubmission from '@salesforce/apex/CandidateSubmissionController.saveSubmission';
import getOrCreateDraftSubmission from '@salesforce/apex/CandidateSubmissionController.getOrCreateDraftSubmission';
import saveDraftState from '@salesforce/apex/CandidateSubmissionController.saveDraftState';
import getReviewButtons from '@salesforce/apex/CandidateSubmissionController.getReviewButtons';
import removeSubmissionDocument from '@salesforce/apex/CandidateSubmissionController.removeSubmissionDocument';
import startOverSubmission from '@salesforce/apex/CandidateSubmissionController.startOverSubmission';
import sendEmailAndUpdateStatus from '@salesforce/apex/CandidateSubmissionReviewController.sendEmailAndUpdateStatus';



import { NavigationMixin } from 'lightning/navigation';

export default class CandidateSubmission extends NavigationMixin(LightningElement) {
    _recordId;
    _preSelectedResumeId = null;

    @api objectApiName;
    @api preSelectedResumeName = '';
    @api hideHeader = false;
    @api selectedTemplateId = 'tmpl1'; // default packaged layout (Resumepdfgenerator); job applicant flow can override explicitly
    @api submissionId;
    @api jobApplicantId;
    @api preSelectedResumeAttachmentId = null; // pre-created InlinePreview attachment ID from rspLayout

    @track _internalTemplateId = 'tmpl1';

    @api
    get recordId() {
        return this._recordId;
    }
    set recordId(value) {
        this._recordId = value;
        if (this._isConnected && value) {
            this.fetchInitialData();
        }
    }

    connectedCallback() {
        this._isConnected = true;
        this._internalTemplateId = this.selectedTemplateId || 'tmpl1';
        if (this._recordId) {
            this.fetchInitialData();
        }
    }

    @api
    get preSelectedResumeId() {
        return this._preSelectedResumeId;
    }
    set preSelectedResumeId(value) {
        this._preSelectedResumeId = value;
        if (value) {
            this.submissionData = {
                ...this.submissionData,
                documents: {
                    ...this.submissionData.documents,
                    Resume: value
                }
            };
        }
    }

    @track currentStage = null;
    @track stages = [];
    @track isLoading = true;
    @track missingItems = [];
    @track showValidationModal = false;

    @track showAccountManagerModal = false;
    @track selectedAccountManagerId = null;
    @track amPickerError = null;

    @track submissionRecordId = null;
    @track defaultAttachmentMode = '';
    @track protocolText = '';

    @track customToast = null;
    @track showStartOverConfirm = false;

    @track reviewButtons = [];
    @track showEmailModal = false;
    @track emailModalHeader = '';
    @track emailToRecipients = [];
    @track currentSubmitAction = '';

    @track mergedPdfAttachmentId = null;
    @track isCombineEnabled = true;
    @track individualDocIds = [];
    // Stores extra doc IDs per stage when mergeReferences=false (array of IDs beyond the first)
    @track stageAdditionalDocIds = {};

    @wire(getReviewButtons)
    wiredReviewButtons({ data, error }) {
        if (data) {
            this.reviewButtons = data;
        } else if (error) {
            console.error('Error fetching review buttons', error);
        }
    }

    @track submissionData = {
        candidateId:    null,
        jobApplicantId: null,
        accountId:      null,
        documents:      {},
        stageStatus:    {}
    };

    // ─── Stage getters ────────────────────────────────────────────────────────

    // Only Resume and Review get dedicated HTML template blocks.
    get isResumeStage()  { return this.currentStage === 'Resume'; }
    get isReviewStage()  { return this.currentStage === 'Review'; }

    // All other stages go through component-type template blocks (3 blocks cover all stages).
    get isDynamicStage() {
        return !!this.currentStage && !this.isResumeStage && !this.isReviewStage;
    }

    get currentStageSaveButtonLabel() {
        if (!this.isDynamicStage) return 'Save';
        const stage = (this.stages || []).find(s => s.value === this.currentStage);
        return (stage && stage.saveButtonLabel) ? stage.saveButtonLabel : 'Save';
    }

    get currentStageName() {
        const stage = (this.stages || []).find(s => s.value === this.currentStage);
        // Strip any "(x)" from the label if there are document counts
        let label = stage ? stage.label : 'Confidential Info';
        if (label && label.indexOf('(') > 0) {
            label = label.split('(')[0].trim();
        }
        return label;
    }

    // Resolve LWC_Component_Name__c for the current stage.
    get _currentLwcName() {
        if (!this.isDynamicStage) return null;
        const stage = (this.stages || []).find(s => s.value === this.currentStage);
        return (stage && stage.lwcComponentName) ? stage.lwcComponentName : this._deriveLwcName(this.currentStage);
    }

    // ─── Component-type getters ──────────────────────────────────────────────
    // Each getter maps to ONE <template if:true> block in the HTML.
    // Adding new file-based stages (Drug Test, TB Test, etc.) costs ZERO code here
    // because they all share the isFileRequirementComponent block via MDT.
    // Only a brand new UI type needs a new getter + HTML block.
    get isReferencesComponent()      { return this._currentLwcName === 'candidateSubmissionStageReferences'; }
    get isFileRequirementComponent() { return this._currentLwcName === 'candidateSubmissionStageFileRequirement'; }
    get isCredentialsComponent()     { return this._currentLwcName === 'candidateSubmissionStageCredentials'; }
    get isConfidentialInfoComponent(){ return this._currentLwcName === 'candidateSubmissionStageConfidentialInfo' || this._currentLwcName === 'candidateSubmissionConfidential' || this._currentLwcName === 'c-candidate-submission-confidential'; }

    get isFlowComponent()            { return !!this._currentFlowApiName; }

    get _currentFlowApiName() {
        if (!this.isDynamicStage) return null;
        const stage = (this.stages || []).find(s => s.value === this.currentStage);
        return (stage && stage.flowApiName) ? stage.flowApiName : null;
    }

    get flowInputVariables() {
        return [
            {
                name: 'recordId',
                type: 'String',
                value: this.submissionData.candidateId
            }
        ];
    }

    // Props forwarded to dynamic-stage components
    get currentStageDocumentId() {
        return (this.submissionData.documents || {})[this.currentStage] || null;
    }

    get currentStageQuestionnaireState() {
        return (this.submissionData.questionnaireState || {})[this.currentStage] || null;
    }

    get currentStageExcludedIds() {
        return this.getExcludedDocIdsFor(this.currentStage);
    }

    get currentStageMergeReferences() {
        const stage = (this.stages || []).find(s => s.value === this.currentStage);
        return stage && stage.mergeReferences !== undefined ? stage.mergeReferences : true;
    }

    get tabsStickyClass() {
        return this.hideHeader
            ? 'cs-tabs-sticky cs-tabs-sticky--no-header'
            : 'cs-tabs-sticky';
    }

    get stagesWithMeta() {
        const stageList  = this.stages || [];
        const currentIdx = stageList.findIndex((s) => s.value === this.currentStage);

        return stageList.map((s, idx) => {
            const isPassed  = idx < currentIdx;
            const isActive  = s.value === this.currentStage;

            let isFilled = !!(this.submissionData.documents && this.submissionData.documents[s.value]);
            if (s.flowApiName && this.submissionData.stageStatus && this.submissionData.stageStatus[s.apiName] === true) {
                isFilled = true;
            }
            if (s.value === 'Review') isFilled = false;

            const isSkipped = isPassed && !isFilled && s.value !== 'Review';

            let tabClass  = 'cs-tab';
            let iconClass = 'cs-tab-icon';
            if (isActive) {
                tabClass  += ' cs-tab--active';
                iconClass += ' cs-tab-icon--active';
            } else if (isFilled) {
                tabClass  += ' cs-tab--done';
                iconClass += ' cs-tab-icon--done';
            } else if (isSkipped) {
                tabClass  += ' cs-tab--skipped';
                iconClass += ' cs-tab-icon--skipped';
            }

            let finalLabel = s.label;
            if (s.documentCount && s.documentCount > 0) {
                finalLabel += ` (${s.documentCount})`;
            }

            return { ...s, label: finalLabel, isDone: isFilled, isSkipped, isActive, tabClass, iconClass };
        });
    }

    closeCustomToast() {
        this.customToast = null;
    }

    // ─── Start Over ───────────────────────────────────────────────────────────

    handleStartOverClick() {
        this.showStartOverConfirm = true;
    }

    handleStartOverCancel() {
        this.showStartOverConfirm = false;
    }

    handleStartOverConfirm() {
        this.showStartOverConfirm = false;
        this.isLoading = true;

        // Preserve the Resume document selection before clearing everything
        const resumeDocId = (this.submissionData.documents || {}).Resume || null;

        startOverSubmission({
            oldSubmissionId : this.submissionRecordId,
            candidateId     : this.submissionData.candidateId,
            jobApplicantId  : this.submissionData.jobApplicantId,
            accountId       : this.submissionData.accountId
        })
        .then((newSubId) => {
            // 1. Update the submission record ID to the new blank draft
            this.submissionRecordId = newSubId;

            // 2. Reset all document selections, keeping only Resume
            const blankDocs = {};
            (this.stages || []).forEach(s => {
                if (s.value && s.value !== 'Review') {
                    blankDocs[s.value] = null;
                }
            });
            blankDocs.Resume = resumeDocId;

            // 3. Reset all stage statuses
            const blankStatus = {};
            (this.stages || []).forEach(s => {
                if (s.value && s.value !== 'Review') {
                    const key = s.apiName || (s.value.endsWith('__c') ? s.value : s.value + '__c');
                    blankStatus[key] = s.value.includes('References') ? 'None' : false;
                }
            });
            // Mark Resume as filled only if a resume was already selected
            const resumeStage = (this.stages || []).find(s => s.value === 'Resume');
            if (resumeStage) {
                const resumeKey = resumeStage.apiName || 'Has_Resume__c';
                blankStatus[resumeKey] = !!resumeDocId;
            }

            this.submissionData = {
                ...this.submissionData,
                documents   : blankDocs,
                stageStatus : blankStatus
            };

            // 4. Jump back to the first stage (Resume)
            this.currentStage = (this.stages && this.stages.length > 0)
                ? this.stages[0].value
                : 'Resume';

            // 5. Clear any merged PDF state from the review stage
            this.mergedPdfAttachmentId = null;
            this.individualDocIds      = [];

            // 6. Persist the clean state on the new record
            this._persistDraftState();

            this.showToast(
                'Started Over',
                'All submission data has been cleared.' + (resumeDocId ? ' Your resume selection was kept.' : ''),
                'success'
            );
        })
        .catch((err) => {
            this.showToast('Error', 'Failed to start over. ' + this.getErrorMessage(err), 'error');
        })
        .finally(() => {
            this.isLoading = false;
        });
    }

    // ─── Data loading ────────────────────────────────────────────────────────

    fetchInitialData() {
        this.isLoading = true;
        getInitialDataWithJobApplicant({ recordId: this.recordId, objectName: this.objectApiName, specificJobAppId: this.jobApplicantId })
            .then((result) => {
                this.submissionData = {
                    ...this.submissionData,
                    candidateId:    result.candidateId,
                    jobApplicantId: result.jobApplicantId || this.jobApplicantId,
                    accountId:      result.accountId,
                    accountManagerName: result.jobApplicantAccountManagerName,
                    accountManagerEmail: result.jobApplicantAccountManagerEmail,
                    hiringManagerName: result.jobApplicantHiringManagerName,
                    hiringManagerEmail: result.jobApplicantHiringManagerEmail,
                    clientRecruiterName: result.jobApplicantClientRecruiterName,
                    clientRecruiterEmail: result.jobApplicantClientRecruiterEmail
                };
                
                this.defaultAttachmentMode = result.defaultAttachmentMode || '';
                this.protocolText = result.protocolText || '';

                if (result.lastResumeTemplateId) {
                    this._internalTemplateId = result.lastResumeTemplateId;
                }

                if (result.hasExistingSubmission) {
                    this.showToast('Existing Submission Found', 'This applicant already has a candidate submission on record.', 'info');
                }

                if (result.submissionStages && result.submissionStages.length > 0) {
                    const newStages = result.submissionStages.map((s) => ({
                        label:            s.label,
                        value:            s.stageKey,
                        stepNum:          s.stageIndex,
                        iconName:         s.iconName,
                        isRequired:       s.isRequired,
                        isActive:         s.isActive,
                        documentCount:    s.documentCount || 0,
                        // lwcComponentName comes from MDT via getStageConfig embedded in getInitialData
                        // fallback: derive from stageKey for known stages
                        lwcComponentName: s.lwcComponentName || this._deriveLwcName(s.stageKey),
                        apiName:          s.submissionFieldApiName || (s.stageKey.endsWith('__c') ? s.stageKey : s.stageKey + '__c'),
                        saveButtonLabel:  s.saveButtonLabel,
                        flowApiName:      s.flowApiName,
                        mergeReferences:  s.mergeReferences !== undefined ? s.mergeReferences : true
                    }));

                    // Always append Review & Submit as the final stage
                    const hasReview = newStages.some((s) => s.value === 'Review');
                    if (!hasReview) {
                        newStages.push({
                            label: 'Review & Submit', value: 'Review',
                            stepNum: newStages.length + 1,
                            iconName: 'utility:upload',
                            isRequired: false, isActive: true,
                            lwcComponentName: null
                        });
                    }

                    this.stages = newStages;

                    // Dynamically initialise documents and stageStatus from whatever stages came back
                    const docs   = { ...this.submissionData.documents };
                    const status = { ...this.submissionData.stageStatus };

                    newStages.forEach((s) => {
                        if (s.value && s.value !== 'Review') {
                            if (docs[s.value] === undefined) docs[s.value] = null;
                            const statusKey = s.apiName;
                            if (status[statusKey] === undefined) {
                                status[statusKey] = s.value.includes('References') ? 'None' : false;
                            }
                        }
                    });

                    this.submissionData = { ...this.submissionData, documents: docs, stageStatus: status };
                    this.currentStage   = this.stages[0].value;
                } else {
                    // Minimal fallback — Apex getDefaultStages() should always return data from MDT
                    this.stages = [
                        { label: 'Resume',         value: 'Resume',     stepNum: 1, iconName: 'utility:user',    isRequired: true,  isActive: true, lwcComponentName: 'candidateSubmissionStageResume'          },
                        { label: 'Review & Submit', value: 'Review',     stepNum: 2, iconName: 'utility:upload',  isRequired: false, isActive: true, lwcComponentName: null }
                    ];
                    this.currentStage = 'Resume';
                    const docs = { Resume: null };
                    this.submissionData = { ...this.submissionData, documents: docs, stageStatus: {} };
                }

                if (this._preSelectedResumeId) {
                    this.submissionData = {
                        ...this.submissionData,
                        documents: { ...this.submissionData.documents, Resume: this._preSelectedResumeId }
                    };
                }

                return this._initDraftSubmission();
            })
            .catch((error) => {
                this.showToast('Error', `Failed to load context. ${this.getErrorMessage(error)}`, 'error');
            })
            .finally(() => {
                this.isLoading = false;
            });
            
        getReviewButtons()
            .then(buttons => {
                this.reviewButtons = buttons;
            })
            .catch(error => {
                console.error('Error fetching review buttons', error);
            });
    }

    // Derive LWC component name from stage key for the hardcoded-fallback path only.
    _deriveLwcName(stageKey) {
        if (stageKey === 'Resume')           return 'candidateSubmissionStageResume';
        if (stageKey === 'References')       return 'candidateSubmissionStageReferences';
        if (stageKey === 'Credentials')      return 'candidateSubmissionStageCredentials';
        if (stageKey === 'ConfidentialInfo') return 'candidateSubmissionConfidential';
        // BLS, ACLS and any future file-based stage
        return 'candidateSubmissionStageFileRequirement';
    }

    async _initDraftSubmission() {
        try {
            const draft = await getOrCreateDraftSubmission({
                candidateId:          this.submissionData.candidateId,
                jobApplicantId:       this.submissionData.jobApplicantId,
                accountId:            this.submissionData.accountId,
                specificSubmissionId: this.submissionId
            });

            this.submissionRecordId = draft.submissionId;
            this.currentApprovalStatus = draft.approvalStatus;
            console.log('[Draft] submissionRecordId:', this.submissionRecordId, 'isExisting:', draft.isExisting);

            if (draft.isExisting && draft.documentSelectionJson) {
                try {
                    const saved = JSON.parse(draft.documentSelectionJson);

                    if (saved.documents) {
                        const mergedDocs = { ...this.submissionData.documents, ...saved.documents };
                        // If the wizard was opened with a freshly generated resume (from rspLayout),
                        // it must override the old resume ID stored in the draft (which might be deleted).
                        if (this._preSelectedResumeId) {
                            mergedDocs.Resume = this._preSelectedResumeId;
                        }

                        this.submissionData = {
                            ...this.submissionData,
                            documents: mergedDocs
                        };

                        // Derive stageStatus from restored documents.
                        // Any stage that has a document ID is considered "filled", even if the
                        // user never clicked into that tab in this wizard session.
                        const derivedStatus = { ...this.submissionData.stageStatus };
                        const stageList = this.stages || [];
                        stageList.forEach((s) => {
                            if (s.value && s.value !== 'Review') {
                                const docId = this.submissionData.documents[s.value];
                                if (docId) {
                                    const targetStage = stageList.find(stage => stage.value === s.value);
                                    const statusKey = (targetStage && targetStage.apiName) ? targetStage.apiName : (s.value.endsWith('__c') ? s.value : `${s.value}__c`);
                                    if (s.value === 'References') {
                                        // Only upgrade None → Completed, never downgrade
                                        if (!derivedStatus['References__c'] || derivedStatus['References__c'] === 'None') {
                                            derivedStatus['References__c'] = 'Completed';
                                        }
                                    } else {
                                        derivedStatus[statusKey] = true;
                                    }
                                }
                            }
                        });
                        this.submissionData = {
                            ...this.submissionData,
                            stageStatus: derivedStatus
                        };
                    }

                    // Explicit stageStatus from JSON takes priority over derived values
                    if (saved.stageStatus) {
                        this.submissionData = {
                            ...this.submissionData,
                            stageStatus: { ...this.submissionData.stageStatus, ...saved.stageStatus }
                        };
                    }

                    if (saved.lastFilledStage) {
                        const stageList = this.stages || [];
                        const targetIdx = stageList.findIndex((s) => s.value === saved.lastFilledStage);
                        if (targetIdx >= 0) {
                            // this.currentStage = stageList[targetIdx].value;
                            console.log('[Draft] Restored to stage:', this.currentStage);
                        }
                    }

                    // Restore previously selected template so the resume preview matches
                    if (saved.selectedTemplateId) {
                        this.selectedTemplateId = saved.selectedTemplateId;
                    }

                    // (No pre-selected resume variable logic needed anymore, HTML uses submissionData.documents.Resume)
                } catch (parseErr) {
                    console.warn('[Draft] Failed to parse saved state:', parseErr);
                }
            }
        } catch (err) {
            console.error('[Draft] Failed to create/restore draft:', err);
        }
    }

    _persistDraftState() {
        if (!this.submissionRecordId) return;

        const stageList = this.stages || [];
        let lastFilledStage = null;
        for (let i = stageList.length - 1; i >= 0; i--) {
            const s = stageList[i];
            if (s.value !== 'Review' && this.submissionData.documents?.[s.value]) {
                lastFilledStage = s.value;
                break;
            }
        }
        if (!lastFilledStage && this.currentStage !== 'Resume') {
            lastFilledStage = this.currentStage;
        }

        const stateJson = JSON.stringify({
            documents:          this.submissionData.documents,
            stageStatus:        this.submissionData.stageStatus,
            lastFilledStage:    lastFilledStage || this.currentStage,
            isCombineEnabled:   this.isCombineEnabled,
            selectedTemplateId: this.selectedTemplateId
        });

        saveDraftState({ submissionId: this.submissionRecordId, documentSelectionJson: stateJson })
            .catch((err) => console.warn('[Draft] Failed to persist state:', err));
    }

    getExcludedDocIdsFor(stageKey) {
        const d   = this.submissionData.documents || {};
        const ids = [];
        Object.keys(d).forEach((k) => {
            if (k !== stageKey && d[k]) {
                if (Array.isArray(d[k])) ids.push(...d[k]);
                else ids.push(d[k]);
            }
        });
        return ids;
    }

    // ─── Event handlers ───────────────────────────────────────────────────────

    handleResumeSelectionChange(event) {
        const selectedResumeId   = event.detail?.selectedResumeId || null;
        const selectedResumeName = event.detail?.selectedResumeName || '';

        const nextStageStatus = { ...this.submissionData.stageStatus };
        const targetStage     = (this.stages || []).find(s => s.value === 'Resume');
        const statusKey       = (targetStage && targetStage.apiName) ? targetStage.apiName : 'Has_Resume__c';
        nextStageStatus[statusKey] = !!selectedResumeId;

        this.submissionData = {
            ...this.submissionData,
            documents: { ...this.submissionData.documents, Resume: selectedResumeId },
            stageStatus: nextStageStatus
        };

        if (selectedResumeName) this.preSelectedResumeName = selectedResumeName;

        this._persistDraftState();
    }

    handleFileStageSelectionChange(event) {
        const stageKey           = event.detail?.stageKey;
        const selectedDocumentId = event.detail?.selectedDocumentId || null;
        const additionalDocIds   = event.detail?.additionalDocumentIds || [];
        const questionnaireState = event.detail?.questionnaireState || null;
        if (!stageKey) return;

        const nextStageStatus = { ...this.submissionData.stageStatus };
        const targetStage     = (this.stages || []).find(s => s.value === stageKey);
        const statusKey       = (targetStage && targetStage.apiName) ? targetStage.apiName : (stageKey.endsWith('__c') ? stageKey : stageKey + '__c');

        if (stageKey.includes('References')) {
            nextStageStatus[statusKey] = selectedDocumentId ? 'Completed' : 'None';
        } else {
            nextStageStatus[statusKey] = !!(selectedDocumentId || additionalDocIds.length > 0);
        }

        // Store additional doc IDs for stages with multiple individual files (mergeReferences=false)
        if (additionalDocIds.length > 0) {
            this.stageAdditionalDocIds = { ...this.stageAdditionalDocIds, [stageKey]: additionalDocIds };
        } else {
            // Clear any previous additional docs if selection changed
            const copy = { ...this.stageAdditionalDocIds };
            delete copy[stageKey];
            this.stageAdditionalDocIds = copy;
        }

        // Store as array if there are additional docs so the Review stage sees ALL generated docs
        let documentValue = selectedDocumentId;
        if (selectedDocumentId && additionalDocIds.length > 0) {
            documentValue = [selectedDocumentId, ...additionalDocIds];
        } else if (!selectedDocumentId && additionalDocIds.length > 0) {
            documentValue = [...additionalDocIds];
        }

        const nextQuestionnaireState = { ...(this.submissionData.questionnaireState || {}) };
        if (questionnaireState) {
            nextQuestionnaireState[stageKey] = questionnaireState;
        } else if (documentValue === null) {
            delete nextQuestionnaireState[stageKey];
        }

        this.submissionData = {
            ...this.submissionData,
            documents:          { ...this.submissionData.documents, [stageKey]: documentValue },
            stageStatus:        nextStageStatus,
            questionnaireState: nextQuestionnaireState
        };

        this._persistDraftState();
    }

    handleReviewMergedChange(event) {
        this.mergedPdfAttachmentId = event.detail?.mergedPdfAttachmentId || null;
        this.isCombineEnabled      = event.detail?.isCombineEnabled !== false;
        this.individualDocIds      = event.detail?.individualDocIds || [];

        console.log('[Parent] handleReviewMergedChange — isCombineEnabled:', this.isCombineEnabled);
        console.log('[Parent] handleReviewMergedChange — individualDocIds:', JSON.stringify(this.individualDocIds));

        // Instantly save the user's toggle state so if they close without submitting, it's remembered.
        this._persistDraftState();
    }

    handleDocumentRemove(event) {
        const stageKey = event.detail?.stageKey;
        if (!stageKey) return;

        const docIdToRemove = this.submissionData.documents[stageKey];

        console.log(`[Parent] Removing document for stage: ${stageKey}`);

        // 1. Clear the document reference from the stage
        this.submissionData.documents[stageKey] = null;
        
        // 2. Mark the stage as incomplete
        const nextStageStatus = { ...this.submissionData.stageStatus };
        const targetStage = (this.stages || []).find(s => s.value === stageKey);
        
        if (targetStage) {
            const statusKey = targetStage.apiName ? targetStage.apiName : (stageKey.endsWith('__c') ? stageKey : stageKey + '__c');
            
            if (stageKey.includes('References')) {
                nextStageStatus[statusKey] = 'None';
            } else {
                nextStageStatus[statusKey] = false;
            }
        }

        // 3. Update the state
        this.submissionData = {
            ...this.submissionData,
            documents: { ...this.submissionData.documents },
            stageStatus: nextStageStatus
        };

        // 4. If Resume was deleted, clear the pre-selected resume
        if (stageKey === 'Resume') {
            this._preSelectedResumeId = null;
            this.preSelectedResumeName = null;
        }

        // 5. Persist the updated state
        this._persistDraftState();
        
        // 6. Physically remove the attachment from the submission record
        if (docIdToRemove && this.submissionRecordId) {
            removeSubmissionDocument({ 
                submissionId: this.submissionRecordId, 
                documentId: docIdToRemove 
            }).catch(err => {
                console.error('Failed to physically remove document from server:', err);
            });
        }

        // 7. Force reload the review stage to reflect changes
        const reviewCmp = this.template.querySelector('c-candidate-submission-stage-review');
        if (reviewCmp) {
            reviewCmp.refreshDocuments();
        }

        this.dispatchEvent(new ShowToastEvent({
            title: 'Removed',
            message: 'Document removed successfully.',
            variant: 'info'
        }));
    }

    handleStageDocumentsRefresh() {
        // Stage components own their own data reload
    }

    handleFlowStatusChange(event) {
        if (event.detail.status === 'FINISHED' || event.detail.status === 'FINISHED_SCREEN') {
            const nextStageStatus = { ...this.submissionData.stageStatus };
            const targetStage     = (this.stages || []).find(s => s.value === this.currentStage);
            if (targetStage) {
                const statusKey = targetStage.apiName;
                nextStageStatus[statusKey] = true;
                
                this.submissionData = {
                    ...this.submissionData,
                    stageStatus: nextStageStatus
                };
                this._persistDraftState();
                this.handleNext();
            }
        }
    }

    // ─── Navigation ──────────────────────────────────────────────────────────

    // Returns reference to the currently visible stage child component.
    _getCurrentStageCmp() {
        if (this.isResumeStage) {
            return this.template.querySelector('c-candidate-submission-stage-resume');
        }
        if (this.isDynamicStage) {
            return this.template.querySelector('[data-dynamic-stage]');
        }
        return null;
    }

    async handleNext() {
        const stageList = this.stages || [];
        const idx       = stageList.findIndex((s) => s.value === this.currentStage);

        // ── 1. Let the stage component validate/save (e.g. generate resume PDF) ──
        const stageCmp = this._getCurrentStageCmp();
        if (stageCmp && typeof stageCmp.validateAndSave === 'function') {
            this.isLoading = true;
            const isValid = await stageCmp.validateAndSave();
            this.isLoading = false;
            if (isValid === false) return;
        }

        // Wait a tick for any asynchronous events (like resumeselectionchange) to update state
        await new Promise(resolve => setTimeout(resolve, 50));

        // ── 2. Required check LAST — show toast immediately if stage is empty ──
        if (idx >= 0) {
            const currentStageObj = stageList[idx];
            if (currentStageObj.isRequired) {
                let isFilled = !!this.submissionData.documents[currentStageObj.value];
                if (currentStageObj.flowApiName && this.submissionData.stageStatus && this.submissionData.stageStatus[currentStageObj.apiName] === true) {
                    isFilled = true;
                }
                if (!isFilled) {
                    this.showToast(
                        'Required Stage',
                        `"${currentStageObj.label}" is required — please upload or select a document before continuing.`,
                        'warning'
                    );
                    return;
                }
            }
        }

        if (idx < stageList.length - 1) {
            this.currentStage = stageList[idx + 1].value;
            this.scrollToStageTop();
        }
    }

    async handlePrevious() {
        const stageList = this.stages || [];
        const idx       = stageList.findIndex((s) => s.value === this.currentStage);

        const stageCmp = this._getCurrentStageCmp();
        if (stageCmp && typeof stageCmp.validateAndSave === 'function') {
            this.isLoading = true;
            const isValid = await stageCmp.validateAndSave();
            this.isLoading = false;
            if (!isValid) return;
        }

        if (idx > 0) {
            this.currentStage = stageList[idx - 1].value;
            this.scrollToStageTop();
        }
    }

    async handleStageSelect(event) {
        const targetStage = event.currentTarget.dataset.value;
        if (!targetStage || targetStage === this.currentStage) return;

        // ── Let the current stage component validate/save before switching ──
        const stageCmp = this._getCurrentStageCmp();
        if (stageCmp && typeof stageCmp.validateAndSave === 'function') {
            this.isLoading = true;
            const isValid = await stageCmp.validateAndSave();
            this.isLoading = false;
            if (isValid === false) return;
        }

        this.currentStage = targetStage;
        this.scrollToStageTop();
    }

    scrollToStageTop() {
        requestAnimationFrame(() => {
            const card = this.template.querySelector('.cs-card');
            if (card) {
                const top = card.getBoundingClientRect().top + window.pageYOffset - 8;
                window.scrollTo({ top: Math.max(top, 0), behavior: 'smooth' });
                return;
            }
            window.scrollTo({ top: 0, behavior: 'smooth' });
        });
    }

    // ─── Submit flow ─────────────────────────────────────────────────────────

    async handleDynamicSubmit(event) {
        this.currentSubmitAction = event.currentTarget.dataset.action;
        console.log('[CS] handleDynamicSubmit — action:', this.currentSubmitAction);

        // Email-only actions (AM / Client) open the modal immediately — no PDF validation needed
        const isEmailAction = this.currentSubmitAction === 'submitToAM' || this.currentSubmitAction === 'submitToAMApproval' || this.currentSubmitAction === 'submitToClient' || this.currentSubmitAction === 'submitToClientRecruiter';
        console.log('[CS] isEmailAction:', isEmailAction);

        const reviewCmp = this.template.querySelector('c-candidate-submission-stage-review');
        if (reviewCmp && typeof reviewCmp.getMergedChangeDetail === 'function') {
            const latest = reviewCmp.getMergedChangeDetail();
            
            if (isEmailAction && latest.isCombineEnabled && !latest.mergedPdfAttachmentId) {
                if (latest.mergeError) {
                    this.showToast('PDF Merge Error', latest.mergeError, 'error');
                    return;
                }
                if (latest.isMerging) {
                    this.showToast('Please Wait', 'The combined PDF is still being generated. Please wait a moment and try again.', 'info');
                    return;
                }
                // Fallback: If not merging and no error but ID is missing, something went wrong.
                this.showToast('PDF Unavailable', 'The combined PDF is not available. Please try toggling the merge setting or refreshing the documents.', 'error');
                return;
            }

            this.mergedPdfAttachmentId = latest.mergedPdfAttachmentId;
            this.isCombineEnabled      = latest.isCombineEnabled;
            this.individualDocIds      = latest.individualDocIds || [];
        }

        if (!isEmailAction) {
            if (reviewCmp) {
                const validation = await reviewCmp.validateForSubmit();
                if (!validation?.ok) {
                    this.showToast('PDF Required', validation?.errorMessage || 'Please use only PDF files.', 'error');
                    return;
                }
            }
        }

        const d       = this.submissionData.documents;
        const missing = [];
        this.stages.forEach((s) => {
            if (s.isRequired && s.value !== 'Review' && !d[s.value]) {
                missing.push(s.label);
            }
        });

        if (missing.length > 0) {
            this.missingItems        = missing;
            this.showValidationModal = true;
            return;
        }

        this.proceedWithAction();
    }

    closeValidationModal() {
        this.showValidationModal = false;
    }

    handleProceedSubmit() {
        this.showValidationModal = false;
        this.proceedWithAction();
    }

    proceedWithAction() {
        console.log('[CS] proceedWithAction — currentSubmitAction:', this.currentSubmitAction);
        if (this.currentSubmitAction === 'submitToAM' || this.currentSubmitAction === 'submitToAMApproval') {
            this.emailModalHeader = this.currentSubmitAction === 'submitToAMApproval' ? 'Submit for Internal Approval' : 'Submit to Account Manager';
            this.emailToRecipients = [];
            if (this.submissionData.accountManagerEmail) {
                this.emailToRecipients.push({
                    name: this.submissionData.accountManagerName || this.submissionData.accountManagerEmail,
                    email: this.submissionData.accountManagerEmail,
                    isAutoFill: 'true'
                });
            }
            this.showEmailModal = true;
            console.log('[CS] showEmailModal set to TRUE for AM');
        } else if (this.currentSubmitAction === 'submitToClient') {
            this.emailModalHeader = 'Submit to Client';
            this.emailToRecipients = [];
            if (this.submissionData.hiringManagerEmail) {
                this.emailToRecipients.push({
                    name: this.submissionData.hiringManagerName || this.submissionData.hiringManagerEmail,
                    email: this.submissionData.hiringManagerEmail,
                    isAutoFill: 'true'
                });
            }
            this.showEmailModal = true;
            console.log('[CS] showEmailModal set to TRUE for Client');
        } else if (this.currentSubmitAction === 'submitToClientRecruiter') {
            this.emailModalHeader = 'Submit to Client Recruiter';
            this.emailToRecipients = [];
            if (this.submissionData.clientRecruiterEmail) {
                this.emailToRecipients.push({
                    name: this.submissionData.clientRecruiterName || this.submissionData.clientRecruiterEmail,
                    email: this.submissionData.clientRecruiterEmail,
                    isAutoFill: 'true'
                });
            }
            this.showEmailModal = true;
            console.log('[CS] showEmailModal set to TRUE for Client Recruiter');
        } else {
            // submit without email
            this.executeSubmit(true, null);
        }
    }

    closeEmailModal() {
        this.showEmailModal = false;
    }

    async handleSendEmailFromModal(event) {
        const emailDetails = event.detail;
        const modal = this.template.querySelector('c-candidate-submission-email-modal');
        if (modal) modal.setSendingState(true);
        
        try {
            await this.executeSubmit(true, emailDetails);
            this.showEmailModal = false;
        } catch (error) {
            // showToast is handled inside executeSubmit on error
        } finally {
            if (modal) modal.setSendingState(false);
        }
    }

    async executeSubmit(skipEmail = false, emailDetails = null) {


        const reviewCmp = this.template.querySelector('c-candidate-submission-stage-review');
        if (reviewCmp && typeof reviewCmp.getMergedChangeDetail === 'function') {
            const latest = reviewCmp.getMergedChangeDetail();
            this.mergedPdfAttachmentId = latest.mergedPdfAttachmentId;
            this.isCombineEnabled      = latest.isCombineEnabled;
            this.individualDocIds      = latest.individualDocIds || [];
        }

        // Safety net: if individualDocIds is empty, collect from documents map dynamically
        if (!this.individualDocIds || this.individualDocIds.length === 0) {
            const d = this.submissionData.documents || {};
            this.individualDocIds = Object.values(d)
                .flat()
                .filter(id => id && typeof id === 'string' && (id.startsWith('069') || id.startsWith('00P')));
            console.log('[Parent] executeSubmit — safety net individualDocIds:', JSON.stringify(this.individualDocIds));
        }

        // Merge in any additional doc IDs from stages that have multiple individual files
        const extraIds = Object.values(this.stageAdditionalDocIds || {}).flat();
        if (extraIds.length > 0) {
            const existing = new Set(this.individualDocIds);
            extraIds.forEach(id => { if (id && !existing.has(id)) this.individualDocIds.push(id); });
            console.log('[Parent] executeSubmit — merged extra stage doc IDs:', JSON.stringify(this.individualDocIds));
        }

        this.isLoading = true;
        try {
            const dataToSave = {
                ...this.submissionData,
                submissionId:       this.submissionRecordId,
                accountManagerId:   this.selectedAccountManagerId, // this might be null now, which is fine
                mergedAttachmentId: this.isCombineEnabled ? this.mergedPdfAttachmentId : null,
                isCombineEnabled:   this.isCombineEnabled,
                individualDocIds:   this.individualDocIds,
                skipAutoEmail:      skipEmail
            };

            const resultId = await saveSubmission({
                submissionDataJSON: JSON.stringify(dataToSave)
            });

            if (emailDetails) {
                let statusToSet = 'Submitted to Account manager';
                if (this.currentSubmitAction === 'submitToAM') {
                    if (this.currentApprovalStatus === 'Needs Resubmit') {
                        statusToSet = 'Resubmitted to Account Manager';
                    } else {
                        statusToSet = 'Submitted to Account manager';
                    }
                } else if (this.currentSubmitAction === 'submitToAMApproval') {
                    if (this.currentApprovalStatus === 'Needs Resubmit') {
                        statusToSet = 'Resubmitted to Account Manager';
                    } else {
                        statusToSet = 'Pending AM Approval';
                    }
                } else if (this.currentSubmitAction === 'submitToClientRecruiter') {
                    statusToSet = 'Submitted to Client Recruiter';
                }
                
                await sendEmailAndUpdateStatus({
                    recordId: resultId,
                    status: statusToSet,
                    comments: emailDetails.comments || '',
                    toAddress: emailDetails.toAddress || '',
                    ccAddress: emailDetails.ccAddress || '',
                    bccAddress: emailDetails.bccAddress || '',
                    subject: emailDetails.subject || '',
                    body: emailDetails.body || ''
                });
            }

            this.showToast('Success', 'Candidate submitted successfully!', 'success');

            // Fire standard lightning navigation event BEFORE unmounting
            this[NavigationMixin.Navigate]({
                type: 'standard__recordPage',
                attributes: {
                    recordId: resultId,
                    actionName: 'view'
                }
            });

            setTimeout(() => {
                // Notify parent LWC components (e.g. rspLayout, candidateSubmissionReview)
                this.dispatchEvent(new CustomEvent('success', {
                    detail: { resultId: resultId },
                    cancelable: true
                }));
            }, 750); // increased timeout to allow navigation to trigger before unmounting

        } catch (err) {
            this.showToast('Error', `Submission failed: ${this.getErrorMessage(err)}`, 'error');
            throw err; // throw to be caught by the modal handler
        } finally {
            this.isLoading = false;
        }
    }

    // ─── Utilities ───────────────────────────────────────────────────────────

    showToast(title, message, variant) {
        // Try standard first (works in regular Lightning)
        try {
            if (title !== 'Existing Submission Found') return;
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
        } catch(e) {}
    }

    getErrorMessage(error) {
        if (Array.isArray(error?.body))              return error.body.map((e) => e.message).join(', ');
        if (typeof error?.body?.message === 'string') return error.body.message;
        if (typeof error?.message === 'string')       return error.message;
        return 'Unknown error';
    }
}