import { inlinePreviewUrl } from 'c/rspFilePreview';
import { LightningElement, api, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

import getCandidateDocuments from '@salesforce/apex/CandidateSubmissionController.getCandidateDocuments';
import uploadAndLinkFile from '@salesforce/apex/CandidateSubmissionController.uploadAndLinkFile';
import uploadToSubmissionOnly from '@salesforce/apex/CandidateSubmissionController.uploadToSubmissionOnly';
import linkExistingFileToSubmission from '@salesforce/apex/CandidateSubmissionController.linkExistingFileToSubmission';
import unlinkSubmissionFile from '@salesforce/apex/CandidateSubmissionController.unlinkSubmissionFile';
import createInlinePreviewAttachment from '@salesforce/apex/CandidateSubmissionController.createInlinePreviewAttachment';
import getLicenseQuestions from '@salesforce/apex/CandidateSubmissionController.getLicenseQuestions';
import { loadScript } from 'lightning/platformResourceLoader';
import pdflib from '@salesforce/resourceUrl/pdflib';


const LABELS = {
    BLS_Card: 'BLS Card',
    ACLS_Card: 'ACLS Card',
    Skills_Checklist: 'Skills Checklist'
};

export default class CandidateSubmissionStageFileRequirement extends LightningElement {
    _stageKey;
    @api
    get stageKey() {
        return this._stageKey;
    }
    set stageKey(value) {
        if (value !== this._stageKey) {
            this._stageKey = value;
            // Clear ALL state on stage change — no bleed-over from previous stage
            this.previewDocId = null;
            this.previewUrlState = null;
            this.isPreviewLoading = false;
            this._selectedDocumentId = null;
            this._selectedSourceDocId = null;
        }
    }

    _submissionRecordId;
    @api
    get submissionRecordId() { return this._submissionRecordId; }
    set submissionRecordId(value) {
        const changed = value !== this._submissionRecordId;
        this._submissionRecordId = value;
        if (changed && this._isConnected) {
            this.loadDocuments();
        }
    }

    _questionnaireState;
    @api
    get questionnaireState() {
        return this._questionnaireState;
    }
    set questionnaireState(value) {
        this._questionnaireState = value;
        if (value) {
            this.licenseOption = value.licenseOption || '';
            this.appliedDate = value.appliedDate || '';
            this.boardDate = value.boardDate || '';
            this.generatedDocId = value.generatedDocId || null;
        } else {
            this.licenseOption = '';
            this.appliedDate = '';
            this.boardDate = '';
            this.generatedDocId = null;
        }
    }

    _candidateId;
    _jobApplicantId;
    _isConnected = false;

    _selectedDocumentId;
    _excludedDocumentIds = [];

    @track candidateDocuments = [];
    @track isUploading = false;
    @track isStageFilesCollapsed = false;
    @track isExistingFilesOpen = false; // collapsed by default

    @track previewDocId = null;
    @track previewDocTitle = '';
    @track previewUrlState = null;
    @track isPreviewLoading = false;
    @track previewFileExtension = null; // track file extension for preview type detection

    previewAttachmentByDoc = {};
    _selectedSourceDocId = null; // original file ID used for UI highlight

    @track licenseOption = '';
    @track appliedDate = '';
    @track boardDate = '';
    @track questionnaireError = '';


    get isProfessionalLicenseVerification() {
        return this.stageKey === 'Professional_License_Verification';
    }

    /**
     * Controls whether the file preview panel (iframe) is shown.
     * For Professional License Verification:
     *   - If the user uploaded a real file → show it (previewDocId !== generatedDocId)
     *   - If only the questionnaire checkbox was selected (generated PDF only) → hide it;
     *     the "License Status Summary" card is enough feedback.
     * For all other stages: always show the preview panel normally.
     */
    get showFilePreviewPanel() {
        if (!this.isProfessionalLicenseVerification) return true;
        // Hide if the only thing "selected" is the auto-generated questionnaire PDF
        if (this.previewDocId && this.previewDocId === this.generatedDocId) {
            return false;
        }
        return true;
    }


    // ─── License Questions (wire-driven from Custom Metadata) ─────────────────

    _licenseQuestions = [];

    @wire(getLicenseQuestions)
    wiredLicenseQuestions({ data, error }) {
        if (data) {
            this._licenseQuestions = data;
        }
        if (error) {
            console.error('[LicenseQuestions] Failed to load from Custom Metadata:', error);
        }
    }

    /**
     * Returns the currently-selected CMT record, used to drive
     * date-picker visibility and no-upload-required behaviour.
     */
    get _selectedQuestion() {
        if (!this.licenseOption || !this._licenseQuestions) return null;
        return this._licenseQuestions.find(
            q => q.optionValue === this.licenseOption
        ) || null;
    }

    get showAppliedDate() {
        return !!(this._selectedQuestion && this._selectedQuestion.requiresAppliedDate);
    }

    get showBoardDate() {
        return !!(this._selectedQuestion && this._selectedQuestion.requiresBoardDate);
    }

    get showQuestionnairePreview() {
        return this.isProfessionalLicenseVerification && !!this.licenseOption;
    }

    get questionnairePreviewLines() {
        const lines = [
            { label: 'License Status', value: this.licenseOption }
        ];
        if (this.showAppliedDate && this.appliedDate) {
            lines.push({ label: 'Date Applied', value: this.appliedDate });
        }
        if (this.showBoardDate && this.boardDate) {
            lines.push({ label: 'Board/Jurisprudence Date', value: this.boardDate });
        }
        return lines;
    }

    get licenseOptions() {
        if (!this._licenseQuestions || this._licenseQuestions.length === 0) {
            // Fallback: empty list while CMT is loading (wire is async)
            return [];
        }
        return this._licenseQuestions.map(q => ({
            label: q.questionLabel,
            value: q.optionValue
        }));
    }

    handleLicenseOptionChange(event) {
        this.licenseOption = event.detail.value;
        if (!this.showAppliedDate) this.appliedDate = '';
        if (!this.showBoardDate) this.boardDate = '';
        this.questionnaireError = '';

        // If the current preview is the previously-generated questionnaire PDF,
        // close it — it is now stale and no longer matches the new selection.
        // A fresh PDF will be generated when the user clicks Next Stage.
        if (this.previewDocId && this.previewDocId === this.generatedDocId) {
            this.handleClosePreview();
        }
    }

    handleAppliedDateChange(event) {
        this.appliedDate = event.target.value;
        this.questionnaireError = '';
    }

    handleBoardDateChange(event) {
        this.boardDate = event.target.value;
        this.questionnaireError = '';
    }

    @api
    get candidateId() {
        return this._candidateId;
    }
    set candidateId(value) {
        this._candidateId = value;
        if (this._isConnected) this.loadDocuments();
    }

    @api
    get jobApplicantId() {
        return this._jobApplicantId;
    }
    set jobApplicantId(value) {
        this._jobApplicantId = value;
        if (this._isConnected) this.loadDocuments();
    }

    @api
    get selectedDocumentId() {
        return this._selectedDocumentId;
    }
    set selectedDocumentId(value) {
        // Parent might pass an array like [primaryDocId, additionalDocId]
        let primaryId = value;
        if (Array.isArray(value)) {
            primaryId = value.length > 0 ? value[0] : null;
        }

        this._selectedDocumentId = primaryId || null;
        // When parent re-sets selectedDocumentId on stage re-entry, also restore
        // _selectedSourceDocId so the highlight works if the ID matches a doc row.
        if (primaryId) {
            if (!this._selectedSourceDocId) {
                this._selectedSourceDocId = primaryId;
            }
            // Auto-restore preview if not already active
            if (!this.previewDocId) {
                this.previewDocId = primaryId;
                this.previewDocTitle = 'Selected Document';
                this.isPreviewLoading = true;
                this.resolvePreviewUrl(primaryId).then(url => {
                    this.previewUrlState = url;
                    this.isPreviewLoading = false;
                });
            }
        } else {
            this._selectedSourceDocId = null;
            this.handleClosePreview();
        }
    }

    @api
    get excludedDocumentIds() {
        return this._excludedDocumentIds;
    }
    set excludedDocumentIds(value) {
        this._excludedDocumentIds = Array.isArray(value) ? [...value] : [];
    }

    connectedCallback() {
        this._isConnected = true;
        this.loadDocuments();
        // Auto-restore preview when re-entering a stage with a previously selected file
        if (this._selectedDocumentId && !this.previewDocId) {
            this.previewDocId = this._selectedDocumentId;
            this.previewDocTitle = 'Selected Document';
            this.isPreviewLoading = true;
            this.resolvePreviewUrl(this._selectedDocumentId).then(url => {
                this.previewUrlState = url;
                this.isPreviewLoading = false;
            });
        }
    }

    @api
    refreshDocuments() {
        return this.loadDocuments();
    }

    get stageLabel() {
        return LABELS[this.stageKey] || this.stageKey;
    }

    get hasDocuments() {
        return this.currentStageDocuments.length > 0;
    }

    get documentCount() {
        return this.currentStageDocuments.length;
    }

    get hasSelectedInStage() {
        return !!this._selectedDocumentId;
    }

    get selectedCountLabel() {
        return this._selectedDocumentId ? '1 Selected' : '';
    }

    get existingFilesChevron() {
        return this.isExistingFilesOpen ? 'utility:chevrondown' : 'utility:chevronright';
    }

    get twoColClass() {
        let cls = 'cs-two-col';
        if (this.isStageFilesCollapsed) cls += ' cs-two-col--expanded';
        return cls;
    }

    get rightColClass() {
        return 'cs-right-col';
    }

    get uploadPanelClass() {
        return 'cs-upload-panel';
    }

    get stageFilesCollapseButtonIcon() {
        return this.isStageFilesCollapsed ? 'utility:expand_alt' : 'utility:collapse_all';
    }

    get stageFilesCollapseButtonTitle() {
        return this.isStageFilesCollapsed ? 'Restore Files Panel' : 'Collapse Files Panel';
    }

    get isPreviewOpen() {
        return !!this.previewDocId;
    }

    get previewUrl() {
        return this.previewUrlState || '';
    }

    get isSvgPreview() {
        return this.previewUrl.includes('rendition=SVGZ');
    }

    // Images render in <img> (scaled to fit) — an iframe shows them at natural size, cropped
    get isImagePreview() {
        let ext = this.previewFileExtension;
        if (!ext) {
            // Restored previews (stage re-entry) don't set the extension — look it up from loaded docs
            const doc = (this.candidateDocuments || []).find((d) =>
                d.contentDocumentId === this.previewDocId || d.contentDocumentId === this._selectedSourceDocId);
            ext = doc?.extension;
        }
        return ['png', 'jpg', 'jpeg', 'gif'].includes((ext || '').toLowerCase());
    }

    get useImgPreview() {
        return this.isSvgPreview || this.isImagePreview;
    }

    // Extensions that browsers can render inline in an iframe
    _previewableExts = ['pdf', 'png', 'jpg', 'jpeg', 'gif', 'svg', 'svgz'];

    _isPreviewableExt(ext) {
        return this._previewableExts.indexOf((ext || '').toLowerCase()) !== -1;
    }

    get isNoPreview() {
        // True when a file is selected but its type cannot be rendered inline
        return !!this.previewFileExtension && !this._isPreviewableExt(this.previewFileExtension);
    }

    // Direct download URL shown in the fallback "Open File" button
    get previewDownloadUrl() {
        if (!this.previewDocId) return '';
        return this.previewDocId.startsWith('00P')
            ? `/servlet/servlet.FileDownload?file=${this.previewDocId}`
            : `/sfc/servlet.shepherd/document/download/${this.previewDocId}`;
    }

    get currentStageDocuments() {
        const excluded = new Set(this._excludedDocumentIds || []);
        return (this.candidateDocuments || [])
            .filter((doc) => !excluded.has(doc.contentDocumentId) || doc.contentDocumentId === this._selectedSourceDocId)
            .map((doc) => {
                // Use _selectedSourceDocId (original file ID) for highlight — _selectedDocumentId
                // is the submission copy which has a different ID.
                // Check both so re-entry from parent (which passes the 00P ID) also highlights correctly.
                const isSelected = (this._selectedSourceDocId === doc.contentDocumentId) ||
                    (this._selectedDocumentId === doc.contentDocumentId);
                const isPreviewed = this.previewDocId === doc.contentDocumentId || this.previewDocId === this._selectedDocumentId;
                const displayTitle = `${doc.title}${doc.extension ? '.' + doc.extension : ''}`;

                let formattedSize = '';
                if (doc.contentSize) {
                    const kb = doc.contentSize / 1024;
                    formattedSize = kb >= 1024 ? `${(kb / 1024).toFixed(1)} MB` : `${Math.round(kb)} KB`;
                }

                let formattedDate = '';
                if (doc.createdDate) {
                    formattedDate = new Date(doc.createdDate).toLocaleDateString('en-US', {
                        month: 'short',
                        day: 'numeric',
                        year: 'numeric'
                    });
                }

                return {
                    ...doc,
                    isSelected,
                    isPreviewed,
                    displayTitle,
                    formattedSize,
                    formattedDate,
                    fileTypeBadge: (doc.extension || 'FILE').toUpperCase().substring(0, 4),
                    rowClass: isSelected ? 'cs-file-row cs-file-row--selected' : 'cs-file-row',
                    eyeBtnClass: isPreviewed ? 'cs-eye-btn cs-eye-btn--active' : 'cs-eye-btn',
                    checkmarkClass: isSelected ? 'cs-checkmark cs-checkmark--checked' : 'cs-checkmark'
                };
            });
    }

    async loadDocuments() {
        if (!this._candidateId) {
            this.candidateDocuments = [];
            return;
        }
        try {
            this.candidateDocuments = await getCandidateDocuments({
                candidateId: this._candidateId,
                jobApplicantId: this._jobApplicantId,
                submissionId: null // User wants ONLY contact files in "Existing Files"
            });
        } catch (error) {
            this.showToast('Error', `Failed to load documents. ${this.getErrorMessage(error)}`, 'error');
        }
    }

    toggleStageFilesPanel() {
        this.isStageFilesCollapsed = !this.isStageFilesCollapsed;
    }

    toggleExistingFiles() {
        this.isExistingFilesOpen = !this.isExistingFilesOpen;
    }

    // Clicking anywhere on a file row: select + copy to submission + open preview
    async handleFileRowClick(event) {
        const docId = event.currentTarget.dataset.id;
        const docTitle = event.currentTarget.dataset.title;
        if (!docId) return;

        // Toggle selection
        const isAlreadySelected = this._selectedSourceDocId === docId;
        if (isAlreadySelected) {
            this._selectedDocumentId = null;
            this._selectedSourceDocId = null;
            this.dispatchEvent(new CustomEvent('selectionchange', {
                detail: { stageKey: this.stageKey, selectedDocumentId: null }
            }));
            this.handleClosePreview();
            return;
        }

        // If selecting a NEW file and we have a submission record, copy the file
        // to the submission as StageName.ext so it appears in Notes & Attachments
        let effectiveDocId = docId;
        if (this._submissionRecordId) {
            try {
                const stageName = this.stageKey ? this.stageKey.replace(/[^a-zA-Z0-9]/g, '_') : 'Requirement';
                effectiveDocId = await linkExistingFileToSubmission({
                    sourceDocId: docId,
                    submissionId: this._submissionRecordId,
                    stageName
                });
            } catch (err) {
                this.showToast('Warning', `Could not copy file to submission: ${this.getErrorMessage(err)}`, 'warning');
                effectiveDocId = docId; // fall back to original
            }
        }

        this._selectedDocumentId = effectiveDocId;    // submission attachment ID
        this._selectedSourceDocId = docId;             // original ID — for UI highlight
        this.dispatchEvent(new CustomEvent('selectionchange', {
            detail: { stageKey: this.stageKey, selectedDocumentId: this._selectedDocumentId }
        }));

        // Set extension so isNoPreview getter knows the file type
        const docExt = (docTitle || '').includes('.') ? docTitle.split('.').pop().toLowerCase() : '';
        this.previewFileExtension = docExt;
        this.previewDocId = effectiveDocId;
        this.previewDocTitle = docTitle;
        // Resolve preview URL asynchronously using inline Attachment approach
        if (this._isPreviewableExt(docExt)) {
            this.isPreviewLoading = true;
            this.resolvePreviewUrl(effectiveDocId).then(url => {
                this.previewUrlState = url;
                this.isPreviewLoading = false;
            });
        } else {
            this.previewUrlState = null;
            this.isPreviewLoading = false;
        }
    }

    // Prevent checkbox click from bubbling up and double-toggling
    handleSelectionControlClick(event) {
        event.stopPropagation();
    }

    // Checkbox change is handled via row click; this prevents double-fire
    handleSelectDocument(event) {
        event.stopPropagation();
    }

    handleChooseFiles() {
        const input = this.template.querySelector('.cs-hidden-file-input');
        if (input) input.click();
    }

    handleFileInputChange(event) {
        const files = Array.from(event.target.files || []);
        if (!files.length || !this.candidateId) return;
        if (!this._submissionRecordId) {
            this.showToast('Error', 'Submission record not initialized yet. Please wait a moment and try again.', 'error');
            return;
        }

        const validExts = ['pdf', 'png', 'jpg', 'jpeg'];
        const validFiles = files.filter(f => {
            const ext = f.name.includes('.') ? f.name.split('.').pop().toLowerCase() : '';
            return validExts.includes(ext);
        });

        if (validFiles.length !== files.length) {
            this.showToast('Invalid File Type', 'Only PDF and image files (PNG, JPG, JPEG) are allowed.', 'error');
        }

        if (!validFiles.length) {
            event.target.value = '';
            return;
        }

        event.target.value = '';
        const uploadNext = (idx) => {
            if (idx >= validFiles.length) {
                this.isUploading = false;
                this.showToast('Success', `${validFiles.length} file(s) uploaded successfully.`, 'success');
                this.dispatchEvent(new CustomEvent('documentsrefresh'));
                this.loadDocuments();
                return;
            }

            const file = validFiles[idx];
            this.isUploading = true;
            const reader = new FileReader();
            reader.onload = () => {
                const base64 = reader.result.split(',')[1];

                // Always name the file after the stage so re-uploads replace the old one
                const ext = file.name.includes('.') ? file.name.split('.').pop() : 'pdf';
                const sanitizedStageKey = this.stageKey ? this.stageKey.replace(/[^a-zA-Z0-9]/g, '_') : 'Requirement';
                const newFileName = `${sanitizedStageKey}.${ext}`;

                uploadAndLinkFile({
                    base64Data: base64,
                    filename: newFileName,
                    contentType: file.type,
                    contactId: this.candidateId,
                    submissionId: this._submissionRecordId
                })
                    .then((newDocId) => {
                        this._selectedDocumentId = newDocId;
                        this.dispatchEvent(new CustomEvent('selectionchange', {
                            detail: { stageKey: this.stageKey, selectedDocumentId: this._selectedDocumentId }
                        }));
                        // Set extension so isNoPreview getter knows the file type
                        const uploadedExt = newFileName.includes('.') ? newFileName.split('.').pop().toLowerCase() : '';
                        this.previewFileExtension = uploadedExt;
                        this.previewDocId = newDocId;
                        this.previewDocTitle = newFileName;
                        // Resolve preview URL asynchronously using inline Attachment approach
                        if (this._isPreviewableExt(uploadedExt)) {
                            this.isPreviewLoading = true;
                            this.resolvePreviewUrl(newDocId).then(url => {
                                this.previewUrlState = url;
                                this.isPreviewLoading = false;
                            });
                        } else {
                            this.previewUrlState = null;
                            this.isPreviewLoading = false;
                        }
                        uploadNext(idx + 1);
                    })
                    .catch((error) => {
                        this.isUploading = false;
                        this.showToast('Upload Failed', `${file.name}: ${this.getErrorMessage(error)}`, 'error');
                    });
            };
            reader.onerror = () => {
                this.isUploading = false;
                this.showToast('Error', `Could not read file: ${file.name}`, 'error');
            };
            reader.readAsDataURL(file);
        };

        uploadNext(0);
    }

    handleClearSelection() {
        if (this._selectedDocumentId) {
            unlinkSubmissionFile({ documentId: this._selectedDocumentId, submissionId: this._submissionRecordId })
                .catch(error => {
                    console.error('Failed to delete file:', error);
                });
        }
        
        this._selectedDocumentId = null;
        this._selectedSourceDocId = null;
        this.dispatchEvent(new CustomEvent('selectionchange', {
            detail: { stageKey: this.stageKey, selectedDocumentId: null }
        }));
        this.handleClosePreview();
    }

    handleClosePreview() {
        this.previewDocId = null;
        this.previewDocTitle = '';
        this.previewUrlState = null;
        this.isPreviewLoading = false;
        this.previewFileExtension = null;
    }

    // Resolve a previewable document ID to an inline-renderable URL.
    // Classic Attachments (00P) are shown directly; for Files, createInlinePreviewAttachment
    // returns the latest version Id, whose PDF rendition can be embedded in an iframe.
    async resolvePreviewUrl(docId) {
        if (!docId) return null;
        if (docId.startsWith('00P')) {
            return inlinePreviewUrl(docId);
        }
        try {
            const attachmentId = await createInlinePreviewAttachment({
                sourceDocId: docId,
                recordId: this._submissionRecordId || this.candidateId
            });
            if (attachmentId) {
                return inlinePreviewUrl(attachmentId);
            }
        } catch (err) {
            console.error('Failed to create inline preview attachment', err);
            // If it fails, the file might be deleted or inaccessible. Clear the selection.
            this.showToast('Notice', 'The selected file is no longer available. Please select or upload it again.', 'warning');
            
            this._selectedDocumentId = null;
            this._selectedSourceDocId = null;
            this.dispatchEvent(new CustomEvent('selectionchange', {
                detail: { stageKey: this.stageKey, selectedDocumentId: null }
            }));
            this.handleClosePreview();
            return null;
        }
        // Fallback — download (may trigger save dialog but won't show error page)
        return `/sfc/servlet.shepherd/document/download/${docId}`;
    }

    showToast(title, message, variant) {
        if (title !== 'Existing Submission Found') return;
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    getErrorMessage(error) {
        if (Array.isArray(error?.body)) return error.body.map((e) => e.message).join(', ');
        if (typeof error?.body?.message === 'string') return error.body.message;
        if (typeof error?.message === 'string') return error.message;
        return 'Unknown error';
    }

    @api
    async validateAndSave() {
        if (this.isUploading) {
            this.showToast('Uploading', 'Please wait while your files finish uploading...', 'info');
            while (this.isUploading) {
                await new Promise(resolve => setTimeout(resolve, 200));
            }
        }

        if (this.isProfessionalLicenseVerification) {
            if (!this.licenseOption) {
                this.questionnaireError = 'Please select a license option.';
                return false;
            }
            if (this.showAppliedDate && !this.appliedDate) {
                this.questionnaireError = 'Please provide the applied date.';
                return false;
            }
            if (this.showBoardDate && !this.boardDate) {
                this.questionnaireError = 'Please provide the board/jurisprudence date.';
                return false;
            }

            // Best-effort PDF attachment — errors are logged but do NOT block advancing
            try {
                await this.generateQuestionnaireSnapshot();
            } catch (err) {
                console.error('Failed to generate questionnaire snapshot', err);
                // Continue advancing — the questionnaire selection is already recorded
            }
        }

        return true;
    }

    async generateQuestionnaireSnapshot() {
        if (!window.PDFLib) {
            try {
                await loadScript(this, pdflib);
            } catch (err) {
                console.error('Failed to load PDFLib', err);
                return;
            }
        }

        const { PDFDocument, StandardFonts, rgb } = window.PDFLib;
        const pdfDoc = await PDFDocument.create();
        const page = pdfDoc.addPage([595, 842]); // A4
        const font = await pdfDoc.embedFont(StandardFonts.Helvetica);

        // Title
        page.drawText('Professional License Verification', { x: 50, y: 750, size: 16, font: font, color: rgb(0,0,0) });
        
        // Horizontal rule
        page.drawLine({
            start: { x: 50, y: 735 },
            end: { x: 545, y: 735 },
            thickness: 1,
            color: rgb(0.8, 0.8, 0.8)
        });

        let currentY = 700;
        const writeLine = (text) => {
            if (!text) return;
            page.drawText(text, { x: 50, y: currentY, size: 11, font: font, color: rgb(0,0,0) });
            currentY -= 22;
        };

        const dateStr = new Date().toLocaleDateString('en-US', { year: 'numeric', month: 'long', day: 'numeric' });
        writeLine(`Date: ${dateStr}`);
        writeLine(`License Status: ${this.licenseOption}`);
        if (this.showAppliedDate && this.appliedDate) {
            writeLine(`Date Applied: ${this.appliedDate}`);
        } else if (this.showBoardDate && this.boardDate) {
            writeLine(`Board/Jurisprudence Date: ${this.boardDate}`);
        }

        const pdfBase64 = await pdfDoc.saveAsBase64();

        const newDocId = await uploadToSubmissionOnly({
            base64Data: pdfBase64,
            filename: 'License_Questionnaire_Answers.pdf',
            contentType: 'application/pdf',
            submissionId: this._submissionRecordId
        });

        if (newDocId) {
            // If the current "primary" document is actually our previously generated questionnaire
            // (which happens when there is no primary uploaded document and the stage is revisited),
            // relinquish it so we don't accidentally save BOTH the old and new questionnaire files.
            let dispatchedPrimaryDocId = this._selectedDocumentId;
            if (this._selectedDocumentId && this._selectedDocumentId === this.generatedDocId) {
                dispatchedPrimaryDocId = null;
            }

            // Update our internal tracking to the new document
            this.generatedDocId = newDocId;

            // Dispatch selectionchange with the questionnaire PDF as an additionalDocumentId
            // so the parent's handleFileStageSelectionChange includes it in the email attachment list.
            this.dispatchEvent(new CustomEvent('selectionchange', {
                detail: {
                    stageKey: this.stageKey,
                    selectedDocumentId: dispatchedPrimaryDocId,
                    additionalDocumentIds: [newDocId],
                    questionnaireState: {
                        licenseOption: this.licenseOption,
                        appliedDate: this.appliedDate,
                        boardDate: this.boardDate,
                        generatedDocId: newDocId
                    }
                }
            }));
        }
    }
}