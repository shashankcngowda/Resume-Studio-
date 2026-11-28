import { inlinePreviewUrl } from 'c/rspFilePreview';
import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { loadScript } from 'lightning/platformResourceLoader';
import PDFLib from '@salesforce/resourceUrl/pdflib';

import getCandidateReferences from '@salesforce/apex/CandidateSubmissionController.getCandidateReferences';
import generateCombinedReferencePdf from '@salesforce/apex/CandidateSubmissionController.generateCombinedReferencePdf';
import generateReferencePdf from '@salesforce/apex/CandidateSubmissionController.generateReferencePdf';
import generateReferencePdfNoLink from '@salesforce/apex/CandidateSubmissionController.generateReferencePdfNoLink';
import createInlinePreviewAttachment from '@salesforce/apex/CandidateSubmissionController.createInlinePreviewAttachment';
import getCandidateDocuments from '@salesforce/apex/CandidateSubmissionController.getCandidateDocuments';
import getReferenceDocuments from '@salesforce/apex/CandidateSubmissionController.getReferenceDocuments';
import getDocumentBase64Map from '@salesforce/apex/CandidateSubmissionController.getDocumentBase64Map';
import uploadFile from '@salesforce/apex/CandidateSubmissionController.uploadFile';

const selectionCache = {};

export default class CandidateSubmissionStageReferences extends LightningElement {
    @api stageKey = 'References';
    @api excludedDocumentIds;
    @api mergeReferences = false;
    _candidateId;
    _jobApplicantId;
    _selectedMergedDocId = null;

    @track candidateReferenceRecords = [];
    @track candidateDocuments = [];
    @track referenceDocuments = [];
    @track isLoadingReferences = false;
    @track isLoadingDocuments = false;
    @track isStageFilesCollapsed = false;
    @track isExistingFilesOpen = false;

    // Core selection state
    @track selectedReferenceIds = [];
    @track selectedFileIds = [];

    // Preview state
    @track previewDocTitle = '';
    @track previewUrlState = null;
    @track isPreviewLoading = false;
    @track previewError = null;

    // Merging State
    @track isMergingPdfs = false;

    _isConnected = false;
    previewAttachmentByDoc = {};
    // Local cache: cacheKey (refId|files) → contentDocumentId, prevents duplicate Apex calls
    _refDocCache = {};
    // Per-reference attached file selections: refId → [fileIds] - these get merged into ref's PDF
    _selectedRefFiles = {};
    // Maps refId → previewable docId for switching preview per reference
    _refPreviewDocIds = {};
    
    pdfLibInitialized = false;
    autoMergeDebounceId = null;
    pendingAutoMerge = false;
    lastAutoMergeSignature = null;
    autoMergeRetryCount = 0;

    @api
    get candidateId() {
        return this._candidateId;
    }
    set candidateId(value) {
        this._candidateId = value;
        if (this._isConnected) {
            this.loadCandidateReferenceRecords();
        }
    }

    @api
    get jobApplicantId() {
        return this._jobApplicantId;
    }
    set jobApplicantId(value) {
        this._jobApplicantId = value;
    }

    _submissionRecordId;
    @api
    get submissionRecordId() {
        return this._submissionRecordId;
    }
    set submissionRecordId(value) {
        this._submissionRecordId = value;
    }

    @api
    get selectedDocumentId() {
        return this._selectedMergedDocId;
    }
    set selectedDocumentId(value) {
        this._selectedMergedDocId = value || null;
        const previewId = Array.isArray(this._selectedMergedDocId) ? this._selectedMergedDocId[0] : this._selectedMergedDocId;
        if (previewId && !this.previewUrlState) {
            this.isPreviewLoading = true;
            this.resolvePreviewUrl(previewId).then(url => {
                this.previewUrlState = url;
                this.previewDocTitle = Array.isArray(this._selectedMergedDocId) ? 'Reference Preview (First Item)' : 'Merged References Preview';
                this.isPreviewLoading = false;
            }).catch(() => {
                this.isPreviewLoading = false;
            });
        } else if (!previewId) {
            this.handleClosePreview();
        }
    }

    connectedCallback() {
        this._isConnected = true;
        if (this._candidateId && selectionCache[this._candidateId]) {
            const cached = selectionCache[this._candidateId];
            this.selectedReferenceIds = [...(cached.selectedIds || [])];
            this.selectedFileIds = [...(cached.selectedFileIds || [])];
            this.lastAutoMergeSignature = cached.lastSignature || null;
            this._selectedMergedDocId = cached.mergedDocId || null;
            // Restore ref doc cache so we don't re-generate files already created
            if (cached.refDocCache) {
                this._refDocCache = { ...cached.refDocCache };
            }
        }
        this.loadCandidateReferenceRecords();
        this.loadDocuments();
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
    refreshReferences() {
        this.loadDocuments();
        return this.loadCandidateReferenceRecords();
    }

    get hasReferenceRecords() {
        return this.candidateReferenceRecords && this.candidateReferenceRecords.length > 0;
    }

    get hasDocuments() {
        return this.currentStageDocuments && this.currentStageDocuments.length > 0;
    }

    get hasSelectedReferences() {
        return this.selectedReferenceIds.length > 0 || this.selectedFileIds.length > 0;
    }

    get selectedCountLabel() {
        const count = this.selectedReferenceIds.length + this.selectedFileIds.length;
        return `${count} Selected`;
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
        return this.isStageFilesCollapsed ? 'utility:expand_alt' : 'utility:collapse_all';
    }

    get stageFilesCollapseButtonTitle() {
        return this.isStageFilesCollapsed ? 'Restore Files Panel' : 'Collapse Files Panel';
    }

    get existingFilesChevron() {
        return this.isExistingFilesOpen ? 'utility:chevrondown' : 'utility:chevronright';
    }

    get isPreviewOpen() {
        return !!this.previewUrlState || this.isPreviewLoading || this.isMergingPdfs || this.previewError;
    }

    get previewUrl() {
        return this.previewUrlState || '';
    }

    get currentStageDocuments() {
        const excluded = new Set(this.excludedDocumentIds || []);
        const selectedFileIdsSet = new Set(this.selectedFileIds || []);

        return (this.candidateDocuments || [])
            .filter((doc) => !excluded.has(doc.contentDocumentId))
            .map((doc) => {
                const isSelected = selectedFileIdsSet.has(doc.contentDocumentId);
                const displayTitle = `${doc.title}${doc.extension ? '.' + doc.extension : ''}`;

                let formattedSize = '';
                if (doc.contentSize) {
                    const kb = doc.contentSize / 1024;
                    formattedSize = kb >= 1024 ? `${(kb / 1024).toFixed(1)} MB` : `${Math.round(kb)} KB`;
                }

                let formattedDate = '';
                if (doc.createdDate) {
                    formattedDate = new Date(doc.createdDate).toLocaleDateString('en-US', {
                        month: 'short', day: 'numeric', year: 'numeric'
                    });
                }

                return {
                    ...doc,
                    isSelected,
                    displayTitle,
                    formattedSize,
                    formattedDate,
                    rowClass: isSelected ? 'cs-file-row cs-file-row--selected' : 'cs-file-row',
                    circleClass: isSelected ? 'cs-circle-check cs-circle-check--selected' : 'cs-circle-check'
                };
            });
    }

    async loadCandidateReferenceRecords() {
        if (!this._candidateId) {
            this.candidateReferenceRecords = [];
            this.notifySelectionChange();
            return;
        }

        this.isLoadingReferences = true;
        try {
            const refs = await getCandidateReferences({
                candidateId: this._candidateId,
                jobApplicantId: this._jobApplicantId
            });

            // Load attached reference documents
            const refIds = (refs || []).map(r => r.referenceId);
            if (refIds.length > 0) {
                try {
                    this.referenceDocuments = await getReferenceDocuments({ referenceIds: refIds }) || [];
                } catch(e) {
                    console.error('Error fetching reference documents', e);
                    this.referenceDocuments = [];
                }
            } else {
                this.referenceDocuments = [];
            }

            this.candidateReferenceRecords = (refs || []).map((r) => {
                const displayName = `${r.referenceFirstName || ''} ${r.referenceLastName || ''}`.trim() || 'Unnamed Reference';
                const supervisionRange = r.lengthUnderSupervision || this.formatDateRange(r.supervisionStartDate, r.supervisionEndDate, r.underSupervisionCurrent);
                return {
                    ...r,
                    displayName,
                    supervisionRange,
                    candidatePositionTitleLabel: r.candidatePositionTitle || 'Position not provided',
                    competenceRatingLabel: r.competenceRating || 'Not rated'
                };
            });
            
            this.syncSelectionUI();

            if (this._selectedMergedDocId && this.selectedReferenceIds.length === 0 && this.selectedFileIds.length === 0 && this.candidateReferenceRecords.length > 0) {
                this.selectedReferenceIds = this.candidateReferenceRecords.map(r => r.referenceId);
                this.syncSelectionUI();
            }

            if ((this.selectedReferenceIds.length > 0 || this.selectedFileIds.length > 0) && !this.previewUrlState) {
                this.queueAutoMerge(true);
            }
        } catch (error) {
            this.showToast('Error', `Failed to load references. ${this.getErrorMessage(error)}`, 'error');
            this.candidateReferenceRecords = [];
        } finally {
            this.isLoadingReferences = false;
        }
    }

    async loadDocuments() {
        if (!this._candidateId) {
            this.candidateDocuments = [];
            return;
        }
        this.isLoadingDocuments = true;
        try {
            this.candidateDocuments = await getCandidateDocuments({
                candidateId: this._candidateId,
                jobApplicantId: this._jobApplicantId,
                submissionId: null
            });
            this.syncSelectionUI();
        } catch (error) {
            this.showToast('Error', `Failed to load documents. ${this.getErrorMessage(error)}`, 'error');
        } finally {
            this.isLoadingDocuments = false;
        }
    }

    syncSelectionUI() {
        const selectedRefIds = new Set(this.selectedReferenceIds || []);
        const selectedFileIdsSet = new Set(this.selectedFileIds || []);

        this.candidateReferenceRecords = this.candidateReferenceRecords.map((r) => {
            const isSelected = selectedRefIds.has(r.referenceId);
            const selectedRefFiles = this._selectedRefFiles[r.referenceId] || [];
            
            const attachedFiles = (this.referenceDocuments || []).filter(d => {
                if (d.linkedEntityId !== r.referenceId) return false;
                // In non-merge mode, hide generated reference PDFs from ATTACHED FILES
                // (they are tracked in _refDocCache and will be attached to the submission instead)
                const shouldMerge = this.mergeReferences !== false && this.mergeReferences !== 'false';
                if (!shouldMerge) {
                    // Check if this docId is any cached value in our cache
                    const allCachedDocIds = new Set(Object.values(this._refDocCache || {}));
                    if (allCachedDocIds.has(d.contentDocumentId)) return false;
                }
                return true;
            }).map(doc => {
                // File is selected if it's in the global selectedFileIds OR in this reference's _selectedRefFiles
                const isDocSelected = selectedFileIdsSet.has(doc.contentDocumentId) || selectedRefFiles.includes(doc.contentDocumentId);
                const displayTitle = `${doc.title}${doc.extension ? '.' + doc.extension : ''}`;
                return {
                    ...doc,
                    isSelected: isDocSelected,
                    displayTitle,
                    circleClass: isDocSelected ? 'cs-circle-check cs-circle-check--selected' : 'cs-circle-check',
                    rowClass: isDocSelected ? 'cs-ref-file-row cs-ref-file-row--selected' : 'cs-ref-file-row'
                };
            });

            return {
                ...r,
                isSelected,
                attachedFiles,
                hasAttachedFiles: attachedFiles.length > 0,
                circleClass: isSelected ? 'cs-circle-check cs-circle-check--selected' : 'cs-circle-check',
                rowClass: isSelected ? 'cs-file-card cs-file-card--selected' : 'cs-file-card',
                // Show preview icon on selected refs that have a generated doc
                canPreview: isSelected && !!this._refPreviewDocIds[r.referenceId],
                attachedFileCount: selectedRefFiles.length
            };
        });

        if (this._candidateId) {
            selectionCache[this._candidateId] = {
                selectedIds: [...this.selectedReferenceIds],
                selectedFileIds: [...this.selectedFileIds],
                lastSignature: this.lastAutoMergeSignature,
                mergedDocId: this._selectedMergedDocId,
                // Persist ref doc cache so reconnected component doesn't re-generate
                refDocCache: { ...this._refDocCache }
            };
        }
    }

    formatDateRange(startDate, endDate, isCurrent) {
        const start = startDate ? this.formatDateLabel(startDate) : '';
        if (isCurrent) return start ? `${start} - Current` : 'Current';
        const end = endDate ? this.formatDateLabel(endDate) : '';
        if (start && end) return `${start} - ${end}`;
        return start || end || 'N/A';
    }

    formatDateLabel(value) {
        try {
            const dt = new Date(value);
            if (Number.isNaN(dt.getTime())) return '';
            return dt.toLocaleDateString('en-US', { month: '2-digit', year: 'numeric' });
        } catch (e) {
            return '';
        }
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
                recordId: this._submissionRecordId || this._candidateId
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

    toggleStageFilesPanel() {
        this.isStageFilesCollapsed = !this.isStageFilesCollapsed;
    }

    toggleExistingFiles() {
        this.isExistingFilesOpen = !this.isExistingFilesOpen;
    }

    handleReferenceRowClick(event) {
        const tag = event.target && event.target.tagName ? event.target.tagName.toLowerCase() : '';
        if (tag === 'input' || tag === 'lightning-input' || event.target.closest('.cs-ref-file-row')) return;
        this.handleReferenceRecordSelect(event);
    }



    handleReferenceRecordSelect(event) {
        event.stopPropagation();
        const refId = event.currentTarget?.dataset?.id;
        if (!refId) return;

        const isCurrentlySelected = this.selectedReferenceIds.includes(refId);
        if (!isCurrentlySelected) {
            this.selectedReferenceIds = [...this.selectedReferenceIds, refId];
        } else {
            this.selectedReferenceIds = this.selectedReferenceIds.filter(id => id !== refId);
            // When deselected, clear from cache so it regenerates fresh if re-selected later
            delete this._refDocCache[refId];
        }

        this.syncSelectionUI();
        const shouldMerge = this.mergeReferences !== false && this.mergeReferences !== 'false';
        // For merge mode: force=true (needs fresh merged PDF); For separate mode: force=false (cache handles dedup)
        this.queueAutoMerge(shouldMerge);
    }

    handleAttachmentRowClick(event) {
        event.stopPropagation();
        const docId = event.currentTarget.dataset.id;
        const refId = event.currentTarget.dataset.refId; // set when file is from a reference card
        if (!docId) return;

        const shouldMerge = this.mergeReferences !== false && this.mergeReferences !== 'false';

        if (refId && !shouldMerge) {
            // Non-merge mode: file from a reference card → group it with that reference's PDF
            const current = this._selectedRefFiles[refId] || [];
            const idx = current.indexOf(docId);
            if (idx >= 0) {
                this._selectedRefFiles = { ...this._selectedRefFiles, [refId]: current.filter(id => id !== docId) };
            } else {
                this._selectedRefFiles = { ...this._selectedRefFiles, [refId]: [...current, docId] };
            }
            // Clear cache for this ref so it re-generates with the attached file merged in
            delete this._refDocCache[refId];
        } else {
            // Merge mode or general candidate files → add to flat selectedFileIds
            const isAlreadySelected = this.selectedFileIds.includes(docId);
            if (isAlreadySelected) {
                this.selectedFileIds = this.selectedFileIds.filter(id => id !== docId);
            } else {
                this.selectedFileIds = [...this.selectedFileIds, docId];
            }
        }

        this.syncSelectionUI();
        this.queueAutoMerge(shouldMerge);
    }

    handleClosePreview() {
        this.previewDocTitle = '';
        this.previewUrlState = null;
        this.isPreviewLoading = false;
        this.previewError = null;
    }

    async handleRefPreviewClick(event) {
        event.stopPropagation();
        const refId = event.currentTarget.dataset.id;
        if (!refId) return;
        const docId = this._refPreviewDocIds[refId];
        if (!docId) return;

        this.isPreviewLoading = true;
        const ref = this.candidateReferenceRecords.find(r => r.referenceId === refId);
        this.previewDocTitle = ref ? `Preview: ${ref.displayName}` : 'Reference Preview';
        try {
            this.previewUrlState = await this.resolvePreviewUrl(docId);
        } catch (e) {
            this.previewError = 'Preview failed';
        } finally {
            this.isPreviewLoading = false;
        }
    }

    getMergeSignature() {
        if (this.selectedReferenceIds.length === 0 && this.selectedFileIds.length === 0 && Object.keys(this._selectedRefFiles || {}).length === 0) return '';
        const refPart = [...this.selectedReferenceIds].sort().join(',');
        const filePart = [...this.selectedFileIds].sort().join(',');
        // Include per-ref attached file selections in the signature
        const refFilesPart = Object.entries(this._selectedRefFiles || {})
            .sort(([a], [b]) => a.localeCompare(b))
            .map(([k, v]) => `${k}:${[...v].sort().join('+')}`)
            .join(';');
        return refPart + '|' + filePart + '|' + refFilesPart;
    }

    queueAutoMerge(force = false) {
        const signature = this.getMergeSignature();
        if (!signature) {
            this.previewError = null;
            this.previewUrlState = null;
            this.lastAutoMergeSignature = null;
            this._selectedMergedDocId = null;
            this.notifySelectionChange();
            return;
        }

        if (!force && this.lastAutoMergeSignature === signature && this.previewUrlState) return;
        if (this.isMergingPdfs) {
            this.pendingAutoMerge = true;
            return;
        }

        if (this.autoMergeDebounceId) clearTimeout(this.autoMergeDebounceId);
        const delay = 300 + (this.autoMergeRetryCount * 500); 

        this.autoMergeDebounceId = setTimeout(() => {
            this.autoMergeDebounceId = null;
            this.runAutoMerge(signature);
        }, delay);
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
        } else if (this.previewError && this.autoMergeRetryCount < 3) {
            this.autoMergeRetryCount += 1;
            this.previewError = null; 
            this.queueAutoMerge(true);
        }
        if (this.pendingAutoMerge) {
            this.pendingAutoMerge = false;
            this.queueAutoMerge();
        }
    }

    async handleGenerateMergedPdf() {
        if (this.selectedReferenceIds.length === 0 && this.selectedFileIds.length === 0) return;

        this.isMergingPdfs = true;
        this.isPreviewLoading = true;
        this.previewError = null;
        this.previewUrlState = null;
        
        const shouldMerge = this.mergeReferences !== false && this.mergeReferences !== 'false';
        this.previewDocTitle = shouldMerge ? 'Generating Merged References...' : 'Generating Reference Files...';

        try {
            if (shouldMerge) {
                let summaryDocId = null;
                if (this.selectedReferenceIds.length > 0) {
                    const result = await generateCombinedReferencePdf({
                        referenceIds: this.selectedReferenceIds,
                        contactId: this._candidateId,
                        submissionId: this._submissionRecordId || null
                    });

                    if (!result || !result.contentDocumentId) {
                        throw new Error('Failed to generate combined PDF summary.');
                    }
                    summaryDocId = result.contentDocumentId;
                }

                if (this.selectedFileIds.length > 0) {
                    if (!window.PDFLib && !globalThis.PDFLib) {
                        throw new Error('PDF library is still loading. Please try again.');
                    }

                    const docIdsToFetch = [];
                    if (summaryDocId) docIdsToFetch.push(summaryDocId);
                    docIdsToFetch.push(...this.selectedFileIds);

                    const base64Map = await getDocumentBase64Map({ docIds: docIdsToFetch });
                    if (!base64Map || Object.keys(base64Map).length === 0) {
                        throw new Error('Could not fetch selected PDFs.');
                    }

                    const { PDFDocument } = window.PDFLib || globalThis.PDFLib;
                    const mergedPdf = await PDFDocument.create();

                    for (const docId of docIdsToFetch) {
                        const b64 = base64Map[docId];
                        if (!b64) continue;

                        let ext = 'pdf';
                        if (docId !== summaryDocId) {
                            const fileDoc = this.candidateDocuments.find(d => d.contentDocumentId === docId) || this.referenceDocuments.find(d => d.contentDocumentId === docId);
                            if (fileDoc && fileDoc.extension) ext = fileDoc.extension.toLowerCase();
                        }

                        if (ext === 'pdf') {
                            const pdfBytes = Uint8Array.from(atob(b64), c => c.charCodeAt(0));
                            const pdf = await PDFDocument.load(pdfBytes, { ignoreEncryption: true });
                            const pages = await mergedPdf.copyPages(pdf, pdf.getPageIndices());
                            pages.forEach(p => mergedPdf.addPage(p));
                        } else if (['jpg', 'jpeg', 'png'].includes(ext)) {
                            const imgBytes = Uint8Array.from(atob(b64), c => c.charCodeAt(0));
                            const image = ext === 'png' ? await mergedPdf.embedPng(imgBytes) : await mergedPdf.embedJpg(imgBytes);
                            const imgDims = image.scale(1);
                            const maxWidth = 612; 
                            let drawWidth = imgDims.width;
                            let drawHeight = imgDims.height;
                            if (drawWidth > maxWidth) {
                                const ratio = maxWidth / drawWidth;
                                drawWidth = maxWidth;
                                drawHeight = drawHeight * ratio;
                            }
                            const p = mergedPdf.addPage([drawWidth, drawHeight]);
                            p.drawImage(image, { x: 0, y: 0, width: drawWidth, height: drawHeight });
                        } else {
                            // Throw if unsupported format is selected
                            throw new Error('Only PDFs and JPG/PNG images can be merged. Please unselect other file types.');
                        }
                    }

                    const mergedBase64 = await mergedPdf.saveAsBase64({ dataUri: false });
                    const fileName = 'References_Packet.pdf';
                    const mergedAttachmentId = await uploadFile({
                        base64Data: mergedBase64,
                        filename: fileName,
                        contentType: 'application/pdf',
                        recordId: this._submissionRecordId || this._candidateId
                    });

                    if (!mergedAttachmentId) {
                        throw new Error('Merged PDF was created but could not be saved.');
                    }
                    
                    this._selectedMergedDocId = mergedAttachmentId;
                } else {
                    this._selectedMergedDocId = summaryDocId;
                }

                this.previewUrlState = await this.resolvePreviewUrl(this._selectedMergedDocId);
                this.previewDocTitle = 'Merged References Preview';
            } else {
                // Non-merge mode: generate individual PDFs per reference, using local cache to prevent duplicates
                const generatedPdfIds = [];

                if (this.selectedReferenceIds.length > 0) {
                    if (!window.PDFLib && !globalThis.PDFLib) {
                        throw new Error('PDF library is still loading. Please try again.');
                    }
                    const { PDFDocument } = window.PDFLib || globalThis.PDFLib;

                    // Process each selected reference
                    for (const refId of this.selectedReferenceIds) {
                        const refAttachedFiles = this._selectedRefFiles[refId] || [];
                        const needsMerge = refAttachedFiles.length > 0;
                        const cacheKey = refId + '|' + refAttachedFiles.slice().sort().join('+');

                        if (this._refDocCache[cacheKey]) {
                            // Already generated this exact combination — reuse
                            generatedPdfIds.push(this._refDocCache[cacheKey]);
                            continue;
                        }

                        // Generate the base reference PDF using the no-link variant
                        // so the PDF is NOT attached to the reference record (avoids accumulation in ATTACHED FILES)
                        const refResult = await generateReferencePdfNoLink({
                            referenceId: refId,
                            candidateId: this._candidateId
                        });

                        if (!refResult || !refResult.contentDocumentId) continue;

                        let finalDocId;

                        if (!needsMerge) {
                            // No attached files — use the reference PDF as-is
                            finalDocId = refResult.contentDocumentId;
                            this._refDocCache[cacheKey] = finalDocId;
                        } else {
                            // Merge the reference PDF with its attached files
                            const docIdsToMerge = [refResult.contentDocumentId, ...refAttachedFiles];
                            const base64Map = await getDocumentBase64Map({ docIds: docIdsToMerge });

                            const mergedPdf = await PDFDocument.create();
                            for (const docId of docIdsToMerge) {
                                const b64 = base64Map[docId];
                                if (!b64) continue;

                                let ext = 'pdf';
                                if (docId !== refResult.contentDocumentId) {
                                    const fileDoc = this.referenceDocuments.find(d => d.contentDocumentId === docId);
                                    if (fileDoc && fileDoc.extension) ext = fileDoc.extension.toLowerCase();
                                }

                                if (ext === 'pdf') {
                                    const pdfBytes = Uint8Array.from(atob(b64), c => c.charCodeAt(0));
                                    const pdf = await PDFDocument.load(pdfBytes, { ignoreEncryption: true });
                                    const pages = await mergedPdf.copyPages(pdf, pdf.getPageIndices());
                                    pages.forEach(p => mergedPdf.addPage(p));
                                } else if (['jpg', 'jpeg', 'png'].includes(ext)) {
                                    const imgBytes = Uint8Array.from(atob(b64), c => c.charCodeAt(0));
                                    const image = ext === 'png' ? await mergedPdf.embedPng(imgBytes) : await mergedPdf.embedJpg(imgBytes);
                                    const imgDims = image.scale(1);
                                    const maxWidth = 612;
                                    let drawWidth = imgDims.width, drawHeight = imgDims.height;
                                    if (drawWidth > maxWidth) { const r = maxWidth / drawWidth; drawWidth = maxWidth; drawHeight *= r; }
                                    const p = mergedPdf.addPage([drawWidth, drawHeight]);
                                    p.drawImage(image, { x: 0, y: 0, width: drawWidth, height: drawHeight });
                                }
                            }

                            const mergedBase64 = await mergedPdf.saveAsBase64({ dataUri: false });
                            const refRecord = this.candidateReferenceRecords.find(r => r.referenceId === refId);
                            const refName = refRecord ? refRecord.displayName.replace(/\s+/g, '_') : refId;
                            const combinedDocId = await uploadFile({
                                base64Data: mergedBase64,
                                filename: `Reference_${refName}_combined.pdf`,
                                contentType: 'application/pdf',
                                recordId: this._submissionRecordId || this._candidateId
                            });

                            if (combinedDocId) {
                                finalDocId = combinedDocId;
                                this._refDocCache[cacheKey] = combinedDocId;
                            } else {
                                // Fallback: just use the base ref PDF
                                finalDocId = refResult.contentDocumentId;
                                this._refDocCache[cacheKey] = refResult.contentDocumentId;
                            }
                        }

                        // Store per-ref preview doc ID so user can click to preview each ref
                        this._refPreviewDocIds[refId] = finalDocId;
                        generatedPdfIds.push(finalDocId);
                    }
                }

                const allSelectedDocs = [...generatedPdfIds, ...this.selectedFileIds];

                if (allSelectedDocs.length > 0) {
                    this._selectedMergedDocId = allSelectedDocs;
                    this.previewUrlState = await this.resolvePreviewUrl(allSelectedDocs[0]);
                    const total = allSelectedDocs.length;
                    this.previewDocTitle = total > 1
                        ? `Reference Preview — ${total} separate files generated`
                        : 'Reference Preview';
                } else {
                    this._selectedMergedDocId = null;
                    this.previewUrlState = null;
                }
            }

            this.lastAutoMergeSignature = this.getMergeSignature();
            this.syncSelectionUI();
            this.notifySelectionChange();
        } catch (error) {
            this.previewError = this.getErrorMessage(error);
            this.previewDocTitle = 'Merge Failed';
            this.showToast('Merge Error', `Failed to combine selected references: ${this.previewError}`, 'error');
        } finally {
            this.isMergingPdfs = false;
            this.isPreviewLoading = false;
        }
    }

    notifySelectionChange() {
        // When mergeReferences is false, _selectedMergedDocId is an array.
        // Dispatch the first as selectedDocumentId so the parent tracks stage completion,
        // plus additionalDocumentIds for the rest so all files get attached on save.
        let primaryDocId = null;
        let additionalDocIds = [];
        if (Array.isArray(this._selectedMergedDocId)) {
            primaryDocId = this._selectedMergedDocId[0] || null;
            additionalDocIds = this._selectedMergedDocId.slice(1);
        } else {
            primaryDocId = this._selectedMergedDocId;
        }
        this.dispatchEvent(new CustomEvent('selectionchange', {
            detail: {
                stageKey: this.stageKey,
                selectedDocumentId: primaryDocId,
                additionalDocumentIds: additionalDocIds
            }
        }));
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
        if (this.isMergingPdfs || this.pendingAutoMerge || this.autoMergeDebounceId) {
            this.showToast('Processing', 'Please wait while we finish preparing your references...', 'info');
            while (this.isMergingPdfs || this.pendingAutoMerge || this.autoMergeDebounceId) {
                await new Promise(resolve => setTimeout(resolve, 200));
            }
        }
        return true;
    }
}