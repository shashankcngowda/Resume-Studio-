import { inlinePreviewUrl } from 'c/rspFilePreview';
import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { loadScript } from 'lightning/platformResourceLoader';
import PDFLib from '@salesforce/resourceUrl/pdflib';

import getCredentials from '@salesforce/apex/CandidateCredentialController.getCredentials';
import getCredentialAttachments from '@salesforce/apex/CandidateCredentialController.getCredentialAttachments';
import generateCombinedCredentialPdf from '@salesforce/apex/CandidateCredentialController.generateCombinedCredentialPdf';
import getDocumentBase64Map from '@salesforce/apex/CandidateSubmissionController.getDocumentBase64Map';
import uploadFile from '@salesforce/apex/CandidateSubmissionController.uploadFile';
import createInlinePreviewAttachment from '@salesforce/apex/CandidateSubmissionController.createInlinePreviewAttachment';

const selectionCache = {};

export default class CandidateSubmissionStageCredentials extends LightningElement {
    @api stageKey = 'Credentials';
    _candidateId;
    _jobApplicantId;
    _selectedDocumentId = null;

    @track candidateCredentialRecords = [];
    @track isLoadingCredentials = false;
    @track isStageFilesCollapsed = false;

    @track credentialAttachments = [];
    
    // Core selection state
    @track selectedCredentialIds = [];
    @track selectedAttachmentIds = [];

    // Preview state
    @track previewDocTitle = '';
    @track previewUrlState = null;
    @track isPreviewLoading = false;
    @track previewCredentialId = null;

    // Merging State
    @track isMergingPdfs = false;
    @track mergePdfError = null;

    _isConnected = false;
    previewAttachmentByDoc = {};
    
    pdfLibInitialized = false;
    autoMergeDebounceId = null;
    pendingAutoMerge = false;
    lastAutoMergeSignature = null;
    autoMergeRetryCount = 0;

    @api
    get candidateId() { return this._candidateId; }
    set candidateId(value) {
        this._candidateId = value;
        if (this._isConnected) this.loadCredentials();
    }

    @api
    get jobApplicantId() { return this._jobApplicantId; }
    set jobApplicantId(value) { this._jobApplicantId = value; }

    // Draft persistence: Candidate_Submission__c record ID for storing generated files
    _submissionRecordId;
    @api
    get submissionRecordId() { return this._submissionRecordId; }
    set submissionRecordId(value) { this._submissionRecordId = value; }

    @api
    get selectedDocumentId() { return this._selectedDocumentId; }
    set selectedDocumentId(value) {
        this._selectedDocumentId = value || null;
        if (this._selectedDocumentId && !this.previewUrlState) {
            this.isPreviewLoading = true;
            this.resolvePreviewUrl(this._selectedDocumentId).then(url => {
                this.previewUrlState = url;
                this.previewDocTitle = 'Merged Credentials Preview';
                this.isPreviewLoading = false;
            }).catch(() => {
                this.isPreviewLoading = false;
            });
        } else if (!this._selectedDocumentId) {
            this.handleClosePreview();
        }
    }

    @api
    get excludedDocumentIds() { return []; }
    set excludedDocumentIds(value) {}

    connectedCallback() {
        this._isConnected = true;
        if (this._candidateId && selectionCache[this._candidateId]) {
            this.selectedCredentialIds = [...(selectionCache[this._candidateId].credentials || [])];
            this.selectedAttachmentIds = [...(selectionCache[this._candidateId].attachments || [])];
            this.lastAutoMergeSignature = selectionCache[this._candidateId].lastSignature || null;
        }
        this.loadCredentials();
    }
    
    renderedCallback() {
        if (!this.pdfLibInitialized) {
            this.pdfLibInitialized = true;
            loadScript(this, PDFLib).catch(() => {
                this.showToast('Error', 'Failed to load PDF library.', 'error');
            });
        }
    }
    
    disconnectedCallback() {
        if (this.autoMergeDebounceId) clearTimeout(this.autoMergeDebounceId);
    }

    @api
    refreshDocuments() {
        return this.loadCredentials();
    }

    get hasCredentialRecords() {
        return this.candidateCredentialRecords && this.candidateCredentialRecords.length > 0;
    }

    get hasSelectedCredential() {
        return this.selectedCredentialIds.length > 0;
    }

    get selectedCountLabel() {
        const count = this.selectedCredentialIds.length + this.selectedAttachmentIds.length;
        return count > 0 ? `${count} Selected` : '';
    }

    get twoColClass() {
        let cls = 'cs-two-col';
        if (this.isPreviewOpen) cls += ' cs-two-col--preview';
        if (this.isStageFilesCollapsed) cls += ' cs-two-col--expanded';
        return cls;
    }

    get rightColClass() {
        return this.isPreviewOpen ? 'cs-right-col cs-right-col--preview' : 'cs-right-col';
    }

    get stageFilesCollapseButtonIcon() {
        return this.isStageFilesCollapsed ? 'utility:contract_alt' : 'utility:expand_alt';
    }

    get stageFilesCollapseButtonTitle() {
        return this.isStageFilesCollapsed ? 'Restore Split View' : 'Maximize Preview Panel';
    }

    get isPreviewOpen() {
        return !!this.previewUrlState || this.isPreviewLoading || this.isMergingPdfs || this.mergePdfError;
    }

    get previewUrl() {
        return this.previewUrlState || '';
    }

    async loadCredentials() {
        if (!this._candidateId) {
            this.candidateCredentialRecords = [];
            this.credentialAttachments = [];
            this.hasAttachments = false;
            return;
        }

        this.isLoadingCredentials = true;
        try {
            const records = await getCredentials({ contactId: this._candidateId });
            this.candidateCredentialRecords = (records || []).map(r => this.enrichCredential(r));
            this.syncSelectionUI();

            // If we have a merged doc (from navigate-back) but no credentials are selected
            // (cache lost after page refresh/deploy), auto-select all credentials
            if (this._selectedDocumentId && this.selectedCredentialIds.length === 0 && this.candidateCredentialRecords.length > 0) {
                this.selectedCredentialIds = this.candidateCredentialRecords.map(r => r.Id);
                this.syncSelectionUI();
            }
            
            // Re-fetch attachments for these credentials implicitly 
            const credIds = this.candidateCredentialRecords.map(r => r.Id);
            this.loadAttachments(credIds);
        } catch (error) {
            this.showToast('Error', `Failed to load credentials. ${this.getErrorMessage(error)}`, 'error');
            this.candidateCredentialRecords = [];
        } finally {
            this.isLoadingCredentials = false;
        }
    }
    
    async loadAttachments(credIds) {
        if(!credIds || credIds.length === 0) {
            this.credentialAttachments = [];
            this.syncSelectionUI();
            return;
        }
        try {
            const atts = await getCredentialAttachments({ credentialIds: credIds });
            let processedAtts = (atts || []).map(a => {
                return {
                    ...a,
                    displayName: a.title,
                    sizeLabel: Math.round(a.contentSize / 1024) + ' KB',
                    isSelected: this.selectedAttachmentIds.includes(a.contentDocumentId),
                    rowClass: this.selectedAttachmentIds.includes(a.contentDocumentId) ? 'cs-file-card cs-file-card--selected' : 'cs-file-card'
                };
            });
            this.credentialAttachments = processedAtts;
            this.syncSelectionUI();
        } catch (error) {
            console.error('Error loading attachments for credentials', error);
        }
    }

    enrichCredential(r) {
        let statusBadgeClass = 'cs-cred-badge';
        const status = (r.Status__c || '').toLowerCase();
        if (status === 'active' || status === 'verified') statusBadgeClass += ' cs-cred-badge--green';
        else if (status === 'expired') statusBadgeClass += ' cs-cred-badge--red';
        else if (status === 'pending') statusBadgeClass += ' cs-cred-badge--amber';
        else statusBadgeClass += ' cs-cred-badge--gray';

        const isSelected = this.selectedCredentialIds.includes(r.Id);
        return {
            ...r,
            displayName: r.Credential_Name__c || 'Unnamed Credential',
            issuedByLabel: r.Issued_By__c || 'Unknown Issuer',
            expirationDateLabel: this.formatDateLabel(r.Expiration_Date__c),
            statusLabel: r.Status__c || 'Unknown',
            statusBadgeClass,
            attachments: [],
            hasAttachments: false,
            isSelected,
            circleClass: isSelected ? 'cs-circle-check cs-circle-check--selected' : 'cs-circle-check',
            rowClass: isSelected ? 'cs-file-card cs-file-card--selected' : 'cs-file-card'
        };
    }

    syncSelectionUI() {
        this.credentialAttachments = this.credentialAttachments.map(a => {
            const isSelected = this.selectedAttachmentIds.includes(a.contentDocumentId);
            return {
                ...a,
                isSelected,
                circleClass: isSelected ? 'cs-circle-check cs-circle-check--selected' : 'cs-circle-check',
                rowClass: isSelected ? 'cs-file-row cs-file-row--selected' : 'cs-file-row'
            };
        });

        // Group the updated attachments by credential ID
        const attByCred = {};
        this.credentialAttachments.forEach(a => {
            if (!attByCred[a.linkedEntityId]) attByCred[a.linkedEntityId] = [];
            attByCred[a.linkedEntityId].push(a);
        });

        this.candidateCredentialRecords = this.candidateCredentialRecords.map(r => {
            const isSelected = this.selectedCredentialIds.includes(r.Id);
            const myAtts = attByCred[r.Id] || [];
            return {
                ...r,
                attachments: myAtts,
                hasAttachments: myAtts.length > 0,
                isSelected,
                circleClass: isSelected ? 'cs-circle-check cs-circle-check--selected' : 'cs-circle-check',
                rowClass: isSelected ? 'cs-file-card cs-file-card--selected' : 'cs-file-card'
            };
        });

        if (this._candidateId) {
            selectionCache[this._candidateId] = {
                credentials: [...this.selectedCredentialIds],
                attachments: [...this.selectedAttachmentIds],
                lastSignature: this.lastAutoMergeSignature
            };
        }
    }

    handleStopPropagation(event) {
        event.stopPropagation();
    }

    formatDateLabel(value) {
        if (!value) return 'N/A';
        try {
            const dt = new Date(value);
            if (Number.isNaN(dt.getTime())) return 'N/A';
            return dt.toLocaleDateString('en-US', { month: '2-digit', day: '2-digit', year: 'numeric' });
        } catch (e) {
            return 'N/A';
        }
    }

    toggleStageFilesPanel() {
        this.isStageFilesCollapsed = !this.isStageFilesCollapsed;
    }

    getStandardPreviewURL(docId) {
        return inlinePreviewUrl(docId, '#view=FitH');
    }

    async resolvePreviewUrl(docId) {
        if (!docId) return null;
        if (docId.substring(0, 3) === '00P') return this.getStandardPreviewURL(docId);
        if (this.previewAttachmentByDoc[docId]) return this.getStandardPreviewURL(this.previewAttachmentByDoc[docId]);

        try {
            const attachmentId = await createInlinePreviewAttachment({
                sourceDocId: docId,
                recordId: this._submissionRecordId || this._candidateId // Draft persistence
            });
            if (attachmentId) {
                this.previewAttachmentByDoc = { ...this.previewAttachmentByDoc, [docId]: attachmentId };
                return this.getStandardPreviewURL(attachmentId);
            }
        } catch (e) {
            console.error('Failed to create preview attachment', e);
        }
        return this.getStandardPreviewURL(docId);
    }

    async handleRowClick(event) {
        const tag = event.target && event.target.tagName ? event.target.tagName.toLowerCase() : '';
        if (tag === 'input' || tag === 'lightning-input') return;

        this.handleSelectRecord(event);
    }
    
    async handleAttachmentRowClick(event) {
        const tag = event.target && event.target.tagName ? event.target.tagName.toLowerCase() : '';
        if (tag === 'input' || tag === 'lightning-input') return;

        this.handleSelectAttachment(event);
    }

    handleSelectionControlClick(event) {
        event.stopPropagation();
    }

    handleSelectRecord(event) {
        event.stopPropagation();
        const credId = event.currentTarget?.dataset?.id;
        if (!credId) return;

        const isCurrentlySelected = this.selectedCredentialIds.includes(credId);

        if (!isCurrentlySelected) {
            this.selectedCredentialIds = [...this.selectedCredentialIds, credId];
        } else {
            this.selectedCredentialIds = this.selectedCredentialIds.filter(id => id !== credId);
        }

        this.syncSelectionUI();
        this.queueAutoMerge(true);
    }
    
    handleSelectAttachment(event) {
        event.stopPropagation();
        const docId = event.currentTarget?.dataset?.id;
        if (!docId) return;

        const isCurrentlySelected = this.selectedAttachmentIds.includes(docId);

        if (!isCurrentlySelected) {
            this.selectedAttachmentIds = [...this.selectedAttachmentIds, docId];
        } else {
            this.selectedAttachmentIds = this.selectedAttachmentIds.filter(id => id !== docId);
        }

        this.syncSelectionUI();
        this.queueAutoMerge(true);
    }

    handleClosePreview() {
        this.previewCredentialId = null;
        this.previewDocTitle = '';
        this.previewUrlState = null;
        this.isPreviewLoading = false;
        this.mergePdfError = null;
    }
    
    // ----------- AUTO MERGE LOGIC --------------

    getMergeSignature() {
        const credString = [...this.selectedCredentialIds].sort().join(',');
        const attString = [...this.selectedAttachmentIds].sort().join(',');
        return credString + '|' + attString;
    }
    
    queueAutoMerge(force = false) {
        const signature = this.getMergeSignature();
        if (signature === '|') {
            this.mergePdfError = null;
            this.previewUrlState = null;
            this.lastAutoMergeSignature = null;
            this._selectedDocumentId = null;
            this.notifySelectionChange();
            return;
        }
        
        if (!force && this.lastAutoMergeSignature === signature && this.previewUrlState) return;
        if (this.isMergingPdfs) {
            this.pendingAutoMerge = true;
            return;
        }
        
        if (this.autoMergeDebounceId) clearTimeout(this.autoMergeDebounceId);
        this.autoMergeDebounceId = setTimeout(() => {
            this.autoMergeDebounceId = null;
            this.runAutoMerge(signature);
        }, 300);
    }
    
    async runAutoMerge(expectedSignature) {
        const currentSignature = this.getMergeSignature();
        if (!currentSignature || expectedSignature !== currentSignature) {
            this.queueAutoMerge();
            return;
        }
        await this.handleGenerateMergedPdf();
        if (this.previewUrlState) {
            this.lastAutoMergeSignature = currentSignature;
            this.autoMergeRetryCount = 0;
        } else if (this.mergePdfError && this.autoMergeRetryCount < 5) {
            this.autoMergeRetryCount += 1;
            this.queueAutoMerge(true);
        }
        if (this.pendingAutoMerge) {
            this.pendingAutoMerge = false;
            this.queueAutoMerge();
        }
    }
    
    async handleGenerateMergedPdf() {
        if (this.selectedCredentialIds.length === 0 && this.selectedAttachmentIds.length === 0) {
            return;
        }

        this.isMergingPdfs = true;
        this.isPreviewLoading = true;
        this.mergePdfError = null;
        this.previewUrlState = null;
        this.previewDocTitle = 'Generating Merged Selection...';

        try {
            // OPTIMIZATION: If NO attachments are selected, just use the server-side generated PDF
            if (this.selectedAttachmentIds.length === 0 && this.selectedCredentialIds.length > 0) {
                const generatedResult = await generateCombinedCredentialPdf({ 
                    credentialIds: this.selectedCredentialIds, 
                    contactId: this._candidateId,
                    submissionId: this._submissionRecordId || null
                });

                if (!generatedResult || !generatedResult.contentDocumentId) {
                    throw new Error('Failed to generate credential summary.');
                }

                this._selectedDocumentId = generatedResult.contentDocumentId;
                this.previewUrlState = await this.resolvePreviewUrl(this._selectedDocumentId);
                this.previewDocTitle = 'Credentials Preview';
                this.lastAutoMergeSignature = this.getMergeSignature();
                this.notifySelectionChange();
                return;
            }

            if (!window.PDFLib && !globalThis.PDFLib) throw new Error('PDF library is loaded slowly. Please wait.');

            const { PDFDocument } = (window.PDFLib || globalThis.PDFLib);
            const finalPdf = await PDFDocument.create();
            let pageCount = 0;
            const docIdsToMerge = [];
            
            // 1. Generate Combined Credentials Base PDF
            if (this.selectedCredentialIds.length > 0) {
                const generatedResult = await generateCombinedCredentialPdf({ 
                    credentialIds: this.selectedCredentialIds, 
                    contactId: this._candidateId,
                    submissionId: this._submissionRecordId || null
                });
                docIdsToMerge.push(generatedResult.contentDocumentId);
            }
            
            // 2. Queue selected native attachments
            if (this.selectedAttachmentIds.length > 0) {
                docIdsToMerge.push(...this.selectedAttachmentIds);
            }
            
            // 3. Fetch Base64 data for all documents
            const base64Map = await getDocumentBase64Map({ docIds: docIdsToMerge });
            if (!base64Map || Object.keys(base64Map).length === 0) throw new Error('Could not fetch documents for merging.');

            // 4. Merge them in sequence
            for (const docId of docIdsToMerge) {
                const b64 = base64Map[docId];
                if (!b64) continue;
                // PDFLib conversion
                const pdfBytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
                const sourcePdf = await PDFDocument.load(pdfBytes, { ignoreEncryption: true });
                const copiedPages = await finalPdf.copyPages(sourcePdf, sourcePdf.getPageIndices());
                copiedPages.forEach((p) => finalPdf.addPage(p));
                pageCount += copiedPages.length;
            }

            if (pageCount === 0) throw new Error('No valid PDF content generated.');

            // 5. Output and Upload Final Merged File
            const mergedBase64 = await finalPdf.saveAsBase64({ dataUri: false });
            const fileName = 'Credentials.pdf';
            const mergedAttachmentId = await uploadFile({
                base64Data: mergedBase64,
                filename: fileName,
                contentType: 'application/pdf',
                recordId: this._submissionRecordId || this._candidateId // Draft persistence: upload to submission
            });

            if (!mergedAttachmentId) throw new Error('Could not save the final merged document.');

            // 6. Provide output
            this._selectedDocumentId = mergedAttachmentId;
            this.previewUrlState = await this.resolvePreviewUrl(mergedAttachmentId);
            this.previewDocTitle = 'Merged Credentials Preview';
            this.lastAutoMergeSignature = this.getMergeSignature();
            
            this.notifySelectionChange();
        } catch (error) {
            this.mergePdfError = this.getErrorMessage(error);
            this.previewDocTitle = 'Merge Failed';
            this.showToast('Merge Error', `Failed to combine selected files: ${this.mergePdfError}`, 'error');
        } finally {
            this.isMergingPdfs = false;
            this.isPreviewLoading = false;
        }
    }

    notifySelectionChange() {
        this.dispatchEvent(new CustomEvent('selectionchange', {
            detail: {
                stageKey: this.stageKey,
                selectedDocumentId: this._selectedDocumentId
            }
        }));
    }

    showToast(title, message, variant) {
        if (title !== 'Existing Submission Found') return;
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    getErrorMessage(error) {
        if (Array.isArray(error?.body)) return error.body.map(e => e.message).join(', ');
        if (typeof error?.body?.message === 'string') return error.body.message;
        if (typeof error?.message === 'string') return error.message;
        return 'Unknown error';
    }

    @api
    async validateAndSave() {
        if (this.isMergingPdfs || this.pendingAutoMerge || this.autoMergeDebounceId) {
            this.showToast('Processing', 'Please wait while we finish preparing your documents...', 'info');
            while (this.isMergingPdfs || this.pendingAutoMerge || this.autoMergeDebounceId) {
                await new Promise(resolve => setTimeout(resolve, 200));
            }
        }
        return true;
    }
}