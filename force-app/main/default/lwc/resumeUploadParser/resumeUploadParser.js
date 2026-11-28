import { LightningElement, api, track } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { loadScript } from 'lightning/platformResourceLoader';
import mammothScript         from '@salesforce/resourceUrl/mammoth';
import { extractPdfText, isPdfFile } from 'c/pdfTextExtractor';
import { extractDocText, isZipFile } from 'c/docTextExtractor';
import { ocrImage, ocrPdf, isImageFile } from 'c/ocrTextExtractor';

// Fewer than this many letters means the PDF has no real text layer (scanned / image-only)
const MIN_PDF_TEXT_LETTERS = 50;
function hasReadableText(text) {
    return !!text && text.replace(/[^A-Za-z]/g, '').length >= MIN_PDF_TEXT_LETTERS;
}
import getContactFiles       from '@salesforce/apex/ResumeParserController.getContactFiles';
import getFileContent        from '@salesforce/apex/ResumeParserController.getFileContent';
import parseResume           from '@salesforce/apex/ResumeParserController.parseResume';
import saveUploadedFile      from '@salesforce/apex/ResumeParserController.saveUploadedFile';
import getCandidateDocuments from '@salesforce/apex/CandidateSubmissionController.getCandidateDocuments';
import findDuplicateCandidate  from '@salesforce/apex/ResumeParserController.findDuplicateCandidate';

// Formats YYYY-MM-DD or YYYY-MM to MM/DD/YYYY or MM/YYYY; leaves year-only and keywords unchanged
// Hides the day when it is '01' (start-date default) OR the last day of the month (end-date default)
function formatDateUSA(raw) {
    if (!raw) return '';
    const t = String(raw).trim();
    if (/^present$/i.test(t) || /^current$/i.test(t)) return t;

    // Returns true if the day is the last day of its month
    const isLastDay = (d, m, y) =>
        parseInt(d, 10) === new Date(parseInt(y, 10), parseInt(m, 10), 0).getDate();

    // YYYY-MM-DD -> MM/YYYY (if day=01 or last day) or MM/DD/YYYY
    if (/^\d{4}-\d{2}-\d{2}$/.test(t)) {
        const [y, m, d] = t.split('-');
        if (d === '01' || isLastDay(d, m, y)) return `${m}/${y}`;
        return `${m}/${d}/${y}`;
    }
    // YYYY-MM -> MM/YYYY
    if (/^\d{4}-\d{2}$/.test(t)) {
        const [y, m] = t.split('-');
        return `${m}/${y}`;
    }
    // Already stored as MM/DD/YYYY -> strip day if 01 or last day
    if (/^\d{2}\/\d{2}\/\d{4}$/.test(t)) {
        const [m, d, y] = t.split('/');
        if (d === '01' || isLastDay(d, m, y)) return `${m}/${y}`;
        return t;
    }
    return t;
}

export default class ResumeUploadParser extends NavigationMixin(LightningElement) {
    _recordId;
    @api
    get recordId() { return this._recordId; }
    set recordId(value) {
        this._recordId = value;
        if (this.isInline && this._recordId) this.loadExistingFiles();
    }
    @api isInline      = false;
    @api inlinePreview = false;
    @api hideParsedResult = false;

    @track duplicateContact         = null;
    @track hasDuplicate             = false;
    @track isModalOpen              = false;
    @track isLoadingFiles           = false;
    @track existingFiles            = [];
    @track selectedExistingFileId   = null;
    @track selectedFileName         = '';
    @track uploadedFileBase64       = '';
    @track uploadedFileMimeType     = '';
    @track isDragOver               = false;
    @track isParsing                = false;
    @track ocrStatus                = '';   // progress text while OCR reads an image / scanned PDF

    get parsingDetail() {
        return this.ocrStatus || 'Extracting candidate information';
    }
    @track parsedResult             = null;
    @track parseError               = '';
    @track isExistingFilesOpen      = false;
    @track isJsonVisible            = false;
    @track _showInlineResumePreview = false;
    @track isConfirming             = false;
    @track isInlinePreviewLoading   = false;
    @track inlinePreviewBase64      = null;
    @track forceBase64InlinePreview = false;
    @track hideParsingOverlay       = false;

    @track sessionParseCount        = 0;

    _parseTimeoutId = null;
    _inlinePreviewLoadTimeoutId = null;
    _inlinePreviewBlobUrl = null;

    get sessionParseCountSuffix() { return this.sessionParseCount === 1 ? '' : 's'; }

    connectedCallback() {
        if (this.isInline && this._recordId) this.loadExistingFiles();
    }

    disconnectedCallback() {
        this.clearParseTimeout();
        this.clearInlinePreviewLoadTimeout();
        this.clearInlinePreviewBlob();
    }

    // ── Open / Close ──────────────────────────────────────────────────────────
    @api openModal() {
        this.isModalOpen              = true;
        this.parsedResult             = null;
        this.parseError               = '';
        this.isExistingFilesOpen      = false;
        this.isJsonVisible            = false;
        this._showInlineResumePreview = false;
        this._savedContentDocumentId  = null;
        this.isConfirming             = false;
        this.isInlinePreviewLoading   = false;
        this.inlinePreviewBase64      = null;
        this.forceBase64InlinePreview = false;
        this.hideParsingOverlay       = false;
        this.clearParseTimeout();
        this.clearInlinePreviewLoadTimeout();
        this.clearInlinePreviewBlob();
        this.loadExistingFiles();
    }

    closeModal() { this.isModalOpen = false; this.resetState(); }

    resetState() {
        this.selectedExistingFileId   = null;
        this.selectedFileName         = '';
        this.uploadedFileBase64       = '';
        this.uploadedFileMimeType     = '';
        this.parsedResult             = null;
        this.parseError               = '';
        this.isJsonVisible            = false;
        this.isExistingFilesOpen      = false;
        this._savedContentDocumentId  = null;
        this._showInlineResumePreview = false;
        this.isConfirming             = false;
        this.isInlinePreviewLoading   = false;
        this.inlinePreviewBase64      = null;
        this.forceBase64InlinePreview = false;
        this.hideParsingOverlay       = false;
        this.clearParseTimeout();
        this.clearInlinePreviewLoadTimeout();
        this.clearInlinePreviewBlob();
        this.existingFiles = this.existingFiles.map(f => ({
            ...f, isSelected: false, cardStyle: this.baseCardStyle()
        }));
    }

    @api onResumeConfirmed() { this.isConfirming = false; }

    // ── Class / style getters ─────────────────────────────────────────────────
    get shouldRender()     { return this.isModalOpen || this.isInline; }
    get modalClasses()     { return this.isInline ? '' : 'slds-modal slds-fade-in-open'; }
    get containerClasses() { return this.isInline ? '' : 'slds-modal__container'; }
    get containerStyle()   { return this.isInline ? 'width:100%;' : 'max-width:580px;width:100%;'; }
    get contentClasses()   { return this.isInline ? '' : 'slds-modal__content'; }
    get footerClasses()    { return this.isInline ? '' : 'slds-modal__footer'; }
    get contentStyle() {
        return this.isInline
            ? 'background:#f4f6f9;padding:16px 20px;display:flex;flex-direction:column;gap:12px;position:relative;border-radius:12px;border:1px solid #e2e5ea;'
            : 'background:#f4f6f9;padding:16px 20px;display:flex;flex-direction:column;gap:12px;position:relative;';
    }

    // ── Inline preview getters ────────────────────────────────────────────────
    get showInlineResumePreview() {
        return this.inlinePreview && this._showInlineResumePreview && !!this.parsedResult;
    }

    get showParsedResult() {
        return !this.hideParsedResult && !!this.parsedResult;
    }

    get showFooter() {
        return this.isInline || !this.parsedResult;
    }

    get hasExistingFiles() {
        return this.existingFiles && this.existingFiles.length > 0;
    }

    get showParsingOverlay() {
        if (this.hideParsingOverlay) return false;
        const isStillParsing = this.isParsing === true;
        const previewShowing = this._showInlineResumePreview === true;
        return isStillParsing && !previewShowing;
    }

    get inlinePreviewDocId() {
        return this._savedContentDocumentId || this.selectedExistingFileId || null;
    }

    get selectedExistingFileRecord() {
        const selectedId = this.selectedExistingFileId;
        if (!selectedId || !Array.isArray(this.existingFiles)) return null;
        return this.existingFiles.find((f) =>
            f.Id === selectedId ||
            f.ContentDocumentId === selectedId ||
            f.contentDocumentId === selectedId
        ) || null;
    }

    getSelectedVersionId(docId) {
        const selected = this.selectedExistingFileRecord;
        if (selected) {
            return selected.LatestPublishedVersionId ||
                selected.LatestVersionId ||
                selected.latestVersionId ||
                selected.ContentVersionId ||
                selected.contentVersionId ||
                null;
        }

        if (!Array.isArray(this.existingFiles)) return null;
        const fromList = this.existingFiles.find((f) =>
            f.Id === docId ||
            f.ContentDocumentId === docId ||
            f.contentDocumentId === docId
        );

        if (!fromList) return null;
        return fromList.LatestPublishedVersionId ||
            fromList.LatestVersionId ||
            fromList.latestVersionId ||
            fromList.ContentVersionId ||
            fromList.contentVersionId ||
            null;
    }

    get inlineFilePreviewUrl() {
        if (this.forceBase64InlinePreview && this.inlinePreviewBase64) {
            const mime = this.uploadedFileMimeType || 'application/pdf';
            return `data:${mime};base64,${this.inlinePreviewBase64}`;
        }

        const docId = this.inlinePreviewDocId;
        if (!docId) return '';

        const prefix = docId.substring(0, 3);
        if (prefix === '00P') {
            return `/servlet/servlet.FileDownload?file=${docId}`;
        }

        const versionId = this.getSelectedVersionId(docId);
        if (versionId) {
            return `/sfc/servlet.shepherd/version/renditionDownload?rendition=SVGZ&versionId=${versionId}&page=0`;
        }

        return `/sfc/servlet.shepherd/document/download/${docId}`;
    }

    get shouldUseInlineIframePreview() {
        return false;
    }

    get shouldUseInlineBase64Preview() {
        return !!this.inlinePreviewBase64;
    }

    get inlineResumeData() {
        if (!this.parsedResult) return {};
        const p  = this.parsedResult;
        const pi = p.personalInfo || {};

        let skills = '';
        if (Array.isArray(p.skills)) {
            skills = p.skills.join(', ');
        } else if (p.skills && typeof p.skills === 'object') {
            skills = [...(p.skills.technical||[]), ...(p.skills.soft||[]), ...(p.skills.tools||[])].join(', ');
        } else if (typeof p.skills === 'string') {
            skills = p.skills;
        }

        let employmentHistory = '';
        if (Array.isArray(p.workExperience) && p.workExperience.length) {
            employmentHistory = p.workExperience.map(exp => {
                let line = exp.title || '';
                if (exp.company) line += ' / ' + exp.company;
                const d = [exp.startDate, exp.isCurrent ? 'Present' : exp.endDate].filter(Boolean).map(formatDateUSA).join(' - ');
                if (d) line += '\n' + d;
                let resp = exp.responsibilities || exp.description || '';
                let resps = exp.responsibilities;
                if (typeof resps === 'string') {
                    resps = resps.split('\n').map(s => s.trim()).filter(s => s.length > 0);
                }
                if (Array.isArray(resps) && resps.length > 0) {
                    resp = '<ul>' + resps.map(r => {
                        let clean = r.replace(/^[\u2022\u2023\u25E6\u2043\u2219\-\*]\s*/, '');
                        return `<li>${clean}</li>`;
                    }).join('') + '</ul>';
                }
                if (resp) line += '\n' + resp;
                return line;
            }).join('\n\n');
        }

        let educationHistory = '';
        if (Array.isArray(p.education) && p.education.length) {
            educationHistory = p.education.map(edu => {
                let line = edu.degree || '';
                if (edu.field || edu.major) line += ' in ' + (edu.field || edu.major);
                if (edu.institution || edu.school) line += '\n' + (edu.institution || edu.school);
                const d = [edu.startYear||edu.startDate, edu.endYear||edu.endDate||edu.graduationYear].filter(Boolean).map(formatDateUSA).join(' - ');
                if (d) line += '\n' + d;
                return line;
            }).join('\n\n');
        }

        return {
            firstName: pi.firstName || (p.name ? p.name.split(' ')[0] : '') || '',
            lastName:  pi.lastName  || (p.name ? p.name.split(' ').slice(1).join(' ') : '') || '',
            title:     p.currentJobTitle || '',
            email:     pi.email    || '',
            phone:     pi.phone    || pi.phoneNumber || '',
            mobile:    pi.mobile   || '',
            currentLocation: pi.currentLocation || pi.city || '',
            linkedInUrl:     pi.linkedIn || pi.linkedin || '',
            summary:         p.summary  || p.professionalSummary || '',
            skills,
            employmentHistory,
            educationHistory,
            boardCertifications: '',
            licenseNumber:       '',
            licenseIssuingState: '',
            languagesSpoken:     Array.isArray(p.languages)
                ? p.languages.map(l => l.language || l).join(', ') : '',
            yearsOfExperience:   p.totalExperienceYears != null ? String(p.totalExperienceYears) : '',
            statesWillWork: '', mostProudAccomplishment: '',
            desiredPay: p.expectedSalary || '', employmentType: '',
            availabilityStatus: p.availabilityStatus || '',
            availableToStart: '', recommendation: ''
        };
    }

    get inlineFullName() {
        if (!this.parsedResult) return 'Candidate Name';
        const d = this.inlineResumeData;
        return (`${d.firstName||''} ${d.lastName||''}`).trim() || 'Candidate Name';
    }

    get inlineInitials() {
        const d = this.inlineResumeData;
        return ((d.firstName||'').charAt(0) + (d.lastName||'').charAt(0)).toUpperCase() || 'CN';
    }

    // ── Inline preview actions ────────────────────────────────────────────────
    closeInlinePreview() {
        this._showInlineResumePreview = false;
        this.isInlinePreviewLoading   = false;
        this.forceBase64InlinePreview = false;
        this.hideParsingOverlay       = false;
        this.clearInlinePreviewLoadTimeout();
    }

    handleInlineFilePreviewLoad() {
        this.clearInlinePreviewLoadTimeout();
        this.isInlinePreviewLoading = false;
    }

    handleInlineFilePreviewError() {
        this.clearInlinePreviewLoadTimeout();
        this.isInlinePreviewLoading = false;
        if (this.inlinePreviewBase64) {
            this.forceBase64InlinePreview = true;
        }
    }

    clearInlinePreviewBlob() {
        if (this.inlinePreviewBlobUrl && this.inlinePreviewBlobUrl.startsWith('blob:')) {
            URL.revokeObjectURL(this.inlinePreviewBlobUrl);
        }
        this.inlinePreviewBlobUrl = null;
        this.inlinePreviewBase64  = null;
    }

    setInlinePreviewBlob(base64Data, mimeType, fileName) {
        this.clearInlinePreviewBlob();
        if (!base64Data) return;

        const type             = (mimeType || '').toLowerCase();
        const selectedFileType = (this.selectedExistingFileRecord?.FileType || '').toLowerCase();
        const isPdf = type.includes('pdf') ||
            selectedFileType === 'pdf' ||
            /\.pdf$/i.test(fileName || this.selectedFileName || '');
        if (!isPdf) return;

        const normalized = this.normalizeBase64(base64Data);
        if (!normalized) return;

        this.inlinePreviewBase64 = normalized;
        this.inlinePreviewBlobUrl = null;
    }

    normalizeBase64(input) {
        if (!input) return null;
        const raw        = String(input).trim();
        const noPrefix   = raw.includes(',') ? raw.substring(raw.indexOf(',') + 1) : raw;
        let normalized   = noPrefix.replace(/\s+/g, '').replace(/-/g, '+').replace(/_/g, '/');
        const remainder  = normalized.length % 4;
        if (remainder > 0) normalized += '='.repeat(4 - remainder);
        try { atob(normalized); return normalized; }
        catch (e) { return null; }
    }

    startInlinePreviewLoadTimeout() {
        this.clearInlinePreviewLoadTimeout();
        this.inlinePreviewLoadTimeoutId = setTimeout(() => {
            this.isInlinePreviewLoading = false;
            if (this.inlinePreviewBase64) this.forceBase64InlinePreview = true;
            this.inlinePreviewLoadTimeoutId = null;
        }, 5000);
    }

    clearInlinePreviewLoadTimeout() {
        if (this.inlinePreviewLoadTimeoutId) {
            clearTimeout(this.inlinePreviewLoadTimeoutId);
            this.inlinePreviewLoadTimeoutId = null;
        }
    }

    startParseTimeout() {
        this.clearParseTimeout();
        this.parseTimeoutId = setTimeout(() => {
            if (this.isParsing) {
                this.isParsing  = false;
                this.parseError = 'Parsing timed out. Please try again.';
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Parse Timeout',
                    message: 'Parsing is taking too long. Please try again.',
                    variant: 'error'
                }));
            }
            this.parseTimeoutId = null;
        }, 110000); // 110 seconds to allow for large resumes
    }

    clearParseTimeout() {
        if (this.parseTimeoutId) { clearTimeout(this.parseTimeoutId); this.parseTimeoutId = null; }
    }

    // ── Collapsible ───────────────────────────────────────────────────────────
    toggleExistingFiles() { this.isExistingFilesOpen = !this.isExistingFilesOpen; }
    get chevronIcon() { return this.isExistingFilesOpen ? 'utility:chevrondown' : 'utility:chevronright'; }

    // ── Load Files ────────────────────────────────────────────────────────────
    loadExistingFiles() {
        if (!this._recordId) return Promise.resolve();
        this.isLoadingFiles = true;
        return getCandidateDocuments({ candidateId: this._recordId, jobApplicantId: null, submissionId: null })
            .then(files => {
                this.existingFiles = files.map(f => ({
                    Id:                      f.contentDocumentId,
                    ContentDocumentId:       f.contentDocumentId,
                    Title:                   f.title,
                    FileType:                f.extension ? f.extension.toUpperCase() : 'UNKNOWN',
                    ContentSize:             this.formatSize(f.contentSize),
                    LatestPublishedVersionId: f.latestVersionId,
                    latestVersionId:         f.latestVersionId,
                    isSelected:              false,
                    cardStyle:               this.baseCardStyle(),
                    iconName:                this.iconFor(f.extension)
                }));
                this.isLoadingFiles = false;
            })
            .catch(err => { console.error('loadExistingFiles:', err); this.isLoadingFiles = false; });
    }

    // ── FIX: confirmAndAutoNext — always include contactId / recordId ─────────
    confirmAndAutoNext() {
        this.isConfirming = true;
        this.isParsing = false;
        this.hideParsingOverlay = false;
        // Keep split preview template-based; do not pass uploaded/source file id.
        this.dispatchEvent(new CustomEvent('generateresume', { detail: { regenerateTemplate: true } }));
    }

    handleViewDuplicate() {
        if (this.duplicateContact && this.duplicateContact.Id) {
            const url = `/lightning/r/Contact/${this.duplicateContact.Id}/view`;
            window.open(url, '_blank');
        }
    }

    handleUpdateDuplicate() {
        this.isConfirming = true;
        this.isParsing = false;
        this.hideParsingOverlay = false;
        this.dispatchEvent(new CustomEvent('generateresume', { 
            detail: { 
                regenerateTemplate: true,
                contactId: this.duplicateContact.Id
            } 
        }));
    }

    handleSkipDuplicate() {
        this.confirmAndAutoNext();
    }

    handleUpdateDuplicateModal() {
        this.dispatchEvent(new CustomEvent('generateresume', {
            detail: { 
                parsedData: this.parsedResult, 
                contactId: this.duplicateContact.Id 
            }
        }));
        this.closeModal();
    }

    handleSkipDuplicateModal() {
        this.generateResume();
    }

    baseCardStyle() {
        return 'display:flex;align-items:center;gap:10px;padding:10px 12px;border-radius:8px;border:1.5px solid #e5e7eb;background:#fafbfd;cursor:pointer;';
    }
    selectedCardStyle() {
        return 'display:flex;align-items:center;gap:10px;padding:10px 12px;border-radius:8px;border:1.5px solid #0176d3;background:#e8f4ff;cursor:pointer;box-shadow:0 2px 10px rgba(1,118,211,0.15);';
    }
    formatSize(bytes) {
        if (!bytes || bytes === 0) return '0 KB';
        const k = 1024;
        const sizes = ['Bytes', 'KB', 'MB', 'GB'];
        const i = Math.floor(Math.log(bytes) / Math.log(k));
        return parseFloat((bytes / Math.pow(k, i)).toFixed(0)) + ' ' + sizes[i];
    }
    iconFor(type) {
        if (!type) return 'doctype:unknown';
        const t = type.toLowerCase();
        if (t==='pdf')              return 'doctype:pdf';
        if (t==='doc'||t==='docx') return 'doctype:word';
        if (t==='txt')             return 'doctype:txt';
        if (t==='rtf')             return 'doctype:rtf';
        if (t==='html'||t==='htm') return 'doctype:html';
        return 'doctype:unknown';
    }
    formatSize(bytes) {
        if (!bytes) return '';
        if (bytes < 1024)    return bytes + ' B';
        if (bytes < 1048576) return (bytes/1024).toFixed(1) + ' KB';
        return (bytes/1048576).toFixed(1) + ' MB';
    }

    // ── Select Existing File ──────────────────────────────────────────────────
    selectExistingFile(event) {
        const id   = event.currentTarget.dataset.id;
        const name = event.currentTarget.dataset.title;
        this.clearInlinePreviewBlob();
        this.inlinePreviewBase64      = null;
        this.forceBase64InlinePreview = false;
        if (this.selectedExistingFileId === id) {
            this.selectedExistingFileId  = null;
            this.selectedFileName        = '';
            this._savedContentDocumentId = null;
        } else {
            this.selectedExistingFileId  = id;
            this.selectedFileName        = name;
            this.uploadedFileBase64      = '';
            this.uploadedFileMimeType    = '';
            this.parseError              = '';
            this._savedContentDocumentId = id;
        }
        this.existingFiles = this.existingFiles.map(f => {
            const sel = f.Id === this.selectedExistingFileId;
            return { ...f, isSelected: sel, cardStyle: sel ? this.selectedCardStyle() : this.baseCardStyle() };
        });
    }

    // ── Drag & Drop ───────────────────────────────────────────────────────────
    handleDragOver(event)  { event.preventDefault(); this.isDragOver = true; }
    handleDragLeave()      { this.isDragOver = false; }
    handleDrop(event) {
        event.preventDefault(); this.isDragOver = false;
        if (event.dataTransfer.files.length) this.processFile(event.dataTransfer.files[0]);
    }
    handleFileSelect(event) {
        if (event.target.files.length) this.processFile(event.target.files[0]);
    }
    processFile(file) {
        if (!/\.(pdf|doc|docx|txt|rtf|html|png|jpg|jpeg)$/i.test(file.name)) {
            this.parseError = 'Unsupported format. Use PDF, DOC, DOCX, TXT, RTF, HTML, or Images.'; return;
        }
        this.clearInlinePreviewBlob();
        this.inlinePreviewBase64      = null;
        this.forceBase64InlinePreview = false;
        this.selectedFileName         = file.name;
        this.selectedExistingFileId   = null;
        this._savedContentDocumentId  = null;
        this._extractedDocxText       = '';
        this.uploadedFileMimeType     = file.type || 'application/octet-stream';
        this.parseError               = '';
        this.existingFiles = this.existingFiles.map(f => ({ ...f, isSelected: false, cardStyle: this.baseCardStyle() }));
        this._isDocxExtracted         = false;

        if (/\.docx?$/i.test(file.name)) {
            // DOCX/DOC: use mammoth.js to extract clean text client-side
            const reader = new FileReader();
            reader.onload = e => { this.uploadedFileBase64 = e.target.result.split(',')[1]; };
            reader.readAsDataURL(file);
            this._extractDocxText(file);
        } else {
            // PDF, TXT, RTF, HTML: read as base64 as before
            const reader = new FileReader();
            reader.onload = e => { this.uploadedFileBase64 = e.target.result.split(',')[1]; };
            reader.readAsDataURL(file);
            this.dispatchEvent(new ShowToastEvent({
                title: 'File Ready',
                message: '"' + file.name + '" loaded. Click Continue to parse.',
                variant: 'success'
            }));
        }
    }

    /**
     * Word file → plain text. .docx (a zip) is read with mammoth.js; legacy .doc (Word 97-2003, or RTF/HTML
     * saved with a .doc name) is read with c/docTextExtractor. Decided by the file content, not the name.
     */
    async _wordToText(arrayBuffer) {
        if (!isZipFile(arrayBuffer)) {
            return extractDocText(arrayBuffer);
        }
        // Load mammoth.js from static resource once
        if (!this._mammothLoaded) {
            await loadScript(this, mammothScript);
            this._mammothLoaded = true;
        }
        // eslint-disable-next-line no-undef
        const result = await window.mammoth.extractRawText({ arrayBuffer });
        return result.value || '';
    }

    async _extractDocxText(file) {
        const isLegacyDoc = /\.doc$/i.test(file.name);
        try {
            const arrayBuffer = await file.arrayBuffer();
            this._extractedDocxText  = await this._wordToText(arrayBuffer);
            this._isDocxExtracted = true;
            this.dispatchEvent(new ShowToastEvent({
                title: isLegacyDoc ? 'DOC Ready' : 'DOCX Ready',
                message: '"' + this.selectedFileName + '" text extracted. Click Continue to parse.',
                variant: 'success'
            }));
        } catch (err) {
            this.parseError = isLegacyDoc
                ? 'Could not read DOC file: ' + (err.message || err)
                : 'Could not read DOCX file: ' + (err.message || err) + '. Try converting to PDF and uploading again.';
        }
    }
    clearSelectedFile() {
        this.selectedFileName         = '';
        this.uploadedFileBase64       = '';
        this.uploadedFileMimeType     = '';
        this._savedContentDocumentId  = null;
        this.inlinePreviewBase64      = null;
        this.forceBase64InlinePreview = false;
        this.clearInlinePreviewBlob();
    }
    dismissError() { this.parseError = ''; }
    toggleJson()   { this.isJsonVisible = !this.isJsonVisible; }

    // ── Parse ───────────────────────────────────────────────────────────────────────
    parseResume() {  // note: method name same as button handler
        this.hideParsingOverlay = false;
        this.isParsing          = true;
        this.parsedResult       = null;
        this.parseError         = '';
        this.startParseTimeout();
        this._scrollModalToTop();

        const _callParseApex = async (fileBase64, mimeType, fileName, extractedText) => {
            // The parser needs plain text: extract it from PDFs in the browser (OCR for scanned PDFs)
            if (!extractedText && fileBase64 && isPdfFile(fileName, mimeType)) {
                try {
                    extractedText = await extractPdfText(this, fileBase64);
                } catch (err) {
                    throw new Error('Could not read the PDF text: ' + (err && err.message ? err.message : err));
                }
                // Scanned / image-only PDF: no text layer, so read the pages with OCR
                if (!hasReadableText(extractedText)) {
                    try {
                        extractedText = await ocrPdf(this, fileBase64, msg => { this.ocrStatus = msg; });
                    } catch (err) {
                        throw new Error('Could not read the scanned PDF (OCR): ' + (err && err.message ? err.message : err));
                    } finally {
                        this.ocrStatus = '';
                    }
                }
            } else if (!extractedText && fileBase64 && isImageFile(fileName, mimeType)) {
                // Image resume (PNG/JPG...): read the text with OCR
                try {
                    extractedText = await ocrImage(this, fileBase64, msg => { this.ocrStatus = msg; });
                } catch (err) {
                    throw new Error('Could not read the image (OCR): ' + (err && err.message ? err.message : err));
                } finally {
                    this.ocrStatus = '';
                }
            }
            return parseResume({ fileBase64, mimeType, fileName, extractedText });
        };

        if (this.selectedExistingFileId) {
            getFileContent({ contentDocumentId: this.selectedExistingFileId })
                .then(async r => {
                    this.setInlinePreviewBlob(r.base64, r.mimeType, r.fileName);
                    let base64ToSend = r.base64;
                    let extractedText = null;

                    // Detect DOCX by mimeType — Salesforce Title doesn't include extension
                    const isDocx = r.mimeType === 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
                                || r.mimeType === 'application/msword'
                                || /\.docx?$/i.test(r.fileName);

                    if (isDocx) {
                        const binaryString = window.atob(r.base64);
                        const len = binaryString.length;
                        const bytes = new Uint8Array(len);
                        for (let i = 0; i < len; i++) {
                            bytes[i] = binaryString.charCodeAt(i);
                        }
                        try {
                            extractedText = await this._wordToText(bytes.buffer);
                        } catch (err) {
                            throw new Error('Could not read the Word file: ' + (err && err.message ? err.message : err));
                        }
                        base64ToSend = '';
                    }

                    return _callParseApex(base64ToSend, r.mimeType, r.fileName, extractedText);
                })
                .then(j => this.onSuccess(j))
                .catch(e => this.onError(e));

        } else if (this.uploadedFileBase64) {
            const isDocxExtracted = this._isDocxExtracted;
            const base64ToSend    = isDocxExtracted ? '' : this.uploadedFileBase64;
            const extractedText   = isDocxExtracted ? this._extractedDocxText : null;

            if (!isDocxExtracted) {
                this.setInlinePreviewBlob(this.uploadedFileBase64, this.uploadedFileMimeType, this.selectedFileName);
            }

            if (this._recordId) {
                _callParseApex(base64ToSend, this.uploadedFileMimeType, this.selectedFileName, extractedText)
                .then(j => {
                    this.onSuccess(j);
                    
                    const d = this.inlineResumeData || {};
                    const parsedFirstName = d.firstName || '';
                    const parsedLastName = d.lastName || '';
                    
                    return saveUploadedFile({
                          contactId  : this._recordId,
                          fileBase64 : this.uploadedFileBase64,
                          mimeType   : this.uploadedFileMimeType,
                          fileName   : this.selectedFileName,
                          parsedFirstName : parsedFirstName,
                          parsedLastName : parsedLastName
                    });
                })
                .then(cdId => {
                    if (cdId) this._savedContentDocumentId = cdId;
                    this.loadExistingFiles().catch(err => {
                        console.error('Background existing-files refresh failed:', err);
                    });
                })
                .catch(e => this.onError(e));
            } else {
                // No recordId — parse only, no save
                _callParseApex(base64ToSend, this.uploadedFileMimeType, this.selectedFileName, extractedText)
                .then(j => this.onSuccess(j))
                .catch(e => this.onError(e));
            }
        } else {
            this.clearParseTimeout();
            this.isParsing  = false;
            this.parseError = 'Please select or upload a file before continuing.';
        }
    }

    onSuccess(json) {
        this.clearParseTimeout();
        this.isParsing    = false;
        this.isJsonVisible = false;

        // Unwrap the enriched response from parseResume()
        let parsedJson = json;
        let providerName = 'the resume parser';
        try {
            const wrapper = typeof json === 'string' ? JSON.parse(json) : json;
            if (wrapper && wrapper.parsedJson !== undefined) {
                // New enriched response format
                parsedJson   = wrapper.parsedJson;
                providerName = wrapper.providerName  || providerName;
            }
        } catch(e) { /* old format — use json as-is */ }

        try { this.parsedResult = typeof parsedJson === 'string' ? JSON.parse(parsedJson) : parsedJson; }
        catch(e) { this.parsedResult = { raw: parsedJson }; }

        this.sessionParseCount += 1;

        const d = this.inlineResumeData || {};
        findDuplicateCandidate({
            firstName: d.firstName || '',
            lastName: d.lastName || '',
            email: d.email || '',
            phone: d.phone || ''
        })
        .then(result => {
            if (result) {
                this.duplicateContact = result;
                this.hasDuplicate = true;
            } else {
                this.duplicateContact = null;
                this.hasDuplicate = false;
            }
        })
        .catch(err => {
            console.error('Duplicate check failed:', err);
            this.duplicateContact = null;
            this.hasDuplicate = false;
        })
        .finally(() => {
            if (this.isInline && !this.inlinePreview && this.hideParsedResult) {
                this.dispatchEvent(new CustomEvent('generateresume', {
                    detail: { regenerateTemplate: true }
                }));
            }

            if (this.inlinePreview) {
                this.generateResume();
                this.dispatchEvent(new ShowToastEvent({
                    title   : 'Resume Parsed Successfully',
                    message : 'Candidate information extracted by ' + providerName + '.',
                    variant : 'success',
                    mode    : 'dismissible'
                }));
                return;
            }

            setTimeout(() => {
                this._scrollToResult();
                this.dispatchEvent(new ShowToastEvent({
                    title   : 'Resume Parsed Successfully',
                    message : 'Candidate information extracted by ' + providerName + '.',
                    variant : 'success',
                    mode    : 'dismissible'
                }));
            }, 150);
        });
    }

    onError(err) {
        this.clearParseTimeout();
        this.isParsing  = false;
        const msg       = err?.body?.message || err?.message || 'Unexpected error.';
        this.parseError = msg;
        this.dispatchEvent(new ShowToastEvent({ title: 'Parse Failed', message: msg, variant: 'error' }));
        setTimeout(() => this._scrollToBottom(), 100);
    }

    // ── FIX: generateResume — always includes contactId in every event ────────
    generateResume() {
        if (this.inlinePreview) {
            this.hideParsingOverlay       = true;
            this.forceBase64InlinePreview = false;
            this.isParsing                = false;
            this.clearParseTimeout();
            this._showInlineResumePreview = true;

            // Fire resumefileselected so parent can track the document early
            if (this._savedContentDocumentId || this.selectedExistingFileId) {
                this.dispatchEvent(new CustomEvent('resumefileselected', {
                    detail: {
                        contentDocumentId : this._savedContentDocumentId || this.selectedExistingFileId,
                        parsedData        : this.parsedResult,
                        contactId         : this._recordId   // ← always include
                    }
                }));
            }

            this.isInlinePreviewLoading = this.shouldUseInlineIframePreview;
            if (this.isInlinePreviewLoading) this.startInlinePreviewLoadTimeout();
            return;
        }

        // ── FIX: non-inline path — always pass contactId in event detail ──────
        this.isModalOpen = false;
        this.dispatchEvent(new CustomEvent('generateresume', {
            detail: {
                parsedData        : this.parsedResult,
                parsedJson        : this.parsedResultString,
                contactId         : this._recordId,   // ← critical fix
                contentDocumentId : this._savedContentDocumentId || this.selectedExistingFileId
            }
        }));
        this.dispatchEvent(new ShowToastEvent({
            title   : 'Opening Preview',
            message : 'Parsed data sent to Resume Generator.',
            variant : 'success'
        }));
    }

    // ── Scroll helpers ────────────────────────────────────────────────────────
    _scrollModalToTop() {
        setTimeout(() => {
            const m = this.template.querySelector('.slds-modal__content');
            if (m) m.scrollTop = 0;
        }, 50);
    }
    _scrollToResult() {
        const el = this.template.querySelector('[data-id="parsed-result"]');
        if (el) { el.scrollIntoView({behavior:'smooth',block:'start'}); return; }
        this._scrollToBottom();
    }
    _scrollToBottom() {
        const m = this.template.querySelector('.slds-modal__content');
        if (m) m.scrollTo({top: m.scrollHeight, behavior: 'smooth'});
    }

    // ── Getters ───────────────────────────────────────────────────────────────
    get hasExistingFiles()   { return this.existingFiles && this.existingFiles.length > 0; }
    get isParseDisabled()    { return (!this.selectedExistingFileId && !this.uploadedFileBase64) || this.isParsing; }
    get parseButtonLabel()   { return this.isParsing ? 'Parsing...' : 'Continue'; }
    get parsedResultString() { return this.parsedResult ? JSON.stringify(this.parsedResult, null, 2) : ''; }
    get jsonToggleLabel()    { return this.isJsonVisible ? 'Hide JSON' : 'Show JSON'; }
    get jsonToggleIcon()     { return this.isJsonVisible ? 'utility:hide' : 'utility:preview'; }
    get dropZoneStyle() {
        const b = 'border:2px dashed #b3c8e0;border-radius:10px;background:#f5f9ff;padding:30px 20px;text-align:center;cursor:pointer;margin-bottom:10px;';
        const a = 'border:2px dashed #0176d3;border-radius:10px;background:#ddeeff;padding:30px 20px;text-align:center;cursor:pointer;margin-bottom:10px;';
        return this.isDragOver ? a : b;
    }
    get parsedFullName()   { return this.parsedResult?.personalInfo?.fullName || '—'; }
    get parsedEmail()      { return this.parsedResult?.personalInfo?.email    || '—'; }
    get parsedJobTitle()   { return this.parsedResult?.currentJobTitle        || '—'; }
    get parsedExperience() {
        const y = this.parsedResult?.totalExperienceYears;
        return y != null ? y + ' years' : '—';
    }
}