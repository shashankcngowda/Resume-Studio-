import { inlinePreviewUrl } from 'c/rspFilePreview';
import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getConfidentialFields from '@salesforce/apex/CandidateSubmissionController.getConfidentialFields';
import saveConfidentialInfo from '@salesforce/apex/CandidateSubmissionController.saveConfidentialInfo';
import generateConfidentialInfoPdf from '@salesforce/apex/CandidateSubmissionController.generateConfidentialInfoPdf';
import createInlinePreviewAttachment from '@salesforce/apex/CandidateSubmissionController.createInlinePreviewAttachment';
import unlinkSubmissionFile from '@salesforce/apex/CandidateSubmissionController.unlinkSubmissionFile';

export default class CandidateSubmissionConfidential extends LightningElement {
    @api candidateId;
    @api submissionId;
    @api isReadOnly = false;
    @api stageName;

    get formTitle() {
        return this.stageName ? `${this.stageName} Form` : 'Confidential Info Form';
    }

    get previewTitle() {
        return this.stageName ? `${this.stageName} Preview` : 'Confidential Info Preview';
    }
    
    _documentId = null;
    @api
    get documentId() {
        return this._documentId;
    }
    set documentId(value) {
        const changed = value !== this._documentId;
        this._documentId = value;
        // When parent passes an existing documentId on re-mount, auto-load the preview
        if (changed && value && this._isConnected) {
            this.loadPreviewFromDocumentId(value);
        }
    }
    
    _stageKey = '';
    @api
    get stageKey() {
        return this._stageKey;
    }
    set stageKey(value) {
        const changed = value !== this._stageKey;
        this._stageKey = value;
        if (changed && this._isConnected) {
            // Reset state for the new stage
            this.previewPdfUrl = '';
            this.previewError = '';
            this.fields = [];
            // Reset our local documentId — parent will re-pass the correct one for this stage
            this._documentId = null;
            this.loadFields();
        }
    }

    _isConnected = false;

    @track fields = [];
    @track isLoading = true;
    @track isGenerating = false;
    @track previewPdfUrl = '';
    @track previewError = '';
    
    isStageFilesPanelExpanded = true;

    get rightPanelClass() {
        return this.isStageFilesPanelExpanded 
            ? 'cs-stage-right cs-stage-right-expanded' 
            : 'cs-stage-right cs-stage-right-collapsed';
    }

    get stageFilesCollapseButtonIcon() {
        return this.isStageFilesPanelExpanded ? 'utility:chevronright' : 'utility:chevronleft';
    }

    get stageFilesCollapseButtonTitle() {
        return this.isStageFilesPanelExpanded ? 'Collapse Preview Panel' : 'Expand Preview Panel';
    }

    connectedCallback() {
        this._isConnected = true;
        this.loadFields();
        // If the parent already supplied a documentId (navigating back to this stage), load its preview
        if (this._documentId) {
            this.loadPreviewFromDocumentId(this._documentId);
        }
    }

    async loadFields() {
        if (!this.candidateId) return;
        this.isLoading = true;
        try {
            const data = await getConfidentialFields({ candidateId: this.candidateId, stageKey: this._stageKey || null });
            this.fields = data.map(f => {
                const type = f.type ? f.type.toLowerCase() : 'text';
                let val = f.value != null ? f.value : '';
                
                if (type === 'multipicklist') {
                    if (typeof val === 'string' && val.length > 0) {
                        val = val.split(';');
                    } else if (!Array.isArray(val)) {
                        val = [];
                    }
                } else if (type === 'checkbox') {
                    val = (val === true || val === 'true');
                } else {
                    val = String(val);
                }

                return {
                    apiName: f.apiName,
                    label: f.label,
                    type: f.type || 'text',
                    isTextArea: type === 'textarea',
                    isPicklist: type === 'picklist',
                    isMultipicklist: type === 'multipicklist',
                    isCheckbox: type === 'checkbox',
                    picklistOptions: f.picklistOptions || [],
                    value: val
                };
            });
        } catch (error) {
            console.error('Error loading fields', error);
            this.showToast('Error', 'Failed to load confidential fields.', 'error');
        } finally {
            this.isLoading = false;
        }
    }

    // Auto-load preview for an existing documentId (e.g. when navigating back to a completed stage)
    async loadPreviewFromDocumentId(docId) {
        if (!docId) return;
        // Capture stage so we can discard the result if the user navigates away mid-flight
        const capturedStageKey = this._stageKey;
        try {
            const attachmentId = await createInlinePreviewAttachment({
                sourceDocId: docId,
                recordId: this.submissionId || this.candidateId
            });
            // Abort if user navigated to a different stage while the Apex call was running
            if (this._stageKey !== capturedStageKey) return;
            if (attachmentId) {
                this.previewPdfUrl = inlinePreviewUrl(attachmentId);
            }
        } catch (err) {
            // If stage didn't change, the doc is genuinely bad — clear it from the parent
            if (this._stageKey === capturedStageKey) {
                console.error('[ConfidentialInfo] Failed to reload preview from documentId', err);
                // Notify parent to clear the stale documentId so it isn't re-used on next visit
                this.dispatchEvent(new CustomEvent('selectionchange', {
                    detail: { selectedDocumentId: null, stageKey: capturedStageKey }
                }));
                this._documentId = null;
            }
        }
    }

    handleChange(event) {
        const name = event.target.name;
        let value = event.target.value;
        
        if (event.target.type === 'checkbox') {
            value = event.target.checked;
        } else if (event.target.nodeName === 'LIGHTNING-DUAL-LISTBOX' || (event.detail && Array.isArray(event.detail.value))) {
            value = event.detail.value;
        }
        
        const idx = this.fields.findIndex(f => f.apiName === name);
        if (idx >= 0) {
            // Replace the whole object so @track picks up the mutation
            this.fields = [
                ...this.fields.slice(0, idx),
                { ...this.fields[idx], value: value },
                ...this.fields.slice(idx + 1)
            ];
        }
    }

    toggleStageFilesPanel() {
        this.isStageFilesPanelExpanded = !this.isStageFilesPanelExpanded;
    }

    @api saveButtonLabel;

    get computedSaveButtonLabel() {
        return this.isGenerating ? 'Generating...' : (this.saveButtonLabel || 'Save');
    }

    get hasData() {
        return this.fields && this.fields.some(f => f.value && String(f.value).trim() !== '');
    }

    get hasDocument() {
        return !!this._documentId;
    }

    async handleRemove() {
        if (!this._documentId) return;
        this.isGenerating = true;
        try {
            if (this.submissionId) {
                await unlinkSubmissionFile({ documentId: this._documentId, submissionId: this.submissionId });
            }
            this._documentId = null;
            this.previewPdfUrl = '';
            this.previewError = '';
            
            this.dispatchEvent(new CustomEvent('selectionchange', {
                detail: {
                    selectedDocumentId: null,
                    stageKey: this._stageKey
                }
            }));
            
            this.showToast('Success', 'Document removed successfully.', 'success');
        } catch (error) {
            console.error('Failed to remove document', error);
            this.showToast('Error', 'Failed to remove document.', 'error');
        } finally {
            this.isGenerating = false;
        }
    }

    async handlePreview() {
        // Capture the current stage so we can abort if the user navigates away before async calls finish
        const capturedStageKey = this._stageKey;
        this.isGenerating = true;
        this.previewError = null;
        
        const fieldValues = {};
        this.fields.forEach(f => {
            if (f.isMultipicklist && Array.isArray(f.value)) {
                fieldValues[f.apiName] = f.value.join(';');
            } else {
                fieldValues[f.apiName] = f.value != null ? f.value : '';
            }
        });

        try {
            await saveConfidentialInfo({ 
                candidateId: this.candidateId, 
                fieldValues 
            });

            // Abort if user navigated to a different stage during the save
            if (this._stageKey !== capturedStageKey) return;
            
            const doc = await generateConfidentialInfoPdf({ 
                candidateId: this.candidateId, 
                submissionId: this.submissionId || null,
                stageKey: capturedStageKey || null,
                oldDocId: this._documentId || null
            });

            // Abort if user navigated to a different stage during PDF generation
            if (this._stageKey !== capturedStageKey) return;
            
            if (doc && doc.contentDocumentId) {
                try {
                    const attachmentId = await createInlinePreviewAttachment({
                        sourceDocId: doc.contentDocumentId,
                        recordId: this.submissionId
                    });

                    // Final guard: only update UI if still on the same stage
                    if (this._stageKey !== capturedStageKey) return;
                    
                    if (attachmentId) {
                        this.previewPdfUrl = inlinePreviewUrl(attachmentId);
                    } else {
                        this.previewPdfUrl = '/sfc/servlet.shepherd/document/download/' + doc.contentDocumentId + '#view=FitH';
                    }
                } catch (err) {
                    if (this._stageKey !== capturedStageKey) return;
                    console.error('Failed to create inline preview attachment', err);
                    this.previewPdfUrl = '/sfc/servlet.shepherd/document/download/' + doc.contentDocumentId + '#view=FitH';
                }
            }

            this._documentId = doc.contentDocumentId;
            // Notify parent so it stores documentId for this stage (enables preview reload on re-navigation)
            this.dispatchEvent(new CustomEvent('selectionchange', {
                detail: {
                    selectedDocumentId: doc.contentDocumentId,
                    stageKey: capturedStageKey
                }
            }));
            this.showToast('Success', 'Preview generated successfully.', 'success');
        } catch (error) {
            if (this._stageKey !== capturedStageKey) return; // Stale result, ignore
            const msg = error?.body?.message || error?.message || 'Unknown error';
            console.error('[ConfidentialInfo] Preview error:', msg, error);
            this.previewError = msg;
        } finally {
            if (this._stageKey === capturedStageKey) {
                this.isGenerating = false;
            }
        }
    }

    @api
    async validateAndSave() {
        const allValid = [...this.template.querySelectorAll('lightning-input, lightning-textarea')]
            .reduce((validSoFar, inputCmp) => {
                inputCmp.reportValidity();
                return validSoFar && inputCmp.checkValidity();
            }, true);

        if (!allValid) {
            throw new Error('Please fix the errors in the Confidential Info form.');
        }

        const fieldValues = {};
        this.fields.forEach(f => {
            if (f.isMultipicklist && Array.isArray(f.value)) {
                fieldValues[f.apiName] = f.value.join(';');
            } else {
                fieldValues[f.apiName] = f.value;
            }
        });

        await saveConfidentialInfo({ 
            candidateId: this.candidateId, 
            fieldValues 
        });

        // We explicitly DO NOT automatically generate the document here anymore.
        // Document generation and dispatching selectionchange now only happens 
        // when the user explicitly clicks the "Save" button in handlePreview().

        return {
            fieldApiName: 'Confidential_Info_Doc_Id__c',
            value: this._documentId
        };
    }

    showToast(title, message, variant) {
        this.dispatchEvent(
            new ShowToastEvent({
                title,
                message,
                variant
            })
        );
    }
}