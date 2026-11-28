import { inlinePreviewUrl } from 'c/rspFilePreview';
import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { loadScript } from 'lightning/platformResourceLoader';
import PDFLib from '@salesforce/resourceUrl/pdflib';

import getCandidateDocuments from '@salesforce/apex/CandidateSubmissionController.getCandidateDocuments';
import getDocumentBase64 from '@salesforce/apex/CandidateSubmissionController.getDocumentBase64';
import uploadFile from '@salesforce/apex/CandidateSubmissionController.uploadFile';
import createInlinePreviewAttachment from '@salesforce/apex/CandidateSubmissionController.createInlinePreviewAttachment';

export default class CandidateSubmissionStageReview extends LightningElement {
    _candidateId;
    _jobApplicantId;
    _documents = {};
    _preSelectedResumeId;
    _preSelectedResumeName;
    _preSelectedResumeAttachmentId = null;
    _defaultAttachmentMode = '';
    _isConnected = false;
    _hasInitializedMode = false;

    // Active stages passed from parent (candidateSubmission) — drives the review checklist
    @api stages = [];

    @track candidateDocuments = [];
    @track isReviewDetailsCollapsed = false;
    @track mergedPdfPreviewUrl = null;
    @track mergedPdfAttachmentId = null;
    @track isMergingPdfs = false;
    @track mergePdfError = null;
    @track isCombineEnabled = false; // Default OFF: show individual files first for instant feedback

    // Carousel state
    @track individualPreviewUrls = {};
    @track isLoadingPreviews = false;
    @track carouselIndex = 0;

    customOrderIds = [];
    dragStartIndex = null;
    pdfLibInitialized = false;
    autoMergeDebounceId = null;
    pendingAutoMerge = false;
    lastAutoMergeSignature = null;
    autoMergeRetryCount = 0;
    _preparedFileCache = new Map(); // docId → { kind: 'pdf'|'png'|'jpg', bytes } — reused across re-merges
    _loadGeneration = 0;  // guards against concurrent loadDocuments() race conditions
    _isLoadingPreviews = false; // guards against concurrent loadIndividualPreviews() calls

    // ─── @api properties ────────────────────────────────────────────────────

    @api
    get candidateId() {
        return this._candidateId;
    }
    set candidateId(value) {
        this._candidateId = value;
        if (this._isConnected) this.loadDocuments(); // Only reload after initial connect
    }

    @api
    get jobApplicantId() {
        return this._jobApplicantId;
    }
    set jobApplicantId(value) {
        this._jobApplicantId = value;
        if (this._isConnected) this.loadDocuments(); // Only reload after initial connect
    }

    // Draft persistence: Candidate_Submission__c record ID for storing generated files
    _submissionRecordId;
    @api
    get submissionRecordId() {
        return this._submissionRecordId;
    }
    set submissionRecordId(value) {
        this._submissionRecordId = value;
    }

    @api
    get documents() {
        return this._documents;
    }
    set documents(value) {
        this._documents = value ? { ...value } : {};
        // Don't trigger previews here — candidateDocuments may not be loaded yet.
        // loadDocuments() will trigger the correct action after data is ready.
        this._documentsPending = true;
        // Force re-merge even if same doc IDs — content may have changed (e.g. new template)
        this.lastAutoMergeSignature = null;
        this.dispatchMergedChange();
    }

    @api
    get preSelectedResumeId() {
        return this._preSelectedResumeId;
    }
    set preSelectedResumeId(value) {
        this._preSelectedResumeId = value;
    }

    @api
    get preSelectedResumeName() {
        return this._preSelectedResumeName;
    }
    set preSelectedResumeName(value) {
        this._preSelectedResumeName = value;
    }

    // Pre-created InlinePreview attachment ID — passed from rspLayout so Review Stage
    // can display the resume preview without making a redundant Apex call
    @api
    get preSelectedResumeAttachmentId() {
        return this._preSelectedResumeAttachmentId;
    }
    set preSelectedResumeAttachmentId(value) {
        this._preSelectedResumeAttachmentId = value || null;
    }

    @api
    get defaultAttachmentMode() {
        return this._defaultAttachmentMode;
    }
    set defaultAttachmentMode(value) {
        this._defaultAttachmentMode = value;
        if (this._isConnected && !this._hasInitializedMode) {
            this.applyDefaultAttachmentMode();
        }
    }

    applyDefaultAttachmentMode() {
        if (this._defaultAttachmentMode && !this._hasInitializedMode) {
            this._hasInitializedMode = true;
            this.isCombineEnabled = (this._defaultAttachmentMode === 'Merge');
            this.dispatchMergedChange();
        }
    }

    // ─── Lifecycle ───────────────────────────────────────────────────────────

    connectedCallback() {
        this._isConnected = true;
        this.applyDefaultAttachmentMode();
        this.loadDocuments();
    }

    // Load candidate documents to resolve metadata for selected file IDs
    async loadDocuments() {
        if (!this._candidateId) {
            this.candidateDocuments = [];
            return;
        }

        // Increment generation counter — only the latest call should trigger previews
        const myGeneration = ++this._loadGeneration;
        console.log(`[Review] loadDocuments started (generation ${myGeneration})`);

        try {
            this.candidateDocuments = await getCandidateDocuments({
                candidateId: this._candidateId,
                jobApplicantId: this._jobApplicantId,
                submissionId: this._submissionRecordId || null // Include generated files on submission
            });
        } catch (error) {
            console.error('[Review] loadDocuments error:', error);
            this.candidateDocuments = [];
        }

        // If a newer loadDocuments() call has started, skip preview loading — that call will handle it
        if (myGeneration !== this._loadGeneration) {
            console.log(`[Review] loadDocuments generation ${myGeneration} superseded by ${this._loadGeneration}, skipping previews`);
            return;
        }

        // Now that docs are loaded, trigger the correct preview mode
        if (this._documentsPending || Object.keys(this._documents || {}).length > 0) {
            this._documentsPending = false;
            if (this.isCombineEnabled) {
                this.queueAutoMerge();
            } else {
                console.log('[Review] loading individual previews');
                this.loadIndividualPreviews();
            }
        }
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

    // ─── Public API ──────────────────────────────────────────────────────────

    @api
    async validateForSubmit() {
        if (this.isCombineEnabled && this.unsupportedSelectedFiles.length > 0) {
            const names = this.unsupportedSelectedFiles.map((f) => `${f.title}.${f.extension}`).join(', ');
            return {
                ok: false,
                errorMessage: `Only PDFs and images (JPG/PNG) can be merged. Please replace: ${names}`
            };
        }

        // FIX: When combine is OFF, validate that we have at least one document
        if (!this.isCombineEnabled) {
            const individualDocIds = this._buildIndividualDocIds();
            console.log('[Review] validateForSubmit (combine OFF) — individualDocIds:', JSON.stringify(individualDocIds));
            if (individualDocIds.length === 0) {
                return {
                    ok: false,
                    errorMessage: 'No documents selected for submission.'
                };
            }
        }

        return { ok: true };
    }

    @api
    refreshDocuments() {
        return this.loadDocuments();
    }

    /**
     * Called by parent immediately before submit.
     * Reads directly from _documents map — does NOT depend on candidateDocuments
     * having loaded, so it is always accurate regardless of timing.
     */
    @api
    getMergedChangeDetail() {
        const individualDocIds = this._buildIndividualDocIds();
        console.log('[Review] getMergedChangeDetail — isCombineEnabled:', this.isCombineEnabled);
        console.log('[Review] getMergedChangeDetail — individualDocIds:', JSON.stringify(individualDocIds));
        console.log('[Review] getMergedChangeDetail — mergedPdfAttachmentId:', this.mergedPdfAttachmentId);
        return {
            mergedPdfAttachmentId: this.isCombineEnabled ? this.mergedPdfAttachmentId : null,
            isCombineEnabled: this.isCombineEnabled,
            // FIX: always pass the real IDs regardless of isCombineEnabled
            // so the parent always has them as a fallback
            individualDocIds: individualDocIds,
            isMerging: this.isMergingPdfs,
            mergeError: this.mergePdfError
        };
    }

    /**
     * FIX: Build individualDocIds from _documents map including ALL stage keys.
     * This is the canonical source of truth for which docs are selected.
     */
    _buildIndividualDocIds() {
        const d = this._documents || {};
        // Dynamic: use only the active stages from the job template, in their configured order
        const activeStages = (this.stages || []).filter(s => s.value !== 'Review');
        
        // Flatten the mapped arrays since a stage might return multiple document IDs (e.g. References in separate mode)
        const naturalOrder = [];
        activeStages.forEach(s => {
            const val = d[s.value];
            if (val) {
                if (typeof val === 'string') {
                    naturalOrder.push(val);
                } else if (Array.isArray(val) || val.length !== undefined) {
                    naturalOrder.push(...Array.from(val));
                }
            }
        });

        // If user dragged to reorder, respect that order
        if (this.customOrderIds && this.customOrderIds.length > 0) {
            const validSet = new Set(naturalOrder);
            const ordered = this.customOrderIds.filter(id => validSet.has(id));
            // append any that aren't in customOrderIds yet
            naturalOrder.forEach(id => {
                if (!ordered.includes(id)) ordered.push(id);
            });
            console.log('[Review] _buildIndividualDocIds (custom order):', JSON.stringify(ordered));
            return ordered;
        }

        console.log('[Review] _buildIndividualDocIds (natural order):', JSON.stringify(naturalOrder));
        return naturalOrder;
    }

    // ─── Getters ─────────────────────────────────────────────────────────────

    get reviewGridClass() {
        return this.isReviewDetailsCollapsed
            ? 'cs-review-grid cs-review-grid--expanded'
            : 'cs-review-grid cs-review-grid--split';
    }

    get reviewCollapseButtonIcon() {
        return this.isReviewDetailsCollapsed ? 'utility:contract_alt' : 'utility:expand_alt';
    }

    get reviewCollapseButtonTitle() {
        return this.isReviewDetailsCollapsed
            ? 'Restore Stage Completeness View'
            : 'Maximize Final Preview';
    }

    get combineToggleTooltip() {
        return this.isCombineEnabled
            ? 'PDFs will be merged into one combined file'
            : 'Each PDF will be attached as a separate file';
    }

    get combineMergeClass() {
        return this.isCombineEnabled
            ? 'cs-seg-btn cs-seg-btn--active'
            : 'cs-seg-btn';
    }

    get combineSeparateClass() {
        return !this.isCombineEnabled
            ? 'cs-seg-btn cs-seg-btn--active'
            : 'cs-seg-btn';
    }

    get documentsListLabel() {
        return this.isCombineEnabled
            ? 'Documents in Final PDF (Drag to Rearrange)'
            : 'Documents (Will Attach Separately)';
    }

    get reviewStagesList() {
        const d = this._documents || {};
        // Use the active stages from the job template (passed by parent), exclude the Review stage itself
        const activeStages = (this.stages || []).filter(s => s.value !== 'Review');
        return activeStages.map((stage, idx) => {
            const completed = !!d[stage.value];
            return {
                id:          idx + 1,
                name:        stage.label,
                completed,
                iconName:    completed ? 'utility:check' : 'utility:dash',
                iconVariant: completed ? 'success' : 'error',
                statusLabel: completed ? 'Included' : 'Skipped',
                statusClass: completed ? 'cs-status cs-status--success' : 'cs-status cs-status--missing',
                rowClass:    completed ? 'cs-check-row cs-check-row--done' : 'cs-check-row cs-check-row--missing'
            };
        });
    }

    get selectedFilesForReview() {
        const d = this._documents || {};
        // Dynamic: build file list from active stages only (respects job template)
        const activeStages = (this.stages || []).filter(s => s.value !== 'Review');
        const naturalIds = [];
        activeStages.forEach(s => {
            const val = d[s.value];
            if (val) {
                if (typeof val === 'string') naturalIds.push(val);
                else if (Array.isArray(val) || val.length !== undefined) naturalIds.push(...Array.from(val));
            }
        });

        const fromList = (this.candidateDocuments || []).filter(
            (doc) => naturalIds.includes(doc.contentDocumentId)
        );

        // Inject any documents from naturalIds that weren't found in candidateDocuments
        // This is crucial for 00P Attachments (like manually uploaded Resumes) which
        // don't exist in the candidateDocuments (ContentDocument) list.
        naturalIds.forEach((id) => {
            if (!fromList.find((fd) => fd.contentDocumentId === id)) {
                let title = this.getStageNameForDocId(id);
                
                // If this happens to be the pre-selected resume, try to use its real name
                if (id === this._preSelectedResumeId && this._preSelectedResumeName) {
                    title = this._preSelectedResumeName.replace(/\.pdf$/i, '');
                }

                fromList.push({
                    contentDocumentId: id,
                    title: title,
                    extension: 'pdf',
                    sourceType: id.startsWith('00P') ? 'Attachment' : 'File'
                });
            }
        });

        const orderSource =
            this.customOrderIds && this.customOrderIds.length > 0
                ? this.customOrderIds
                : naturalIds;

        fromList.sort((a, b) => {
            const ia = orderSource.indexOf(a.contentDocumentId);
            const ib = orderSource.indexOf(b.contentDocumentId);
            if (ia !== -1 && ib !== -1) return ia - ib;
            if (ia !== -1) return -1;
            if (ib !== -1) return 1;
            return 0;
        });

        // Add stageKey and displayName to each document
        return fromList.map(doc => {
            let dName = doc.title || 'Document';
            const ext = doc.extension ? doc.extension.toLowerCase() : '';
            if (ext && !dName.toLowerCase().endsWith('.' + ext)) {
                dName += '.' + ext;
            }
            return {
                ...doc,
                displayName: dName,
                stageKey: this.getStageKeyForDocId(doc.contentDocumentId)
            };
        });
    }

    get unsupportedSelectedFiles() {
        return this.selectedFilesForReview.filter(
            (doc) => {
                const ext = (doc?.extension || '').toLowerCase();
                return !['pdf', 'jpg', 'jpeg', 'png'].includes(ext);
            }
        );
    }

    // ─── Carousel getters ─────────────────────────────────────────────────────

    get selectedFilesWithPreview() {
        return this.selectedFilesForReview.map((doc) => ({
            ...doc,
            previewUrl: this.individualPreviewUrls[doc.contentDocumentId] || null
        }));
    }

    // --- DEBUG GETTERS ---
    get currentCarouselFileIs00P() {
        const id = this.currentCarouselFile.contentDocumentId;
        return id ? id.startsWith('00P') : false;
    }
    get debugPreviewKeys() {
        return Object.keys(this.individualPreviewUrls || {}).join(', ');
    }
    get debugPreviewUrlsJson() {
        return JSON.stringify(this.individualPreviewUrls || {});
    }
    // ----------------------

    get currentCarouselFile() {
        const files = this.selectedFilesWithPreview;
        if (!files || files.length === 0) return { title: '', extension: '', previewUrl: null };
        const safeIndex = Math.min(this.carouselIndex, files.length - 1);
        return files[safeIndex] || files[0];
    }

    // Images render in <img> (scaled to fit) — an iframe shows them at natural size, cropped
    get currentCarouselFileIsImage() {
        const ext = (this.currentCarouselFile.extension || '').toLowerCase();
        return ['png', 'jpg', 'jpeg', 'gif'].includes(ext);
    }

    get carouselCounterLabel() {
        const total = this.selectedFilesForReview.length;
        if (total === 0) return '';
        const safeIndex = Math.min(this.carouselIndex, total - 1);
        return `${safeIndex + 1} / ${total}`;
    }

    get isCarouselAtStart() {
        return this.carouselIndex <= 0;
    }

    get isCarouselAtEnd() {
        return this.carouselIndex >= this.selectedFilesForReview.length - 1;
    }

    get carouselDots() {
        return this.selectedFilesForReview.map((_, idx) => ({
            index: idx,
            dotClass: idx === this.carouselIndex ? 'cs-carousel-dot cs-carousel-dot--active' : 'cs-carousel-dot'
        }));
    }

    // ─── Handlers ────────────────────────────────────────────────────────────

    handleToggleReviewDetails() {
        this.isReviewDetailsCollapsed = !this.isReviewDetailsCollapsed;
    }

    handleCombineToggle(event) {
        this.isCombineEnabled = event.target.checked;
        this._applyCombineMode();
    }

    handleEnableCombine() {
        if (this.isCombineEnabled) return;
        this.isCombineEnabled = true;
        this._applyCombineMode();
    }

    handleDisableCombine() {
        if (!this.isCombineEnabled) return;
        this.isCombineEnabled = false;
        this._applyCombineMode();
    }

    _applyCombineMode() {
        console.log('[Review] _applyCombineMode — isCombineEnabled:', this.isCombineEnabled);
        console.log('[Review] _applyCombineMode — _documents:', JSON.stringify(this._documents));
        console.log('[Review] _applyCombineMode — _buildIndividualDocIds:', JSON.stringify(this._buildIndividualDocIds()));

        if (this.isCombineEnabled) {
            this.lastAutoMergeSignature = null;
            this.mergedPdfPreviewUrl = null;
            this.mergedPdfAttachmentId = null;
            this.mergePdfError = null;
            this.individualPreviewUrls = {};
            this.carouselIndex = 0;
            this.queueAutoMerge();
        } else {
            this.mergedPdfPreviewUrl = null;
            this.mergedPdfAttachmentId = null;
            this.mergePdfError = null;
            this.carouselIndex = 0;
            this.dispatchMergedChange();
            this.loadIndividualPreviews();
        }
    }

    handleCarouselPrev() {
        if (this.carouselIndex > 0) {
            this.carouselIndex -= 1;
        }
    }

    handleCarouselNext() {
        if (this.carouselIndex < this.selectedFilesForReview.length - 1) {
            this.carouselIndex += 1;
        }
    }

    handleDotClick(event) {
        const idx = Number(event.currentTarget.dataset.index);
        if (!isNaN(idx)) {
            this.carouselIndex = idx;
        }
    }

    handleDragStart(event) {
        this.dragStartIndex = Number(event.currentTarget?.dataset?.index);
        if (event.dataTransfer) {
            event.dataTransfer.effectAllowed = 'move';
            event.dataTransfer.setData('text/plain', String(this.dragStartIndex));
        }
    }

    handleDragOver(event) {
        event.preventDefault();
        if (event.dataTransfer) event.dataTransfer.dropEffect = 'move';
    }

    handleDrop(event) {
        event.preventDefault();
        const toIndex   = Number(event.currentTarget?.dataset?.index);
        const fromIndex = this.dragStartIndex;
        if (
            !Number.isInteger(fromIndex) ||
            !Number.isInteger(toIndex) ||
            fromIndex === toIndex
        ) return;

        const docs = [...this.selectedFilesForReview];
        if (
            fromIndex < 0 || toIndex < 0 ||
            fromIndex >= docs.length || toIndex >= docs.length
        ) return;

        const [item] = docs.splice(fromIndex, 1);
        docs.splice(toIndex, 0, item);
        this.customOrderIds = docs.map((d) => d.contentDocumentId);
        this.queueAutoMerge(true);
        this.dragStartIndex = null;
    }

    handleRemoveDocument(event) {
        event.stopPropagation(); // prevent drag logic
        const stageKey = event.currentTarget.dataset.stage;
        const docId = event.currentTarget.dataset.id;
        
        if (!stageKey) return;
        
        // Remove from custom order if present
        if (this.customOrderIds && this.customOrderIds.length > 0) {
            this.customOrderIds = this.customOrderIds.filter(id => id !== docId);
        }

        this.dispatchEvent(new CustomEvent('documentremove', {
            detail: { stageKey: stageKey }
        }));
    }

    // ─── Individual Previews ─────────────────────────────────────────────────

    async loadIndividualPreviews() {
        const files = this.selectedFilesForReview;
        console.log('[DEBUG] loadIndividualPreviews started. files:', JSON.parse(JSON.stringify(files)));
        if (!files || files.length === 0) return;

        this.isLoadingPreviews = true;
        const urlMap = {};
        for (const doc of files) {
            console.log(`[DEBUG] Processing file: ${doc.title}, ID: ${doc.contentDocumentId}`);
            try {
                if (doc.contentDocumentId && doc.contentDocumentId.startsWith('00P')) {
                    // Attachment (00P): use direct FileDownload servlet
                    urlMap[doc.contentDocumentId] = inlinePreviewUrl(doc.contentDocumentId);
                    console.log(`[DEBUG] 00P file matched. URL set.`);
                } else if (
                    doc.contentDocumentId === this._preSelectedResumeId &&
                    this._preSelectedResumeAttachmentId
                ) {
                    // Resume doc: use the pre-created InlinePreview attachment from rspLayout
                    // This avoids a redundant Apex call and prevents failures when the doc
                    // is only linked to the Contact (not the Submission record)
                    urlMap[doc.contentDocumentId] = inlinePreviewUrl(this._preSelectedResumeAttachmentId);
                    console.log(`[DEBUG] Resume doc — using pre-created attachment: ${this._preSelectedResumeAttachmentId}`);
                } else {
                    console.log(`[DEBUG] Calling createInlinePreviewAttachment for ${doc.contentDocumentId}`);
                    const attachmentId = await createInlinePreviewAttachment({
                        sourceDocId: doc.contentDocumentId,
                        recordId: this._submissionRecordId || this._candidateId
                    });
                    console.log(`[DEBUG] Returned attachmentId: ${attachmentId}`);
                    if (attachmentId) {
                        urlMap[doc.contentDocumentId] = inlinePreviewUrl(attachmentId);
                    }
                }
            } catch (e) {
                console.warn(`[DEBUG] Could not load preview for ${doc.title}:`, e);
            }
        }

        this.individualPreviewUrls = { ...urlMap };
        console.log(`[DEBUG] individualPreviewUrls updated:`, JSON.parse(JSON.stringify(this.individualPreviewUrls)));
        this.isLoadingPreviews = false;
    }

    // ─── Auto-merge ──────────────────────────────────────────────────────────

    getReviewSelectionSignature() {
        return (this.selectedFilesForReview || [])
            .map((d) => d.contentDocumentId)
            .join('|');
    }

    queueAutoMerge(force = false) {
        if (!this.isCombineEnabled) return;

        const signature = this.getReviewSelectionSignature();
        if (!signature) {
            this.mergePdfError = null;
            this.mergedPdfPreviewUrl = null;
            this.mergedPdfAttachmentId = null;
            this.lastAutoMergeSignature = null;
            this.dispatchMergedChange();
            return;
        }
        if (this.unsupportedSelectedFiles.length > 0) {
            const names = this.unsupportedSelectedFiles
                .map((f) => `${f.title}.${f.extension}`)
                .join(', ');
            this.mergePdfError = `Only PDFs and images (JPG/PNG) can be merged. Please replace: ${names}`;
            this.mergedPdfPreviewUrl = null;
            this.mergedPdfAttachmentId = null;
            this.lastAutoMergeSignature = null;
            this.dispatchMergedChange();
            return;
        }
        if (!force && this.lastAutoMergeSignature === signature && this.mergedPdfPreviewUrl) return;
        if (this.isMergingPdfs) {
            this.pendingAutoMerge = true;
            return;
        }
        if (this.autoMergeDebounceId) clearTimeout(this.autoMergeDebounceId);
        this.autoMergeDebounceId = setTimeout(() => {
            this.autoMergeDebounceId = null;
            this.runAutoMerge(signature);
        }, 250);
    }

    async runAutoMerge(expectedSignature) {
        const currentSignature = this.getReviewSelectionSignature();
        if (!currentSignature || expectedSignature !== currentSignature) {
            this.queueAutoMerge();
            return;
        }
        await this.handleGenerateMergedPdf({ silentInfoToast: true, silentErrorToast: true });
        if (this.mergedPdfPreviewUrl) {
            this.lastAutoMergeSignature = currentSignature;
            this.autoMergeRetryCount = 0;
        } else if (
            this.mergePdfError &&
            this.mergePdfError.toLowerCase().includes('loading') &&
            this.autoMergeRetryCount < 5
        ) {
            this.autoMergeRetryCount += 1;
            setTimeout(() => this.queueAutoMerge(), 700);
        }
        if (this.pendingAutoMerge) {
            this.pendingAutoMerge = false;
            this.queueAutoMerge();
        }
    }

    async handleGenerateMergedPdf(options = {}) {
        const opts             = options || {};
        const silentInfoToast  = !!opts.silentInfoToast;
        const silentErrorToast = !!opts.silentErrorToast;

        if (!this.selectedFilesForReview || this.selectedFilesForReview.length === 0) {
            if (!silentInfoToast) this.showToast('Info', 'No files selected for merge.', 'info');
            return;
        }
        if (this.unsupportedSelectedFiles.length > 0) {
            const names = this.unsupportedSelectedFiles
                .map((f) => `${f.title}.${f.extension}`)
                .join(', ');
            this.mergePdfError = `Only PDFs and images (JPG/PNG) can be merged. Please replace: ${names}`;
            if (!silentErrorToast)
                this.showToast('Unsupported Format', this.mergePdfError, 'error');
            return;
        }

        this.isMergingPdfs         = true;
        this.mergePdfError         = null;
        this.mergedPdfPreviewUrl   = null;
        this.mergedPdfAttachmentId = null;

        try {
            const docIds = this.selectedFilesForReview.map((d) => d.contentDocumentId);
            if (!window.PDFLib && !globalThis.PDFLib)
                throw new Error('PDF library is still loading. Please try again.');

            const mergeStart = Date.now();

            // One Apex call per file (keeps heap low), all started in parallel; cached files skip Apex
            const preparedList = await Promise.all(docIds.map((docId) => {
                const docInfo = this.selectedFilesForReview.find((d) => d.contentDocumentId === docId);
                return this.getPreparedFile(docId, (docInfo?.extension || '').toLowerCase());
            }));
            const preparedMap = {};
            docIds.forEach((docId, i) => {
                if (preparedList[i]) preparedMap[docId] = preparedList[i];
            });
            if (Object.keys(preparedMap).length === 0)
                throw new Error('Could not fetch selected PDFs.');
            console.log(`[Review][timing] fetch + prepare files: ${Date.now() - mergeStart}ms`);
            let stepStart = Date.now();

            const { PDFDocument, rgb, StandardFonts } =
                window.PDFLib || globalThis.PDFLib;

            const mergedPdf      = await PDFDocument.create();
            const helveticaFont  = await mergedPdf.embedFont(StandardFonts.HelveticaBold);

            let pageCount = 0;
            for (const docId of docIds) {
                const prepared = preparedMap[docId];
                if (!prepared) continue;

                const stageName = this.getStageNameForDocId(docId);

                if (prepared.kind === 'pdf') {
                    const pdf       = await PDFDocument.load(prepared.bytes, { ignoreEncryption: true });
                    const pages     = await mergedPdf.copyPages(pdf, pdf.getPageIndices());

                    pages.forEach((p, index) => {
                        const { width, height } = p.getSize();
                        const headerHeight      = 35;
                        const newHeight         = height + headerHeight;
                        p.setSize(width, newHeight);

                        p.drawRectangle({
                            x: 0, y: height,
                            width, height: headerHeight,
                            color: rgb(0.95, 0.97, 1), opacity: 1
                        });

                        p.drawLine({
                            start: { x: 0, y: height },
                            end:   { x: width, y: height },
                            thickness: 1.5,
                            color: rgb(0.8, 0.85, 0.9)
                        });

                        p.drawText(`DOCUMENT: ${stageName.toUpperCase()}`, {
                            x: 24, y: height + 12,
                            size: 10, font: helveticaFont,
                            color: rgb(0.2, 0.3, 0.45)
                        });

                        const pageInfo  = `Page ${index + 1} of ${pages.length}`;
                        const textWidth = helveticaFont.widthOfTextAtSize(pageInfo, 9);
                        p.drawText(pageInfo, {
                            x: width - 24 - textWidth, y: height + 12,
                            size: 9, font: helveticaFont,
                            color: rgb(0.45, 0.55, 0.65)
                        });

                        mergedPdf.addPage(p);
                    });

                    pageCount += pages.length;
                } else {
                    const image = prepared.kind === 'png'
                        ? await mergedPdf.embedPng(prepared.bytes)
                        : await mergedPdf.embedJpg(prepared.bytes);
                    
                    const imgDims = image.scale(1);
                    const maxWidth = 612; // Standard letter width
                    let drawWidth = imgDims.width;
                    let drawHeight = imgDims.height;
                    
                    if (drawWidth > maxWidth) {
                        const ratio = maxWidth / drawWidth;
                        drawWidth = maxWidth;
                        drawHeight = drawHeight * ratio;
                    }

                    const headerHeight = 35;
                    const newHeight = drawHeight + headerHeight;
                    
                    const p = mergedPdf.addPage([drawWidth, newHeight]);
                    
                    p.drawImage(image, {
                        x: 0, y: 0,
                        width: drawWidth, height: drawHeight
                    });

                    p.drawRectangle({
                        x: 0, y: drawHeight,
                        width: drawWidth, height: headerHeight,
                        color: rgb(0.95, 0.97, 1), opacity: 1
                    });
                    p.drawLine({
                        start: { x: 0, y: drawHeight },
                        end:   { x: drawWidth, y: drawHeight },
                        thickness: 1.5,
                        color: rgb(0.8, 0.85, 0.9)
                    });
                    p.drawText(`DOCUMENT: ${stageName.toUpperCase()}`, {
                        x: 24, y: drawHeight + 12,
                        size: 10, font: helveticaFont,
                        color: rgb(0.2, 0.3, 0.45)
                    });
                    const pageInfo  = `Page 1 of 1`;
                    const textWidth = helveticaFont.widthOfTextAtSize(pageInfo, 9);
                    p.drawText(pageInfo, {
                        x: drawWidth - 24 - textWidth, y: drawHeight + 12,
                        size: 9, font: helveticaFont,
                        color: rgb(0.45, 0.55, 0.65)
                    });

                    pageCount += 1;
                }
            }

            if (pageCount === 0) throw new Error('No valid PDF pages found to merge.');
            console.log(`[Review][timing] build merged PDF: ${Date.now() - stepStart}ms`);
            stepStart = Date.now();

            const mergedBase64       = await mergedPdf.saveAsBase64({ dataUri: false });
            console.log(`[Review][timing] save PDF (${Math.round(mergedBase64.length * 0.75 / 1024)}KB): ${Date.now() - stepStart}ms`);
            stepStart = Date.now();
            const fileName           = 'Submission_Packet.pdf';
            const mergedAttachmentId = await uploadFile({
                base64Data:  mergedBase64,
                filename:    fileName,
                contentType: 'application/pdf',
                recordId:    this._submissionRecordId || this._candidateId // Draft persistence: upload to submission
            });

            if (!mergedAttachmentId)
                throw new Error('Merged PDF was created but could not be saved.');
            console.log(`[Review][timing] upload: ${Date.now() - stepStart}ms — total: ${Date.now() - mergeStart}ms`);

            this.mergedPdfAttachmentId  = mergedAttachmentId;
            // The packet is saved as a File: preview its latest version inline
            const mergedPreviewId = await createInlinePreviewAttachment({
                sourceDocId: mergedAttachmentId,
                recordId:    this._submissionRecordId || this._candidateId
            });
            this.mergedPdfPreviewUrl    = inlinePreviewUrl(mergedPreviewId || mergedAttachmentId);
            this.lastAutoMergeSignature = docIds.join('|');

            this.dispatchMergedChange();
            this.dispatchEvent(new CustomEvent('documentsrefresh'));
            this.loadDocuments();
        } catch (error) {
            this.mergePdfError = this.getErrorMessage(error);
            if (!silentErrorToast)
                this.showToast('Error', `Failed to merge PDFs: ${this.mergePdfError}`, 'error');
        } finally {
            this.isMergingPdfs = false;
        }
    }

    // ─── Helpers ─────────────────────────────────────────────────────────────

    // Removed duplicate loadDocuments

    // Fetch a file and convert it to merge-ready bytes; result is cached per docId
    async getPreparedFile(docId, ext) {
        if (this._preparedFileCache.has(docId)) return this._preparedFileCache.get(docId);

        const b64 = await getDocumentBase64({ docId });
        if (!b64) return null;

        let prepared = null;
        if (ext === 'pdf') {
            prepared = { kind: 'pdf', bytes: this.base64ToBytes(b64) };
        } else if (['jpg', 'jpeg', 'png'].includes(ext)) {
            // All PNGs (any size) and large JPGs are converted to JPEG via canvas: pdf-lib decodes and
            // re-compresses PNG pixels in JS, which freezes the page; large images also bloat the upload
            const isLargeImage = b64.length * 0.75 > 500 * 1024;
            if (ext === 'png' || isLargeImage) {
                prepared = { kind: 'jpg', bytes: this.base64ToBytes(await this.shrinkImageToJpegBase64(b64, ext)) };
            } else {
                prepared = { kind: 'jpg', bytes: this.base64ToBytes(b64) };
            }
        }
        if (prepared) this._preparedFileCache.set(docId, prepared);
        return prepared;
    }

    // Plain loop — much faster than Uint8Array.from(str, callback) under Lightning Web Security
    base64ToBytes(b64) {
        const binary = atob(b64);
        const bytes  = new Uint8Array(binary.length);
        for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
        return bytes;
    }

    // Decode image natively via canvas, scale to max 1400px wide, re-encode as JPEG (white background)
    shrinkImageToJpegBase64(b64, ext) {
        return new Promise((resolve, reject) => {
            const img = new Image();
            img.onload = () => {
                const maxWidth = 1400;
                const scale    = img.naturalWidth > maxWidth ? maxWidth / img.naturalWidth : 1;
                const canvas   = document.createElement('canvas');
                canvas.width   = Math.round(img.naturalWidth * scale);
                canvas.height  = Math.round(img.naturalHeight * scale);
                const ctx = canvas.getContext('2d');
                ctx.fillStyle = '#ffffff';
                ctx.fillRect(0, 0, canvas.width, canvas.height);
                ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
                resolve(canvas.toDataURL('image/jpeg', 0.8).split(',')[1]);
            };
            img.onerror = () => reject(new Error('Could not process image for merge.'));
            img.src = `data:image/${ext === 'png' ? 'png' : 'jpeg'};base64,${b64}`;
        });
    }

    getStageNameForDocId(docId) {
        const d = this._documents || {};
        // Dynamic: look up stage name from active stages list
        const activeStages = (this.stages || []).filter(s => s.value !== 'Review');
        const match = activeStages.find(s => d[s.value] === docId);
        return match ? match.label : 'Attachment';
    }

    getStageKeyForDocId(docId) {
        const d = this._documents || {};
        const activeStages = (this.stages || []).filter(s => s.value !== 'Review');
        const match = activeStages.find(s => d[s.value] === docId);
        return match ? match.value : null;
    }

    dispatchMergedChange() {
        const individualDocIds = this._buildIndividualDocIds();

        console.log('[Review] dispatchMergedChange — isCombineEnabled:', this.isCombineEnabled);
        console.log('[Review] dispatchMergedChange — individualDocIds:', JSON.stringify(individualDocIds));
        console.log('[Review] dispatchMergedChange — mergedPdfAttachmentId:', this.mergedPdfAttachmentId);

        this.dispatchEvent(
            new CustomEvent('mergedchange', {
                detail: {
                    mergedPdfAttachmentId: this.isCombineEnabled
                        ? this.mergedPdfAttachmentId
                        : null,
                    isCombineEnabled: this.isCombineEnabled,
                    // FIX: always send individualDocIds so parent always has them
                    individualDocIds: individualDocIds
                }
            })
        );
    }

    showToast(title, message, variant) {
        if (title !== 'Existing Submission Found') return;
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    getErrorMessage(error) {
        if (Array.isArray(error?.body))
            return error.body.map((e) => e.message).join(', ');
        if (typeof error?.body?.message === 'string') return error.body.message;
        if (typeof error?.message === 'string')       return error.message;
        return 'Unknown error';
    }
}