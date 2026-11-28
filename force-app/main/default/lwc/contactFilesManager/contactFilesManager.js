import { LightningElement, api, track } from 'lwc';
import { loadScript } from 'lightning/platformResourceLoader';
import getRelatedFiles from '@salesforce/apex/ContactFilesController.getRelatedFiles';
import getFileBase64 from '@salesforce/apex/ContactFilesController.getFileBase64';
import getFilesBase64 from '@salesforce/apex/ContactFilesController.getFilesBase64';
import getRecordDetails from '@salesforce/apex/ContactFilesController.getRecordDetails';
import saveMergedPdf from '@salesforce/apex/ContactFilesController.saveMergedPdf';
import getExistingDocumentVersion from '@salesforce/apex/ContactFilesController.getExistingDocumentVersion';
import searchContacts from '@salesforce/apex/ContactFilesController.searchContacts';
import finalizeSubmission from '@salesforce/apex/ContactFilesController.finalizeSubmission';
import enqueueFinalizeSubmission from '@salesforce/apex/ContactFilesController.enqueueFinalizeSubmission';
import PDF_LIB from '@salesforce/resourceUrl/pdflib';

export default class ContactFilesManager extends LightningElement {
    @api isQuickSubmission = false;
    @api submissionId = null;
    @track saveOption = 'MASTER_ONLY';
    @api recordId;

    @api configuredRelatedLists = '';
    @api previewFields = 'Name,CreatedDate';

    @track groupedData = [];
    @track isLoading = true;
    @track error = null;

    @track selectedRecordId = null;
    @track selectedObjectApiName = null;

    // Right pane mode: 'DEFAULT', 'PREVIEW', or 'SINGLE_PREVIEW'
    @track rightPaneMode = 'DEFAULT';

    @track previewUrl = '';
    @track previewLoading = false;
    @track isMerging = false;
    @track previewFileInfo = null;

    @track checkedFileIds = [];
    lastMergedSelectionHash = null;
    lastMergedVersionId = null;

    mergedPdfBytes = null;
    pdfLibLoaded = false;
    allRawFiles = [];

    _expandedGroups = new Set();
    _expandedRecords = new Set();
    _selectedFiles = new Set();
    @track checkedFileIds = [];

    // ── Submit Modal ──
    @track showSubmitModal = false;
    @track showDownloadDropdown = false;
    @track accountManagerSearch = '';
    @track contactSearchResults = [];
    @track selectedAccountManager = null;
    @track isContactSearching = false;
    _searchTimeout = null;
    @track modalError = null;

    connectedCallback() {
        console.log('[ContactFilesManager] isQuickSubmission:', this.isQuickSubmission);
        if (this.isQuickSubmission) {
            console.log('[ContactFilesManager] Quick Submission mode is ON! Footer should be visible.');
        } else {
            console.log('[ContactFilesManager] Quick Submission mode is OFF! Footer is hidden.');
        }
        if (this.recordId) {
            this.fetchFiles();
        }
        
        // Preload pdf-lib to avoid errors if the component is unmounted during background processing
        if (!this.pdfLibLoaded) {
            loadScript(this, PDF_LIB).then(() => {
                this.pdfLibLoaded = true;
            }).catch(e => console.error('Error preloading pdf-lib:', e));
        }
    }

    @track showSinglePreviewModal = false;
    @track singlePreviewUrl = '';
    @track singlePreviewTitle = '';

    handleExitPreview() {
        this.rightPaneMode = 'DEFAULT';
        this.previewUrl = null;
        this.error = null;
    }

    get selectedFilesList() {
        const list = [];
        if (!this.checkedFileIds) return list;
        let idx = 1;
        for (const id of this.checkedFileIds) {
            const file = this.allRawFiles.find(f => f.contentVersionId === id);
            if (file) {
                list.push({ ...file, sequenceNumber: idx++ });
            }
        }
        return list;
    }

    get hasSelectedFiles() {
        return this.checkedFileIds && this.checkedFileIds.length > 0;
    }

    get checkedCount() {
        return this.checkedFileIds ? this.checkedFileIds.length : 0;
    }

    get isPreviewMode() {
        return this.rightPaneMode === 'PREVIEW';
    }

    get isRightPanePreview() {
        return this.rightPaneMode === 'PREVIEW' || this.rightPaneMode === 'SINGLE_PREVIEW';
    }

    async handleSidebarFilePreview(event) {
        event.stopPropagation();
        const versionId = event.currentTarget.dataset.id;
        if (!versionId) return;

        const file = this.allRawFiles.find(f => f.contentVersionId === versionId);
        if (!file) return;

        this.singlePreviewTitle = file.title;
        
        if (file.isVirtualData) {
            this.singlePreviewUrl = await this._generateVirtualPdfBlobUrl(file);
            this.showSinglePreviewModal = true;
            return;
        }

        const ext = file.fileExtension ? file.fileExtension.toLowerCase() : '';
        let ftype = 'other';
        if (ext === 'pdf') ftype = 'pdf';
        else if (['png', 'jpg', 'jpeg', 'gif', 'bmp', 'svg'].includes(ext)) ftype = 'image';

        this.singlePreviewUrl = `/apex/FilePreview?vid=${versionId}&ftype=${ftype}`;
        this.showSinglePreviewModal = true;
    }

    closeSinglePreviewModal() {
        this.showSinglePreviewModal = false;
        this.singlePreviewUrl = '';
    }

    async fetchFiles() {
        this.isLoading = true;
        this.error = null;
        try {
            const data = await getRelatedFiles({
                contactId: this.recordId,
                configuredRelatedLists: this.configuredRelatedLists || ''
            });
            this.processData(data);
        } catch (err) {
            console.error('[ContactFilesManager] Error fetching files:', err);
            this.error = err.body ? err.body.message : 'Failed to load related files.';
        } finally {
            this.isLoading = false;
        }
    }

    processData(rawGroups) {
        this.allRawFiles = [];
        this._expandedGroups.clear();
        this._expandedRecords.clear();
        this._selectedFiles.clear();
        this.checkedFileIds = [];

        // Auto-expand removed per user request

        this.groupedData = rawGroups.map(group => {
            const isGroupExpanded = this._expandedGroups.has(group.groupName);
            const groupLabel = group.groupLabel || group.groupName;
            const records = (group.records || []).filter(rec => rec.recordId !== this.submissionId).map(rec => {
                const isRecordExpanded = this._expandedRecords.has(rec.recordId);
                const recName = rec.recordName || rec.recordId;
                const sourceName = `${groupLabel} › ${recName}`;
                const processedFiles = (rec.files || []).map(file => {
                    const enriched = {
                        ...file,
                        iconName: this._getIconName(file.fileExtension),
                        formattedSize: this._formatBytes(file.contentSize),
                        sourceName,
                        groupLabel,
                        isChecked: false
                    };
                    this.allRawFiles.push(enriched);
                    return enriched;
                });

                if (group.groupName !== 'Contact') {
                    const virtualFile = {
                        contentVersionId: `VIRTUAL_RECORD_${rec.recordId}`,
                        contentDocumentId: `VIRTUAL_DOC_${rec.recordId}`,
                        title: `📄 ${recName} - Data`,
                        fileExtension: 'pdf',
                        iconName: 'doctype:pdf',
                        formattedSize: 'Auto-gen',
                        sourceName,
                        groupLabel,
                        isChecked: false,
                        isVirtualData: true,
                        recordId: rec.recordId,
                        objectApiName: rec.objectApiName,
                        recordName: recName
                    };
                    processedFiles.unshift(virtualFile);
                    this.allRawFiles.push(virtualFile);
                }

                return {
                    recordId: rec.recordId,
                    objectApiName: rec.objectApiName,
                    recordName: recName,
                    files: processedFiles,
                    fileCount: processedFiles.length,
                    hasFiles: processedFiles.length > 0,
                    isExpanded: isRecordExpanded,
                    recordAccordionIcon: isRecordExpanded ? 'utility:chevrondown' : 'utility:chevronright',
                    rowClass: 'cfm-record-item'
                };
            });
            
            const totalGroupFiles = records.reduce((sum, r) => sum + r.fileCount, 0);

            return {
                groupName: group.groupName,
                groupLabel,
                fileCount: totalGroupFiles,
                records,
                hasRecords: records.length > 0,
                isExpanded: isGroupExpanded,
                accordionIcon: isGroupExpanded ? 'utility:chevrondown' : 'utility:chevronright',
                isAllSelected: false
            };
        });

        // Sort: groups with files first (descending by count), then 0s at bottom
        this.groupedData.sort((a, b) => {
            if (a.fileCount > 0 && b.fileCount === 0) return -1;
            if (a.fileCount === 0 && b.fileCount > 0) return 1;
            return b.fileCount - a.fileCount;
        });

        // All groups remain collapsed by default
        this._expandedGroups.clear();
        this._expandedRecords.clear();

        // Auto-select latest (first) real PDF file from each group that has files
        for (const group of this.groupedData) {
            if (group.fileCount === 0) continue;
            for (const rec of group.records) {
                const latestPdf = rec.files.find(f =>
                    f.fileExtension && f.fileExtension.toLowerCase() === 'pdf' && !f.isVirtualData
                );
                if (latestPdf) {
                    this._selectedFiles.add(latestPdf.contentVersionId);
                    if (!this.checkedFileIds.includes(latestPdf.contentVersionId)) {
                        this.checkedFileIds.push(latestPdf.contentVersionId);
                    }
                    break; // only latest per group
                }
            }
        }

        // Update reactivity to reflect selections
        this._updateReactivity();

        // Select first record with files for right pane
        for (const group of this.groupedData) {
            if (group.records.length > 0) {
                this._selectRecord(group.records[0].recordId);
                break;
            }
        }
    }

    // ──────────────────────────────
    // Interaction Handlers
    // ──────────────────────────────

    handleSelectAllGroup(event) {
        event.stopPropagation();
        const groupName = event.currentTarget.dataset.name;
        const checked = event.target.checked;
        const group = this.groupedData.find(g => g.groupName === groupName);
        if (!group) return;

        for (const rec of group.records) {
            for (const file of rec.files) {
                if (checked) {
                    this._selectedFiles.add(file.contentVersionId);
                    if (!this.checkedFileIds.includes(file.contentVersionId)) {
                        this.checkedFileIds.push(file.contentVersionId);
                    }
                } else {
                    this._selectedFiles.delete(file.contentVersionId);
                    this.checkedFileIds = this.checkedFileIds.filter(id => id !== file.contentVersionId);
                }
            }
        }
        this._updateReactivity();
    }

    handleSelectAllRecord(event) {
        event.stopPropagation();
        const recordId = event.currentTarget.dataset.id;
        const checked = event.target.checked;

        for (const group of this.groupedData) {
            const rec = group.records.find(r => r.recordId === recordId);
            if (rec) {
                for (const file of rec.files) {
                    if (checked) {
                        this._selectedFiles.add(file.contentVersionId);
                        if (!this.checkedFileIds.includes(file.contentVersionId)) {
                            this.checkedFileIds.push(file.contentVersionId);
                        }
                    } else {
                        this._selectedFiles.delete(file.contentVersionId);
                        this.checkedFileIds = this.checkedFileIds.filter(id => id !== file.contentVersionId);
                    }
                }
                break;
            }
        }
        this._updateReactivity();
    }

    toggleGroup(event) {
        const name = event.currentTarget.dataset.name;
        if (this._expandedGroups.has(name)) this._expandedGroups.delete(name);
        else this._expandedGroups.add(name);
        this._updateReactivity();
    }

    toggleRecord(event) {
        event.stopPropagation();
        const id = event.currentTarget.dataset.id;
        if (this._expandedRecords.has(id)) this._expandedRecords.delete(id);
        else this._expandedRecords.add(id);
        this._updateReactivity();
    }

    handleRecordSelect(event) {
        const id = event.currentTarget.dataset.id;
        this._selectRecord(id);
    }

    handleDeselectAll() {
        this.checkedFileIds = [];
    }

    handleFileCheckboxChange(event) {
        const versionId = event.target.dataset.id;
        const checked = event.target.checked;
        if (checked) {
            this._selectedFiles.add(versionId);
            if (!this.checkedFileIds.includes(versionId)) {
                this.checkedFileIds.push(versionId);
            }
        } else {
            this._selectedFiles.delete(versionId);
            this.checkedFileIds = this.checkedFileIds.filter(id => id !== versionId);
        }
        this._updateReactivity();
    }

    handleRemoveSelected(event) {
        const versionId = event.currentTarget.dataset.id;
        this._selectedFiles.delete(versionId);
        this.checkedFileIds = this.checkedFileIds.filter(id => id !== versionId);
        this._updateReactivity();
    }

    async handleFileClick(event) {
        event.stopPropagation();
        const versionId = event.currentTarget.dataset.id;
        if (!versionId) return;

        const file = this.allRawFiles.find(f => f.contentVersionId === versionId);
        if (file) {
            await this._previewFile(file);
        }
    }

    async _previewFile(file) {
        if (!file) return;

        this.mergedPdfBytes = null;
        this.error = null;
        this.previewUrl = '';
        this.previewLoading = true;
        this.rightPaneMode = 'SINGLE_PREVIEW';

        try {
            const ext = file.fileExtension ? file.fileExtension.toLowerCase() : '';

            // Set preview info bar
            this.previewFileInfo = {
                title: file.title,
                sourceName: file.sourceName,
                iconName: file.iconName
            };

            if (file.isVirtualData) {
                const title = file.recordName ? `${file.recordName} - Data` : 'Virtual_Data';
                
                // 1. Check if it already exists to save time
                try {
                    const existingVid = await getExistingDocumentVersion({
                        linkedEntityId: file.recordId,
                        title: title
                    });
                    if (existingVid) {
                        this.previewUrl = `/apex/FilePreview?vid=${existingVid}&ftype=pdf`;
                        return;
                    }
                } catch(e) {
                    console.warn('Error checking existing doc, generating new one...', e);
                }

                // 2. Generate and Save if not found
                const b64 = await this._generateVirtualPdfB64(file);
                const cvId = await saveMergedPdf({
                    base64Data: b64,
                    linkedEntityId: file.recordId,
                    title: title
                });
                this.previewUrl = `/apex/FilePreview?vid=${cvId}&ftype=pdf`;
                return;
            }

            let ftype = 'other';
            if (ext === 'pdf') ftype = 'pdf';
            else if (['png', 'jpg', 'jpeg', 'gif', 'bmp', 'svg'].includes(ext)) ftype = 'image';

            this.previewUrl = `/apex/FilePreview?vid=${file.contentVersionId}&ftype=${ftype}`;
        } catch (err) {
            console.error('[ContactFilesManager] Error loading preview:', err);
            this.error = 'Failed to load preview.';
        } finally {
            this.previewLoading = false;
        }
    }

    draggedId = null;

    handleDragStart(event) {
        this.draggedId = event.currentTarget.dataset.id;
        event.currentTarget.classList.add('cfm-dragging');
        event.dataTransfer.effectAllowed = 'move';
    }

    handleDragOver(event) {
        event.preventDefault(); // necessary to allow drop
        event.dataTransfer.dropEffect = 'move';
        return false;
    }

    handleDragEnter(event) {
        event.preventDefault();
        event.currentTarget.classList.add('cfm-drag-over');
    }

    handleDragLeave(event) {
        event.currentTarget.classList.remove('cfm-drag-over');
    }

    handleDrop(event) {
        event.stopPropagation();
        event.preventDefault();
        event.currentTarget.classList.remove('cfm-drag-over');
        
        const targetId = event.currentTarget.dataset.id;
        if (this.draggedId && this.draggedId !== targetId) {
            const draggedIndex = this.checkedFileIds.indexOf(this.draggedId);
            const targetIndex = this.checkedFileIds.indexOf(targetId);
            
            if (draggedIndex > -1 && targetIndex > -1) {
                // reorder
                const temp = this.checkedFileIds.splice(draggedIndex, 1)[0];
                this.checkedFileIds.splice(targetIndex, 0, temp);
                
                this.checkedFileIds = [...this.checkedFileIds]; // trigger reactivity
                this._updateReactivity();
                
                // Regenerate preview
                if (this.isPreviewMode) {
                    this.handleMergePreview();
                }
            }
        }
        this.draggedId = null;
        const dragEls = this.template.querySelectorAll('.cfm-dragging');
        if(dragEls) {
            dragEls.forEach(el => el.classList.remove('cfm-dragging'));
        }
    }

    _updateReactivity() {
        this.groupedData = this.groupedData.map(g => {
            const isGroupExpanded = this._expandedGroups.has(g.groupName);
            const records = g.records.map(rec => {
                const isRecordExpanded = this._expandedRecords.has(rec.recordId);
                const files = rec.files.map(f => ({
                    ...f,
                    isChecked: this._selectedFiles.has(f.contentVersionId)
                }));
                const isRecordAllSelected = files.length > 0 && files.every(f => f.isChecked);
                return {
                    ...rec,
                    files,
                    isExpanded: isRecordExpanded,
                    recordAccordionIcon: isRecordExpanded ? 'utility:chevrondown' : 'utility:chevronright',
                    isRecordAllSelected
                };
            });
            const allGroupFiles = records.flatMap(r => r.files);
            const isAllSelected = allGroupFiles.length > 0 && allGroupFiles.every(f => f.isChecked);
            return {
                ...g,
                records,
                isExpanded: isGroupExpanded,
                accordionIcon: isGroupExpanded ? 'utility:chevrondown' : 'utility:chevronright',
                isAllSelected
            };
        });
    }

    async _selectRecord(recordId) {
        this.selectedRecordId = recordId;

        this.groupedData = this.groupedData.map(group => ({
            ...group,
            records: group.records.map(rec => ({
                ...rec,
                rowClass: rec.recordId === recordId ? 'cfm-record-item active' : 'cfm-record-item'
            }))
        }));

        let fileToPreview = null;
        for (const group of this.groupedData) {
            const found = group.records.find(r => r.recordId === recordId);
            if (found) {
                this.selectedObjectApiName = found.objectApiName;
                if (found.files && found.files.length > 0) {
                    fileToPreview = found.files.find(f => f.isVirtualData) || found.files[0];
                }
                break;
            }
        }

        if (fileToPreview) {
            await this._previewFile(fileToPreview);
        } else {
            this.rightPaneMode = 'DEFAULT';
        }
    }

    // ──────────────────────────────
    // Merge Logic
    // ──────────────────────────────

    
    handleSaveOptionChange(event) {
        this.saveOption = event.target.value;
    }

    handleFinalSubmit() {
        this.isMerging = true;
        this.modalError = null;
        
        const targetId = this.submissionId || this.recordId;
        const accMgrId = this.selectedAccountManager ? this.selectedAccountManager.id : null;
        const saveOpt = this.saveOption;

        // Close the modal and notify parent IMMEDIATELY so UI doesn't freeze
        this.closeSubmitModal();
        this.dispatchEvent(new CustomEvent('submit'));

        // Run the heavy PDF merge and network upload in the background
        setTimeout(async () => {
            try {
                // 1. Merge PDFs locally
                const result = await this._doMerge(true);
                if (!result) {
                    console.error('Background PDF merge failed');
                    return;
                }

                const { masterBytes, catBytesList } = result;

                // 2. Prepare Base64 data
                const masterB64 = this._uint8ArrayToB64(masterBytes);
                const categoriesB64List = [];
                
                if (saveOpt === 'ALL_CATEGORIES') {
                    for (const cat of catBytesList) {
                        categoriesB64List.push({
                            title: cat.title,
                            base64: this._uint8ArrayToB64(cat.bytes)
                        });
                    }
                }

                // 3. Send all data to Apex Queueable
                enqueueFinalizeSubmission({
                    targetId: targetId,
                    submissionId: this.submissionId,
                    accountManagerId: accMgrId,
                    masterB64: masterB64,
                    categoriesList: categoriesB64List
                }).catch(err => {
                    console.error('Background submission error', err);
                });

            } catch (err) {
                console.error('Final submit background error:', err);
            }
        }, 50);
    }

    handleCancel() {
        this.dispatchEvent(new CustomEvent('cancel'));
    }

    // ── Submit Modal handlers ──
    openSubmitModal() {
        this.showDownloadDropdown = false;
        this.showSubmitModal = true;
    }

    closeSubmitModal() {
        this.showSubmitModal = false;
        this.accountManagerSearch = '';
        this.contactSearchResults = [];
        this.selectedAccountManager = null;
        this.modalError = null;
    }

    toggleDownloadDropdown(event) {
        event.stopPropagation();
        this.showDownloadDropdown = !this.showDownloadDropdown;
    }

    handleAccountManagerSearch(event) {
        this.accountManagerSearch = event.target.value;
        this.contactSearchResults = [];
        if (this.accountManagerSearch.length < 2) return;
        clearTimeout(this._searchTimeout);
        this.isContactSearching = true;
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._searchTimeout = setTimeout(async () => {
            try {
                const results = await searchContacts({ searchTerm: this.accountManagerSearch });
                this.contactSearchResults = results;
            } catch (e) {
                console.error('Contact search error:', e);
            } finally {
                this.isContactSearching = false;
            }
        }, 300);
    }

    selectAccountManager(event) {
        const id = event.currentTarget.dataset.id;
        const name = event.currentTarget.dataset.name;
        this.selectedAccountManager = { id, name };
        this.accountManagerSearch = '';
        this.contactSearchResults = [];
    }

    clearAccountManager() {
        this.selectedAccountManager = null;
        this.accountManagerSearch = '';
        this.contactSearchResults = [];
    }

    async _buildVirtualPdfDoc(files) {
        if (!this.pdfLibLoaded) {
            await loadScript(this, PDF_LIB);
            this.pdfLibLoaded = true;
        }
        const { PDFDocument, rgb, StandardFonts } = window.PDFLib;
        const doc = await PDFDocument.create();
        const fontBold = await doc.embedFont(StandardFonts.HelveticaBold);
        const fontReg = await doc.embedFont(StandardFonts.Helvetica);

        let page = doc.addPage([595.28, 841.89]);
        const { width, height } = page.getSize();
        
        let currentY = height - 60; // Start near top
        const marginX = 40;
        const boxWidth = width - (marginX * 2);
        
        for (const file of files) {
            const details = await getRecordDetails({
                recordId: file.recordId,
                objectApiName: file.objectApiName,
                fields: this.previewFields
            });

            // Calculate height needed for this record block
            const rows = Math.ceil(details.length / 2);
            const rowHeight = 40;
            const headerHeight = 30;
            const blockHeight = headerHeight + (rows * rowHeight) + 20;

            // If it doesn't fit on this page, start a new one
            if (currentY - blockHeight < 50) {
                page = doc.addPage([595.28, 841.89]);
                currentY = height - 60;
            }

            // Draw Dark Header Bar
            page.drawRectangle({
                x: marginX, y: currentY - headerHeight,
                width: boxWidth, height: headerHeight,
                color: rgb(15/255, 23/255, 42/255) // Dark navy
            });

            const headerText = `${file.groupLabel} • Candidate: ${file.recordName || 'Record'}`;
            page.drawText(headerText.toUpperCase(), {
                x: marginX + 15, y: currentY - 20, size: 9, font: fontBold, color: rgb(1, 1, 1)
            });

            currentY -= headerHeight;

            // Draw Fields Box (Border)
            page.drawRectangle({
                x: marginX, y: currentY - (rows * rowHeight) - 5,
                width: boxWidth, height: (rows * rowHeight) + 5,
                borderColor: rgb(226/255, 232/255, 240/255),
                borderWidth: 1,
                color: rgb(1, 1, 1) // White background
            });

            let isLeftColumn = true;
            let tempY = currentY;

            for (let i = 0; i < details.length; i++) {
                const detail = details[i];
                const xPos = isLeftColumn ? marginX + 15 : marginX + (boxWidth / 2) + 15;
                
                // Draw Label
                page.drawText((detail.label || '').toUpperCase(), { 
                    x: xPos, y: tempY - 18, size: 7.5, font: fontBold, color: rgb(100/255, 116/255, 139/255) 
                });
                
                // Draw Value
                const valueStr = detail.value ? String(detail.value) : '-';
                page.drawText(valueStr, { 
                    x: xPos, y: tempY - 30, size: 9, font: fontBold, color: rgb(15/255, 23/255, 42/255) 
                });

                if (!isLeftColumn) {
                    tempY -= rowHeight;
                    // Draw horizontal divider line if not the last row
                    if (i < details.length - 1) { 
                        page.drawLine({
                            start: { x: marginX, y: tempY },
                            end: { x: marginX + boxWidth, y: tempY },
                            thickness: 1, color: rgb(241/255, 245/255, 249/255)
                        });
                    }
                }
                isLeftColumn = !isLeftColumn;
            }
            // Draw center vertical divider line
            page.drawLine({
                start: { x: marginX + (boxWidth / 2), y: currentY - 5 },
                end: { x: marginX + (boxWidth / 2), y: currentY - (rows * rowHeight) - 5 },
                thickness: 1, color: rgb(241/255, 245/255, 249/255)
            });

            currentY -= (rows * rowHeight) + 30; // Move down for the next record
        }

        const pages = doc.getPages();
        for (const p of pages) {
            p.drawRectangle({ x: 0, y: height - 10, width: width, height: 10, color: rgb(29/255, 78/255, 143/255) });
            p.drawText('Generated by Resume Studio Pro', { x: 50, y: 30, size: 9, font: fontReg, color: rgb(148/255, 163/255, 184/255) });
        }
        return doc;
    }

    async _generateVirtualPdfB64(file) {
        const doc = await this._buildVirtualPdfDoc([file]);
        const pdfBytes = await doc.save();
        return this._uint8ArrayToB64(pdfBytes);
    }

    async _doMergeCategories(pdfFiles, base64Map) {
        const { PDFDocument, rgb, StandardFonts } = window.PDFLib;
        const categories = [];
        const categoryMap = new Map();

        for (const f of pdfFiles) {
            if (!categoryMap.has(f.groupLabel)) {
                const groupObj = { groupLabel: f.groupLabel, files: [] };
                categories.push(groupObj);
                categoryMap.set(f.groupLabel, groupObj);
            }
            categoryMap.get(f.groupLabel).files.push(f);
        }

        const categoryResults = [];
        for (const cat of categories) {
            const mergedCat = await PDFDocument.create();
            const fontBold = await mergedCat.embedFont(StandardFonts.HelveticaBold);
            
            const virtualFiles = cat.files.filter(f => f.isVirtualData);
            const realFiles = cat.files.filter(f => !f.isVirtualData);

            if (virtualFiles.length > 0) {
                const vDoc = await this._buildVirtualPdfDoc(virtualFiles);
                const pages = await mergedCat.copyPages(vDoc, vDoc.getPageIndices());
                pages.forEach(p => mergedCat.addPage(p));
            }

            for (const file of realFiles) {
                const b64 = base64Map[file.contentVersionId];
                if (!b64) continue;
                const bytes = this._b64ToUint8Array(b64);
                const doc = await PDFDocument.load(bytes);
                const pages = await mergedCat.copyPages(doc, doc.getPageIndices());
                pages.forEach(p => mergedCat.addPage(p));
            }

            // Draw Category Header (Blue bar) but NO page numbers yet
            const catPages = mergedCat.getPages();
            catPages.forEach(p => {
                const { width, height } = p.getSize();
                const headerHeight = 36;
                p.drawRectangle({
                    x: 0, y: height - headerHeight, width: width, height: headerHeight, color: rgb(244/255, 248/255, 255/255)
                });
                p.drawRectangle({
                    x: 0, y: height - headerHeight, width: width, height: 1, color: rgb(219/255, 234/255, 254/255)
                });
                p.drawText(`DOCUMENT: ${cat.groupLabel.toUpperCase()}`, {
                    x: 20, y: height - 22, size: 10, font: fontBold, color: rgb(29/255, 78/255, 143/255)
                });
            });

            categoryResults.push({ groupLabel: cat.groupLabel, doc: mergedCat });
        }
        return categoryResults;
    }

    async _addPageNumbers(doc) {
        const { rgb, StandardFonts } = window.PDFLib;
        const fontReg = await doc.embedFont(StandardFonts.Helvetica);
        const pages = doc.getPages();
        const totalPages = pages.length;
        let pageNum = 1;
        pages.forEach(p => {
            const { width, height } = p.getSize();
            const pageText = `Page ${pageNum} of ${totalPages}`;
            const textWidth = fontReg.widthOfTextAtSize(pageText, 10);
            p.drawText(pageText, {
                x: width - textWidth - 20, y: height - 22, size: 10, font: fontReg, color: rgb(100/255, 116/255, 139/255)
            });
            pageNum++;
        });
    }

    async _doMerge(returnCategories = false) {
        this.isMerging = true;
        this.error = null;
        try {
            const pdfFiles = this.selectedFilesList;
            if (!pdfFiles || pdfFiles.length === 0) return null;

            if (!this.pdfLibLoaded) {
                await loadScript(this, PDF_LIB);
                this.pdfLibLoaded = true;
            }

            const { PDFDocument } = window.PDFLib;
            const realPdfIds = pdfFiles.filter(f => !f.isVirtualData).map(f => f.contentVersionId);
            let base64Map = {};
            if (realPdfIds.length > 0) {
                const fetchPromises = realPdfIds.map(async (vid) => {
                    const b64 = await getFileBase64({ contentVersionId: vid });
                    return { vid, b64 };
                });
                const results = await Promise.all(fetchPromises);
                results.forEach(r => { if(r.b64) base64Map[r.vid] = r.b64; });
            }

            const categoryResults = await this._doMergeCategories(pdfFiles, base64Map);

            const masterDoc = await PDFDocument.create();
            for (const cat of categoryResults) {
                const pages = await masterDoc.copyPages(cat.doc, cat.doc.getPageIndices());
                pages.forEach(p => masterDoc.addPage(p));
            }

            await this._addPageNumbers(masterDoc);
            const masterBytes = await masterDoc.save();

            if (returnCategories) {
                const catBytesList = [];
                for (const cat of categoryResults) {
                    await this._addPageNumbers(cat.doc);
                    catBytesList.push({ title: cat.groupLabel, bytes: await cat.doc.save() });
                }
                return { masterBytes, catBytesList };
            }

            return masterBytes;
        } catch (err) {
            console.error('[ContactFilesManager] Merge error:', err);
            this.error = 'Failed to generate PDF. ' + (err.message || '');
            return null;
        }
    }

async handleMergePreview() {
        this.isMerging = true;
        this.error = null;

        try {
            const currentHash = this.checkedFileIds.join(',');
            if (this.lastMergedSelectionHash === currentHash && this.lastMergedVersionId) {
                // Instantly preview the already merged document
                this.previewUrl = `/apex/FilePreview?vid=${this.lastMergedVersionId}&ftype=pdf`;
                this.previewFileInfo = {
                    title: 'Merged Document',
                    sourceName: `${this._selectedFiles.size} files merged`,
                    iconName: 'doctype:pdf'
                };
                this.rightPaneMode = 'PREVIEW';
                this.previewLoading = false;
                this.isMerging = false;
                return;
            }

            const mergedBytes = await this._doMerge(false);
            if (!mergedBytes) { this.isMerging = false; return; }

            // Convert to base64 and save as ContentVersion
            const mergedB64 = this._uint8ArrayToB64(mergedBytes);
            const cvId = await saveMergedPdf({
                base64Data: mergedB64,
                linkedEntityId: this.recordId,
                title: 'Merged_Documents'
            });

            this.lastMergedSelectionHash = currentHash;
            this.lastMergedVersionId = cvId;

            // Preview via VF page
            this.previewUrl = `/apex/FilePreview?vid=${cvId}&ftype=pdf`;
            this.previewFileInfo = {
                title: 'Merged Document',
                sourceName: `${this._selectedFiles.size} files merged`,
                iconName: 'doctype:pdf'
            };
            this.rightPaneMode = 'PREVIEW';
            this.previewLoading = false;

        } catch (err) {
            console.error('[ContactFilesManager] Merge preview error:', err);
            this.error = 'An error occurred during PDF merge preview.';
        } finally {
            this.isMerging = false;
        }
    }

    async handleMergeDownload() {
        this.isMerging = true;
        this.error = null;

        try {
            const currentHash = this.checkedFileIds.join(',');
            if (this.lastMergedSelectionHash === currentHash && this.lastMergedBytes) {
                this._triggerDownload(this.lastMergedBytes, 'Merged_Documents.pdf', 'application/pdf');
                this.isMerging = false;
                return;
            }

            const mergedBytes = await this._doMerge(false);
            if (!mergedBytes) { this.isMerging = false; return; }
            
            this.lastMergedSelectionHash = currentHash;
            this.lastMergedBytes = mergedBytes;
            
            this._triggerDownload(mergedBytes, 'Merged_Documents.pdf', 'application/pdf');
        } catch (err) {
            console.error('[ContactFilesManager] Merge download error:', err);
            this.error = 'An error occurred during PDF merge.';
        } finally {
            this.isMerging = false;
        }
    }

    // ──────────────────────────────
    // Getters
    // ──────────────────────────────

    get isDataMode() { return this.rightPaneMode === 'DATA'; }
    get isPreviewMode() { return this.rightPaneMode === 'PREVIEW'; }

    get selectedRecord() {
        if (!this.selectedRecordId) return null;
        for (const group of this.groupedData) {
            const rec = group.records.find(r => r.recordId === this.selectedRecordId);
            if (rec) return rec;
        }
        return null;
    }

    get isDataEmpty() {
        return !this.isLoading && this.groupedData.length === 0;
    }

    get masterOnlyCardClass() {
        return this.saveOption === 'MASTER_ONLY'
            ? 'cfm-option-card cfm-option-card-selected'
            : 'cfm-option-card';
    }

    get allCategoriesCardClass() {
        return this.saveOption === 'ALL_CATEGORIES'
            ? 'cfm-option-card cfm-option-card-selected'
            : 'cfm-option-card';
    }

    get showContactResults() {
        return this.accountManagerSearch && this.accountManagerSearch.length >= 2;
    }

    get noContactsFound() {
        return !this.isContactSearching
            && this.contactSearchResults.length === 0
            && this.accountManagerSearch.length >= 2;
    }

    get fieldsArray() {
        if (!this.previewFields) return ['Name', 'CreatedDate'];
        return this.previewFields.split(',').map(f => f.trim()).filter(Boolean);
    }

    // (Duplicate getters removed)

    // ──────────────────────────────
    // Util
    // ──────────────────────────────

    _getIconName(ext) {
        const e = (ext || '').toLowerCase();
        if (e === 'pdf')                        return 'doctype:pdf';
        if (['doc', 'docx'].includes(e))        return 'doctype:word';
        if (['xls', 'xlsx'].includes(e))        return 'doctype:excel';
        if (['ppt', 'pptx'].includes(e))        return 'doctype:ppt';
        if (['png', 'jpg', 'jpeg', 'gif'].includes(e)) return 'doctype:image';
        if (e === 'txt')                         return 'doctype:txt';
        return 'doctype:unknown';
    }

    _formatBytes(bytes, dec = 1) {
        if (!+bytes) return '0 Bytes';
        const k = 1024;
        const sizes = ['Bytes', 'KB', 'MB', 'GB', 'TB'];
        const i = Math.floor(Math.log(bytes) / Math.log(k));
        return `${parseFloat((bytes / Math.pow(k, i)).toFixed(dec))} ${sizes[i]}`;
    }

    _b64ToUint8Array(base64) {
        const bin = window.atob(base64);
        const bytes = new Uint8Array(bin.length);
        for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
        return bytes;
    }

    _uint8ArrayToB64(uint8Array) {
        let binary = '';
        const len = uint8Array.byteLength;
        for (let i = 0; i < len; i++) {
            binary += String.fromCharCode(uint8Array[i]);
        }
        return window.btoa(binary);
    }

    _triggerDownload(data, filename, type) {
        const blob = new Blob([data], { type });
        const url = URL.createObjectURL(blob);
        const a = document.createElement('a');
        a.href = url;
        a.download = filename;
        document.body.appendChild(a);
        a.click();
        setTimeout(() => { document.body.removeChild(a); URL.revokeObjectURL(url); }, 0);
    }
}