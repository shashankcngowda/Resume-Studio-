import { LightningElement, api, track, wire } from 'lwc';
import getResumeStudioConfig from '@salesforce/apex/TemplateConfigController.getResumeStudioConfig';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { NavigationMixin } from 'lightning/navigation';
import getCandidateData from '@salesforce/apex/RspLayoutController.getCandidateData';
import getRelatedHistories from '@salesforce/apex/RspLayoutController.getRelatedHistories';
import updateCandidateData from '@salesforce/apex/RspLayoutController.updateCandidateData';
import upsertRelatedHistories from '@salesforce/apex/RspLayoutController.upsertRelatedHistories';
import getStudioLabels from '@salesforce/apex/RspLayoutController.getStudioLabels';
import getToolbarButtons from '@salesforce/apex/RspLayoutController.getToolbarButtons';
import getStudioFieldDefinitions from '@salesforce/apex/RspLayoutController.getStudioFieldDefinitions';
import getParserMappings from '@salesforce/apex/RspLayoutController.getParserMappings';
import getContactIdFromJobApplicant from '@salesforce/apex/RspLayoutController.getContactIdFromJobApplicant';
import { CloseActionScreenEvent } from 'lightning/actions';
import createInlinePreviewAttachment from '@salesforce/apex/CandidateSubmissionController.createInlinePreviewAttachment';

// ALL_TEMPLATES removed — now loaded dynamically from Resume_Template__mdt
// via TemplateConfigController.getResumeStudioConfig()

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

const DEFAULT_BUTTON_VISIBILITY = {
    Upload_Resume: true,
    Edit: true,
    Download_PDF: true,
    Email: true,
    Attach: true,
    Submit_Candidate: true,
    Exit: true
};

export default class RspLayout extends NavigationMixin(LightningElement) {

    // ── @api props ────────────────────────────────────────────────────────────
    @api recordId;
    @api jobApplicantId;
    @api logoUrl = '';

    // ── Dynamic template list (from Custom Metadata) ──────────────────────────
    @track _allTemplates = [];

    @wire(getResumeStudioConfig)
    wiredConfig({ data, error }) {
        if (data) {
            this._allTemplates = data.templates || [];
            // If candidate data already loaded but _allTemplates was empty at that time,
            // a pending template ID was stored — apply it now.
            if (this._pendingTemplateId) {
                const savedTmpl = this._allTemplates.find(t => t.id === this._pendingTemplateId);
                if (savedTmpl) {
                    this.selectedTemplateId = savedTmpl.id;
                    this.selectedVfPage = savedTmpl.vfPage;
                    this._pendingTemplateId = null;
                    this._realDefaultApplied = true; // prevent _setDefaultTemplate from overwriting
                    return;
                }
            }
            if (!this._realDefaultApplied && this._allTemplates.length > 0) {
                this._setDefaultTemplate();
                this._realDefaultApplied = true;
            }
        } else if (error) {
            console.error('[rspLayout] Failed to load template config:', error);
        }
    }

    _setDefaultTemplate() {
        if (this._allTemplates && this._allTemplates.length > 0) {
            const defaultTemp = this._allTemplates.find(t => t.isDefault) || this._allTemplates[0];
            this.selectedTemplateId = defaultTemp.id;
            this.selectedVfPage = defaultTemp.vfPage;
        } else {
            this.selectedTemplateId = 'tmpl1';
            this.selectedVfPage = 'Resumepdfgenerator';
        }
    }

    // ── Shell state ───────────────────────────────────────────────────────────
    @track isOpen = false;
    @track isLoading = false;
    @track loadingMessage = 'Loading...';
    @track errorMessage = '';
    @track isEditing = false;
    @track selectedTemplateId = '';
    @track selectedVfPage = '';
    @track photoUrl = '';
    @track contentDocumentId = '';

    @track showSubmissionWizard = false;
    @track preSelectedResumeId = null;
    @track preSelectedResumeName = '';

    @track customToast = null;


    @track buttons = [];
    @track dynamicFieldDefs = [];
    @track fieldSettings = {};  // mirrors contactFieldSettings from rspEditor

    @track customLabels = {
        uploadResume: 'Upload Resume',
        editContent: 'Edit',
        downloadPdf: 'Download PDF',
        email: 'Email',
        attach: 'Attach',
        exit: 'Exit'
    };


    // ── Candidate data ────────────────────────────────────────────────────────
    @track resumeData = {
        firstName: '', lastName: '', title: '', email: '', phone: '',
        mobile: '', currentLocation: '', linkedInUrl: '',
        primarySpecialty: '', professionalDiscipline: '',
        yearsOfExperience: '', summary: '', skills: '',
        employmentHistory: '', educationHistory: '',
        boardCertifications: '', licenseNumber: '', licenseIssuingState: '',
        languagesSpoken: '', statesWillWork: '', mostProudAccomplishment: '',
        desiredPay: '', employmentType: '', availabilityStatus: '',
        availableToStart: '', recommendation: ''
    };

    @track employmentEntries = [];
    @track educationEntries  = [];

    /** Comma-separated Salesforce IDs in user-defined order — used by the VF preview */
    get eduOrder() {
        return this.educationEntries.map(e => e.id).filter(id => id && String(id).length >= 15).join(',');
    }
    get empOrder() {
        return this.employmentEntries.map(e => e.id).filter(id => id && String(id).length >= 15).join(',');
    }

    // ── Internal flags ────────────────────────────────────────────────────────
    _parsedDataLoaded = false;
    _dataLoaded = false;
    _modalRequested = false;
    _initStarted = false;
    resolvedContactId = null;
    _globalEventHandler = null;
    _modalStyle = null;

    // ── Wires ─────────────────────────────────────────────────────────────────
    @wire(getStudioLabels)
    wiredLabels({ data }) {
        if (data) {
            this.customLabels = {
                uploadResume: data.Upload_Resume__c || 'Upload Resume',
                editContent: data.Edit_Content__c || 'Edit',
                downloadPdf: data.Download_PDF__c || 'Download PDF',
                email: data.Email_Label__c || 'Email',
                attach: data.Attach_Label__c || 'Attach',
                exit: data.Exit_Label__c || 'Exit'
            };
        }
    }

    @wire(getToolbarButtons)
    wiredToolbarButtons({ data }) {
        if (data) {
            this.buttons = data;
        }
    }

    // ── Computed getters ──────────────────────────────────────────────────────
    get fullName() { return `${this.resumeData.firstName || ''} ${this.resumeData.lastName || ''}`.trim(); }
    get initials() {
        const f = (this.resumeData.firstName || '').charAt(0).toUpperCase();
        const l = (this.resumeData.lastName || '').charAt(0).toUpperCase();
        return (f + l) || 'CN';
    }
    get activeTemplateName() {
        const t = this._allTemplates.find(x => x.id === this.selectedTemplateId);
        return t ? t.name : 'Classic Executive';
    }
    get _safeLogoUrl() { return this.logoUrl || ''; }

    // Filtered resumeData — same as resumeData but with disabled fields set to ''
    // This is what the preview and PDF receive so hidden fields don't appear on the resume.
    get filteredResumeData() {
        const fd = { ...this.resumeData };
        Object.keys(this.fieldSettings).forEach(key => {
            if (this.fieldSettings[key] === false) {
                fd[key] = '';
            }
        });
        return fd;
    }

    get hiddenFieldsString() {
        return Object.keys(this.fieldSettings || {})
            .filter(key => this.fieldSettings[key] === false)
            .join(',');
    }

    // ── Lifecycle ─────────────────────────────────────────────────────────────
    connectedCallback() {
        if (!this.selectedTemplateId) this._setDefaultTemplate();

        window.__resumeGeneratorInstance = this;
        this._globalEventHandler = (e) => {
            if (e.detail && e.detail.recordId && !this.recordId) this.recordId = e.detail.recordId;
            this._openResumeStudio();
        };
        window.addEventListener('openresumestudio_global', this._globalEventHandler);

        this._injectModalWidth();

        getStudioFieldDefinitions()
            .then(res => { this.dynamicFieldDefs = res; })
            .catch(err => { console.error('Error fetching field defs', err); });

        getParserMappings()
            .then(res => { this.parserMappings = res; })
            .catch(err => { console.error('Error fetching parser mappings', err); });
    }

    // ── Handler: rspDownload requests the .rg-paper DOM element ──────────────
    handleGetPaperElement(event) {
        const { resolve } = event.detail;
        const preview = this.template.querySelector('c-rsp-preview');
        resolve(preview ? preview.getPaperElement() : null);
    }

    disconnectedCallback() {
        if (window.__resumeGeneratorInstance === this) window.__resumeGeneratorInstance = null;
        if (this._globalEventHandler) {
            window.removeEventListener('openresumestudio_global', this._globalEventHandler);
        }
        if (this._modalStyle && this._modalStyle.parentNode) {
            this._modalStyle.parentNode.removeChild(this._modalStyle);
        }
        this._globalEventHandler = null;
    }

    _injectModalWidth() {
        // Only inject if it doesn't already exist
        if (document.getElementById('rsp-modal-override')) return;

        this._modalStyle = document.createElement('style');
        this._modalStyle.id = 'rsp-modal-override';
        this._modalStyle.innerText = `
            /* Expand Quick Action Modal */
            .slds-modal__container:has(c-rsp-layout),
            .slds-modal__container:has(rspb-rsp-layout) {
                width: 95vw !important;
                max-width: 95vw !important;
                min-width: 95vw !important;
                padding: 0 !important;
            }
            .slds-modal__container:has(c-rsp-layout) .slds-modal__content,
            .slds-modal__container:has(rspb-rsp-layout) .slds-modal__content {
                height: 90vh !important;
                max-height: 90vh !important;
            }
            /* Hide the default modal close button (the 'X' in the top right) */
            .slds-modal__container:has(c-rsp-layout) .slds-modal__close,
            .slds-modal__container:has(rspb-rsp-layout) .slds-modal__close,
            .slds-modal__container:has(c-rsp-layout) button[title="Close this window"],
            .slds-modal__container:has(rspb-rsp-layout) button[title="Close this window"] {
                display: none !important;
            }
        `;
        document.head.appendChild(this._modalStyle);
    }

    renderedCallback() {
        if (this._modalRequested && this.recordId && !this._dataLoaded) {
            this._modalRequested = false;
            if (!this._initStarted) {
                this._resolveContactAndOpen();
            }
        }

        // When launched as a Quick Action, openModal() is not called, 
        // so we must auto-initialize when recordId is populated.
        if (this.recordId && !this._initStarted && !this._modalRequested) {
            this._resolveContactAndOpen();
        }
    }

    async _resolveContactAndOpen() {
        this._initStarted = true;
        this.isLoading = true;
        this.loadingMessage = 'Loading Resume Studio...';

        try {
            if (String(this.recordId).startsWith('003')) {
                this.resolvedContactId = this.recordId;
            } else {
                this.jobApplicantId = this.recordId;
                this.resolvedContactId = await getContactIdFromJobApplicant({ jobApplicantId: this.recordId });
            }

            if (!this.resolvedContactId) {
                this.errorMessage = 'Could not find a related Contact for this record.';
                this.isLoading = false;
                return;
            }

            this.isOpen = true;
            this.isEditing = false;
            this._dataLoaded = true;
            this.loadCandidateData();
        } catch (e) {
            console.error('Error resolving Contact ID:', e);
            this.errorMessage = 'Failed to load candidate: ' + (e.body ? e.body.message : e.message);
            this.isLoading = false;
        }
    }

    // ── @api methods ──────────────────────────────────────────────────────────
    @api openModal() {
        this.isOpen = true;
        this.isEditing = false;
        this.errorMessage = '';
        if (!this.selectedTemplateId) this._setDefaultTemplate();
        if (this.recordId) {
            if (!this._initStarted) {
                this._resolveContactAndOpen();
            }
        } else {
            this._modalRequested = true;
        }
    }

    @api
    loadParsedResumeData(parsedData) {
        if (!parsedData) return;

        let mappedData = {};
        if (this.parserMappings && this.parserMappings.length > 0) {
            this.parserMappings.forEach(mapping => {
                const jsonPath = mapping.jsonPath;
                const uiKey = mapping.uiKey;
                let val = parsedData;
                const parts = jsonPath.split('.');
                for (let part of parts) {
                    if (val == null) break;
                    val = val[part];
                }
                if (val !== undefined && val !== null) {
                    if (Array.isArray(val) && uiKey !== 'employmentEntries' && uiKey !== 'educationEntries') {
                        if (uiKey === 'boardCertifications') {
                            val = val.map(c => {
                                let s = c.name || '';
                                if (c.credentialId) s += ' #' + c.credentialId;
                                if (c.expiryDate) s += ' - Exp ' + c.expiryDate;
                                return s;
                            }).filter(Boolean).join('\n');
                        } else if (uiKey === 'languagesSpoken') {
                            val = val.map(l => l.language || '').filter(Boolean).join(', ');
                        } else {
                            val = val.join(', ');
                        }
                    } else if (typeof val === 'object' && uiKey === 'skills') {
                        val = [...(val.technical || []), ...(val.soft || []), ...(val.tools || [])].filter(Boolean).join(', ');
                    }
                    mappedData[uiKey] = (uiKey === 'employmentEntries' || uiKey === 'educationEntries') ? val : String(val);
                }
            });
        }

        const p = parsedData.personalInfo || {};
        const firstName = p.firstName || (parsedData.name ? parsedData.name.split(' ')[0] : '') || '';
        const lastName = p.lastName || (parsedData.name ? parsedData.name.split(' ').slice(1).join(' ') : '') || '';

        let skills = '';
        if (Array.isArray(parsedData.skills)) {
            skills = parsedData.skills.join(', ');
        } else if (parsedData.skills && typeof parsedData.skills === 'object') {
            skills = [...(parsedData.skills.technical || []), ...(parsedData.skills.soft || []), ...(parsedData.skills.tools || [])].join(', ');
        } else if (typeof parsedData.skills === 'string') {
            skills = parsedData.skills;
        }

        const summary = parsedData.summary || parsedData.professionalSummary || '';

        let workExpArray = mappedData.employmentEntries !== undefined ? mappedData.employmentEntries : parsedData.workExperience;
        if (Array.isArray(workExpArray) && workExpArray.length > 0) {
            this.employmentEntries = workExpArray.map((exp, i) => ({
                id: Date.now() + i, positionTitle: exp.title || exp.jobTitle || '', organizationName: exp.company || exp.employer || '',
                startDate: exp.startDate || '', endDate: exp.isCurrent ? 'Present' : (exp.endDate || ''),
                city: exp.city || '', state: exp.state || '',
                description: (() => {
                    let desc = exp.responsibilities || exp.description || '';
                    let resps = exp.responsibilities;
                    if (typeof resps === 'string') {
                        resps = resps.split('\n').map(s => s.trim()).filter(s => s.length > 0);
                    }
                    if (Array.isArray(resps) && resps.length > 0) {
                        desc = '<ul>' + resps.map(r => {
                            let clean = r.replace(/^[\u2022\u2023\u25E6\u2043\u2219\-\*]\s*/, '');
                            return `<li>${clean}</li>`;
                        }).join('') + '</ul>';
                    }
                    return desc;
                })(),
                jobDuties: '', isEditing: false
            }));
            this._buildEmploymentHistoryText();
        }

        let eduArray = mappedData.educationEntries !== undefined ? mappedData.educationEntries : parsedData.education;
        if (Array.isArray(eduArray) && eduArray.length > 0) {
            this.educationEntries = eduArray.map((edu, i) => ({
                id: Date.now() + 100 + i, degree: edu.degree || edu.qualification || '', major: edu.field || edu.major || edu.fieldOfStudy || '',
                school: edu.institution || edu.school || '', city: edu.city || '', state: edu.state || '',
                startDate: edu.startYear || edu.startDate || '', endDate: edu.endYear || edu.endDate || edu.graduationYear || '',
                gpa: edu.grade || edu.gpa || '', isEditing: false
            }));
            this._buildEducationHistoryText();
        }

        let certs = '';
        if (Array.isArray(parsedData.certifications)) {
            certs = parsedData.certifications.map(c => {
                let s = c.name || '';
                if (c.credentialId) s += ' #' + c.credentialId;
                if (c.expiryDate) s += ' - Exp ' + c.expiryDate;
                return s;
            }).filter(Boolean).join('\n');
        } else if (typeof parsedData.certifications === 'string') {
            certs = parsedData.certifications;
        }

        let langs = '';
        if (Array.isArray(parsedData.languages)) {
            langs = parsedData.languages.map(l => l.language || '').filter(Boolean).join(', ');
        } else if (typeof parsedData.languages === 'string') {
            langs = parsedData.languages;
        }

        this.resumeData = {
            ...this.resumeData,
            firstName: firstName || '',
            lastName: lastName || '',
            title: parsedData.currentJobTitle || '',
            email: p.email || '',
            phone: p.phone || p.phoneNumber || '',
            mobile: p.mobile || p.mobilePhone || '',
            currentLocation: p.currentLocation || p.city || '',
            linkedInUrl: p.linkedIn || p.linkedin || p.linkedInUrl || '',
            summary: summary || '',
            skills: skills || '',
            boardCertifications: certs || '',
            languagesSpoken: langs || '',
            yearsOfExperience: parsedData.totalExperienceYears != null
                ? String(parsedData.totalExperienceYears)
                : '',
            candidateAiSummary: parsedData.candidateAiSummary || parsedData.aiSummary || '',
            ...mappedData
        };

        this._parsedDataLoaded = true;
        this.isOpen = true;
        this.isEditing = false;
    }

    // ── Internal open ─────────────────────────────────────────────────────────
    _openResumeStudio() {
        this.isOpen = true;
        this.isEditing = false;
        this.errorMessage = '';
        if (!this.selectedTemplateId) this._setDefaultTemplate();
        if (this.recordId && !this._initStarted) { this._resolveContactAndOpen(); }
        else if (this.recordId && this._dataLoaded) { this.loadCandidateData(); }
    }

    handleOpenResumeStudioFromChat() { this._openResumeStudio(); }

    // ── Data Loading ──────────────────────────────────────────────────────────
    loadCandidateData() {
        if (!this.resolvedContactId) return;
        this.isLoading = true;
        this.loadingMessage = 'Loading Resume Studio...';
        const hadParsedData = this._parsedDataLoaded;

        // Fetch saved field settings for preview mode
        try {
            const raw = localStorage.getItem('rspContactFieldSettings_' + this.resolvedContactId);
            if (raw) {
                this.fieldSettings = JSON.parse(raw);
            }
        } catch (e) { }

        return getCandidateData({ contactId: this.resolvedContactId })
            .then(contact => {
                if (!hadParsedData) this._mapCandidateData(contact);
                return getRelatedHistories({ contactId: this.resolvedContactId });
            })
            .then(histories => {
                if (!histories) return;
                if (histories.photoUrl) this.photoUrl = histories.photoUrl;
                if (!hadParsedData) {
                    if (histories.employmentEntries && histories.employmentEntries.length > 0) {
                        const empText = this.resumeData.employmentHistory || '';
                        let sortedEmp = [...histories.employmentEntries];
                        let empIdOrder = [];
                        const empMatch = empText.match(/<!-- ID_ORDER:(.*?) -->/);
                        if (empMatch) empIdOrder = empMatch[1].split(',').map(id => String(id).trim());
                        
                        if (empIdOrder.length > 0) {
                            sortedEmp.sort((a, b) => {
                                let idxA = empIdOrder.indexOf(String(a.id));
                                let idxB = empIdOrder.indexOf(String(b.id));
                                if (idxA === -1) idxA = 999999 + sortedEmp.indexOf(a);
                                if (idxB === -1) idxB = 999999 + sortedEmp.indexOf(b);
                                return idxA - idxB;
                            });
                        } else if (empText) {
                            sortedEmp.sort((a, b) => {
                                let strA = a.positionTitle || ''; if (a.organizationName) strA += ' / ' + a.organizationName;
                                let strB = b.positionTitle || ''; if (b.organizationName) strB += ' / ' + b.organizationName;
                                let idxA = strA ? empText.indexOf(strA) : -1;
                                let idxB = strB ? empText.indexOf(strB) : -1;
                                if (idxA === -1) idxA = 999999 + sortedEmp.indexOf(a);
                                if (idxB === -1) idxB = 999999 + sortedEmp.indexOf(b);
                                return idxA - idxB;
                            });
                        }
                        this.employmentEntries = sortedEmp.map((e, i) => ({
                            id: e.id || (i + 1), positionTitle: e.positionTitle || '', organizationName: e.organizationName || '',
                            positionType: e.positionType || '', startDate: e.startDate || '', endDate: e.endDate || '',
                            city: e.city || '', state: e.state || '', description: e.description || '', jobDuties: e.jobDuties || '', isEditing: false
                        }));
                        this._buildEmploymentHistoryText();
                    }
                    if (histories.educationEntries && histories.educationEntries.length > 0) {
                        const eduText = this.resumeData.educationHistory || '';
                        let sortedEdu = [...histories.educationEntries];
                        let eduIdOrder = [];
                        const eduMatch = eduText.match(/<!-- ID_ORDER:(.*?) -->/);
                        if (eduMatch) eduIdOrder = eduMatch[1].split(',').map(id => String(id).trim());

                        if (eduIdOrder.length > 0) {
                            sortedEdu.sort((a, b) => {
                                let idxA = eduIdOrder.indexOf(String(a.id));
                                let idxB = eduIdOrder.indexOf(String(b.id));
                                if (idxA === -1) idxA = 999999 + sortedEdu.indexOf(a);
                                if (idxB === -1) idxB = 999999 + sortedEdu.indexOf(b);
                                return idxA - idxB;
                            });
                        } else if (eduText) {
                            sortedEdu.sort((a, b) => {
                                let strA = a.degree || ''; if (a.major) strA += ' in ' + a.major; if (a.school) strA += '\n' + a.school;
                                let strB = b.degree || ''; if (b.major) strB += ' in ' + b.major; if (b.school) strB += '\n' + b.school;
                                let idxA = strA ? eduText.indexOf(strA) : -1;
                                let idxB = strB ? eduText.indexOf(strB) : -1;
                                if (idxA === -1) idxA = 999999 + sortedEdu.indexOf(a);
                                if (idxB === -1) idxB = 999999 + sortedEdu.indexOf(b);
                                return idxA - idxB;
                            });
                        }
                        this.educationEntries = sortedEdu.map((e, i) => ({
                            id: e.id || (i + 100), degree: e.degree || '', major: e.major || '', school: e.school || '',
                            city: e.city || '', state: e.state || '', startDate: e.startDate || '', endDate: e.endDate || '', gpa: e.gpa || '', isEditing: false
                        }));
                        this._buildEducationHistoryText();
                    }
                }
                const sessionKey = 'resumeParsedData_' + this.resolvedContactId;
                const cachedData = sessionStorage.getItem(sessionKey);
                if (cachedData) {
                    try {
                        this.loadParsedResumeData(JSON.parse(cachedData));
                        sessionStorage.removeItem(sessionKey);
                    } catch (e) { console.error('[rspLayout] Failed to parse cached data:', e); }
                }
            })
            .catch(error => {
                this.errorMessage = 'Error loading data: ' + (error.body ? error.body.message : error.message);
            })
            .finally(() => { this.isLoading = false; });
    }

    _mapCandidateData(data) {
        const knownKeys = new Set([
            'firstName', 'lastName', 'title', 'email', 'phone', 'mobile',
            'currentLocation', 'linkedInUrl',
            'yearsOfExperience', 'summary', 'employmentHistory', 'educationHistory',
            'boardCertifications', 'licenseNumber', 'licenseIssuingState', 'languagesSpoken',
            'statesWillWork', 'mostProudAccomplishment', 'desiredPay', 'employmentType',
            'availabilityStatus', 'availableToStart', 'recommendation', 'skills',
            'candidateAiSummary', 'lastResumeTemplateId'
        ]);

        // Collect any extra dynamic fields the backend returned (e.g. 'middle' from RSP_Resume_Field__mdt)
        const extraFields = {};
        for (const key in data) {
            if (!knownKeys.has(key)) {
                extraFields[key] = data[key] != null ? data[key] : '';
            }
        }

        this.resumeData = {
            ...extraFields,
            firstName: data.firstName || '', lastName: data.lastName || '', title: data.title || '',
            email: data.email || '', phone: data.phone || '', mobile: data.mobile || '',
            currentLocation: data.currentLocation || '', linkedInUrl: data.linkedInUrl || '',
            yearsOfExperience: data.yearsOfExperience || '', summary: data.summary || '',
            employmentHistory: data.employmentHistory || '', educationHistory: data.educationHistory || '',
            boardCertifications: data.boardCertifications || '', licenseNumber: data.licenseNumber || '',
            licenseIssuingState: data.licenseIssuingState || '', languagesSpoken: data.languagesSpoken || '',
            statesWillWork: data.statesWillWork || '', mostProudAccomplishment: data.mostProudAccomplishment || '',
            desiredPay: data.desiredPay || '', employmentType: data.employmentType || '',
            availabilityStatus: data.availabilityStatus || '', availableToStart: data.availableToStart || '',
            recommendation: data.recommendation || '', skills: data.skills || ''
        };

        if (data.lastResumeTemplateId) {
            const savedTmpl = this._allTemplates.find(t => t.id === data.lastResumeTemplateId);
            if (savedTmpl) {
                // _allTemplates already loaded — restore immediately
                this.selectedTemplateId = savedTmpl.id;
                this.selectedVfPage = savedTmpl.vfPage;
            } else {
                // _allTemplates not yet loaded (wiredConfig hasn't returned) —
                // store the value so wiredConfig can apply it once templates arrive
                this._pendingTemplateId = data.lastResumeTemplateId;
            }
        }
    }

    // ── History text builders ─────────────────────────────────────────────────
    _buildEmploymentHistoryText() {
        if (!this.employmentEntries || !this.employmentEntries.length) {
            this.resumeData = { ...this.resumeData, employmentHistory: '', employmentEntries: [] }; return;
        }
        this.employmentEntries = this.employmentEntries.map((e, idx) => ({ ...e, sortOrder: idx + 1 }));
        const lines = this.employmentEntries.map(emp => {
            let l = emp.positionTitle || ''; if (emp.organizationName) l += ' / ' + emp.organizationName;
            if (emp.city || emp.state) { l += ' – '; if (emp.city) l += emp.city; if (emp.state) l += (emp.city ? ', ' : '') + emp.state; }
            let d = ''; if (emp.startDate) d += formatDateUSA(emp.startDate); if (emp.endDate) d += ' - ' + formatDateUSA(emp.endDate); else if (emp.startDate) d += ' - Present';
            if (d) l += '\n' + d; if (emp.description) { const descStr = String(emp.description); const desc = descStr.trim().startsWith('<') ? descStr.replace(/\n/g, ' ') : descStr; l += '\n' + desc; } if (emp.jobDuties) l += '\n' + emp.jobDuties; return l;
        });
        const idOrder = this.employmentEntries.map(e => e.id).filter(id => id && String(id).length >= 15).join(',');
        const finalHistory = (idOrder ? `<!-- ID_ORDER:${idOrder} -->\n` : '') + lines.join('\n\n');
        this.resumeData = { ...this.resumeData, employmentHistory: finalHistory, employmentEntries: this.employmentEntries };
    }

    _buildEducationHistoryText() {
        if (!this.educationEntries || !this.educationEntries.length) {
            this.resumeData = { ...this.resumeData, educationHistory: '', educationEntries: [] }; return;
        }
        this.educationEntries = this.educationEntries.map((e, idx) => ({ ...e, sortOrder: idx + 1 }));
        const lines = this.educationEntries.map(edu => {
            let l = edu.degree || ''; if (edu.major) l += ' in ' + edu.major; if (edu.school) l += '\n' + edu.school; if (edu.city || edu.state) l += ' - ' + [edu.city, edu.state].filter(Boolean).join(', ');
            let d = ''; if (edu.startDate) d += formatDateUSA(edu.startDate); if (edu.endDate) d += ' - ' + formatDateUSA(edu.endDate); if (d) l += '\n' + d; if (edu.gpa) l += ' | GPA: ' + edu.gpa; return l;
        });
        const idOrder = this.educationEntries.map(e => e.id).filter(id => id && String(id).length >= 15).join(',');
        const finalHistory = (idOrder ? `<!-- ID_ORDER:${idOrder} -->\n` : '') + lines.join('\n\n');
        this.resumeData = { ...this.resumeData, educationHistory: finalHistory, educationEntries: this.educationEntries };
    }

    // ── Data sync to Apex ─────────────────────────────────────────────────────
    async _syncData() {
        if (!this.resolvedContactId) throw new Error('No Contact record ID. Open Resume Studio from a Contact record.');
        this._buildEmploymentHistoryText();
        this._buildEducationHistoryText();
        const standardFields = [
            'firstName', 'lastName', 'email', 'phone', 'mobile', 'title', 'summary', 'skills',
            'employmentHistory', 'educationHistory', 'boardCertifications', 'languagesSpoken',
            'licenseNumber', 'licenseIssuingState', 'mostProudAccomplishment', 'desiredPay',
            'employmentType', 'availabilityStatus', 'availableToStart', 'recommendation',
            'currentLocation', 'statesWillWork', 'candidateAiSummary'
        ];
        
        let dynamicFields = {};
        for (let key in this.resumeData) {
            if (!standardFields.includes(key) && key !== 'employmentEntries' && key !== 'educationEntries') {
                dynamicFields[key] = this.resumeData[key];
            }
        }

        // Send the selected template back to Salesforce so it saves
        dynamicFields['lastResumeTemplateId'] = this.selectedTemplateId;

        await updateCandidateData({
            contactId: this.resolvedContactId,
            firstName: this.resumeData.firstName || '', lastName: this.resumeData.lastName || '',
            email: this.resumeData.email || '', phone: this.resumeData.phone || '', mobile: this.resumeData.mobile || '',
            title: this.resumeData.title || '', summary: this.resumeData.summary || '', skills: this.resumeData.skills || '',
            employmentHistory: this.resumeData.employmentHistory || '', educationHistory: this.resumeData.educationHistory || '',
            boardCertifications: this.resumeData.boardCertifications || '', languagesSpoken: this.resumeData.languagesSpoken || '',
            licenseNumber: this.resumeData.licenseNumber || '', licenseIssuingState: this.resumeData.licenseIssuingState || '',
            mostProudAccomplishment: this.resumeData.mostProudAccomplishment || '', desiredPay: this.resumeData.desiredPay || '',
            employmentType: this.resumeData.employmentType || '', availabilityStatus: this.resumeData.availabilityStatus || '',
            availableToStart: this.resumeData.availableToStart || '', recommendation: this.resumeData.recommendation || '',
            currentLocation: this.resumeData.currentLocation || '', statesWillWork: this.resumeData.statesWillWork || '',
            candidateAiSummary: this.resumeData.candidateAiSummary || '',
            dynamicFieldsJson: JSON.stringify(dynamicFields)
        });
        if (this.employmentEntries.length > 0 || this.educationEntries.length > 0) {
            const cleanEmp = this.employmentEntries.map(({ isEditing, ...r }) => { let m = {}; for (let k in r) m[k] = r[k] != null ? String(r[k]) : null; return m; });
            const cleanEdu = this.educationEntries.map(({ isEditing, ...r }) => { let m = {}; for (let k in r) m[k] = r[k] != null ? String(r[k]) : null; return m; });
            await upsertRelatedHistories({ contactId: this.resolvedContactId, employmentEntries: cleanEmp, educationEntries: cleanEdu });
        }
    }

    // ── Toolbar event handlers ────────────────────────────────────────────────

    handleUploadResume() {
        const parser = this.template.querySelector('c-resume-upload-parser');
        if (parser) {
            if (this.resolvedContactId && !parser.recordId) parser.recordId = this.resolvedContactId;
            parser.openModal();
        }
    }

    async handleToggleEdit() {
        if (this.isEditing) {
            try {
                this.isLoading = true;
                this.loadingMessage = 'Saving changes...';
                await this._syncData();
            } catch (e) {
                this._showToast('Warning', 'Failed to save changes: ' + this._getErrorMessage(e), 'warning');
            } finally {
                this.isLoading = false;
            }
        } else {
            // Entering edit mode: always reload fresh data from Salesforce so that
            // picklist/multipicklist values are read from the Contact record (not stale AI-parsed data).
            this._parsedDataLoaded = false;
            this.loadCandidateData();
        }
        this.isEditing = !this.isEditing;
    }

    // ── FIX: was calling this._syncCandidateData() which does not exist ───────
    // ── Correct method name is this._syncData() ───────────────────────────────
    async handleDownloadPDF() {
        try {
            this.isLoading = true;
            this.loadingMessage = 'Saving resume data…';
            this.errorMessage = '';

            // Save latest edits to Salesforce before opening PDF
            await this._syncData();

            const dl = this.template.querySelector('c-rsp-download');
            if (!dl) throw new Error('Download component not found.');

            // Push latest state imperatively so VF page gets fresh data
            dl.recordId = this.resolvedContactId;
            dl.selectedTemplateId = this.selectedTemplateId;
            dl.selectedVfPage = this.selectedVfPage;
            dl.logoUrl = this._safeLogoUrl;
            dl.candidateName = this.fullName || 'Candidate';
            dl.resumeData = this.resumeData;

            await dl.triggerDownload();

        } catch (e) {
            this.errorMessage = this._getErrorMessage(e);
            this._showToast('Download Failed', this._getErrorMessage(e), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    async handleOpenEmail() {
        if (!this.resolvedContactId) { this._showToast('No Record', 'Please open Resume Studio from a Contact record.', 'error'); return; }
        try {
            this.isLoading = true;
            this.loadingMessage = 'Processing Request...';
            await this._syncData();
            const downloader = this.template.querySelector('c-rsp-download');
            if (!downloader) throw new Error('Download component not found.');
            downloader.recordId = this.resolvedContactId;
            downloader.selectedTemplateId = this.selectedTemplateId;
            downloader.selectedVfPage = this.selectedVfPage;
            downloader.logoUrl = this._safeLogoUrl;
            downloader.candidateName = this.fullName || 'Candidate';
            const pdfRes = await downloader.savePdf();
            if (!pdfRes || !pdfRes.contentDocumentId) throw new Error('PDF generation failed.');
            this.contentDocumentId = pdfRes.contentDocumentId;
            const emailCmp = this.template.querySelector('c-rsp-email');
            if (emailCmp) {
                emailCmp.recordId = this.resolvedContactId;
                emailCmp.candidateName = this.fullName || 'Candidate';
                await emailCmp.open(this.contentDocumentId);
            }
        } catch (e) {
            this._showToast('Email Failed', this._getErrorMessage(e), 'error');
        } finally { this.isLoading = false; }
    }

    handleEmailSent() {
        this._showToast('Email on its way', 'The resume is being sent to the recipient(s).', 'success');
    }

    async handleAttach() {
        if (!this.resolvedContactId) { this._showToast('No Record', 'Please open Resume Studio from a Contact record.', 'error'); return; }
        try {
            this.isLoading = true;
            this.loadingMessage = 'Capturing High-Fidelity PDF...';
            await this._syncData();

            const downloader = this.template.querySelector('c-rsp-download');
            if (!downloader) throw new Error('Download component not found.');

            downloader.recordId = this.resolvedContactId;
            downloader.selectedTemplateId = this.selectedTemplateId;
            downloader.selectedVfPage = this.selectedVfPage;
            downloader.logoUrl = this._safeLogoUrl;
            downloader.candidateName = this.fullName || 'Candidate';

            const pdfRes = await downloader.savePdf();
            if (!pdfRes || !pdfRes.contentDocumentId) throw new Error('PDF generation failed.');

            this.contentDocumentId = pdfRes.contentDocumentId;

            this._showToast('Attached', 'Successfully attached.', 'success');
        } catch (e) {
            this._showToast('Attach Failed', this._getErrorMessage(e), 'error');
        } finally { this.isLoading = false; }
    }

    async handleSubmitCandidate() {
        if (!this.resolvedContactId) { this._showToast('No Record', 'Please open Resume Studio from a Contact record.', 'error'); return; }
        this.errorMessage = '';
        try {
            this.isLoading = true; this.loadingMessage = 'Saving candidate data…';
            try { await this._syncData(); } catch (syncErr) {
                this._showToast('Warning', 'Some fields may not have saved: ' + this._getErrorMessage(syncErr), 'warning');
            }
            this.loadingMessage = 'Generating Final Resume PDF…';
            const downloader = this.template.querySelector('c-rsp-download');
            if (!downloader) throw new Error('Download component not found.');
            downloader.recordId = this.resolvedContactId;
            downloader.selectedTemplateId = this.selectedTemplateId;
            downloader.selectedVfPage = this.selectedVfPage;
            downloader.logoUrl = this._safeLogoUrl;
            downloader.candidateName = this.fullName || 'Candidate';
            const pdfRes = await downloader.savePdf();
            if (!pdfRes || !pdfRes.contentDocumentId) throw new Error('PDF generation failed.');
            this.contentDocumentId = pdfRes.contentDocumentId;
            this.preSelectedResumeId = this.contentDocumentId;
            this.preSelectedResumeName = pdfRes.fileName || 'RSPB_Resume.pdf';

            // Pre-create the InlinePreview attachment on the Contact so the
            // Resume Stage can immediately show the preview when the wizard opens.
            // (No submission record exists yet at this point, so we use the Contact.)
            this.preSelectedResumeAttachmentId = null;
            try {
                const attId = await createInlinePreviewAttachment({
                    sourceDocId: this.contentDocumentId,
                    recordId: this.resolvedContactId
                });
                this.preSelectedResumeAttachmentId = attId || null;
            } catch (attErr) {
                // Non-fatal: the Resume Stage will retry on its own
                console.warn('[rspLayout] Could not pre-create InlinePreview:', attErr);
            }

            this.showSubmissionWizard = true;
        } catch (e) {
            const msg = this._getErrorMessage(e);
            this._showToast('Error Preparing Submission', msg, 'error');
            this.errorMessage = 'Submit failed: ' + msg;
        } finally { this.isLoading = false; }
    }

    closeSubmissionWizard() { this.showSubmissionWizard = false; }

    handleSubmissionSuccess(event) {
        this.showSubmissionWizard = false;
        const resultId = event.detail ? event.detail.resultId : null;

        // Dispatch closemodal to VF page wrapper (secondary signal alongside postMessage)
        if (resultId) {
            this.dispatchEvent(new CustomEvent('closemodal', {
                detail: { recordId: resultId },
                bubbles: true
            }));

            // Standard Lightning navigation (for Quick Actions)
            try {
                this[NavigationMixin.Navigate]({
                    type: 'standard__recordPage',
                    attributes: {
                        recordId: resultId,
                        actionName: 'view'
                    }
                });
            } catch (e) {
                window.location.href = '/' + resultId;
            }

            // Close Quick Action Modal (delayed to ensure navigation fires first)
            setTimeout(() => {
                this.dispatchEvent(new CloseActionScreenEvent());
            }, 750);
        }
    }

    handleTemplateSelect(event) {
        this.selectedTemplateId = event.detail.templateId;
        this.selectedVfPage = event.detail.vfPage;
        this.isEditing = false;
    }



    handleResumeDataChange(event) {
        const { field, value } = event.detail;
        this.resumeData = { ...this.resumeData, [field]: value };
    }

    handleEmploymentChange(event) {
        this.employmentEntries = event.detail.entries;
        this._buildEmploymentHistoryText();
    }

    handleEducationChange(event) {
        this.educationEntries = event.detail.entries;
        this._buildEducationHistoryText();
    }

    handlePhotoChange(event) {
        const { photoUrl } = event.detail;
        this.photoUrl = photoUrl || '';
    }

    handleCustomFieldChange(event) {
        const { customFieldsJSON } = event.detail;
        this.resumeData = {
            ...this.resumeData,
            customFields: customFieldsJSON || '{}'
        };
    }

    async handleEditorClosed() {
        if (this.isEditing) {
            try {
                this.isLoading = true;
                this.loadingMessage = 'Saving changes...';
                await this._syncData();
            } catch (e) {
                this._showToast('Warning', 'Failed to save changes: ' + this._getErrorMessage(e), 'warning');
            } finally {
                this.isLoading = false;
            }
        }
        this.isEditing = false;
    }

    handleFieldSettingsChange(event) {
        // Receives contactFieldSettings from rspEditor whenever a field is toggled
        // or when the editor loads its saved preferences on mount.
        this.fieldSettings = { ...event.detail.settings };
    }

    async handleGenerateResume(event) {
        const { parsedData } = event.detail || {};
        // Note: we intentionally do not overwrite this.resolvedContactId with event.detail.contactId
        // because the parser may pass the Job_Applicant__c ID instead of the Contact ID.
        if (parsedData) {
            this._parsedDataLoaded = true;
            this.loadParsedResumeData(parsedData);

            // Automatically save the newly parsed data to Salesforce so it survives a page reload
            try {
                this.isLoading = true;
                this.loadingMessage = 'Saving parsed data...';
                await this._syncData();
            } catch (err) {
                console.error('[rspLayout] Failed to auto-save parsed data:', err);
                this._showToast('Warning', 'Resume was parsed, but failed to save automatically: ' + this._getErrorMessage(err), 'warning');
            } finally {
                this.isLoading = false;
                // Delay the iframe refresh slightly so Salesforce has time to
                // fully commit the DML before the VF page queries the Contact.
                setTimeout(() => {
                    const previewCmp = this.template.querySelector('c-rsp-preview');
                    if (previewCmp) previewCmp.refresh();
                }, 1500);
            }
        }
    }

    async handleInlineResumeConfirmed(event) {
        const { parsedData, resumeData, contactId, contentDocumentId } = event.detail || {};
        if (contactId && !this.resolvedContactId) this.resolvedContactId = contactId;
        if (contentDocumentId) this.contentDocumentId = contentDocumentId;
        if (parsedData) {
            this._parsedDataLoaded = true;
            this.loadParsedResumeData(parsedData);
        } else if (resumeData) {
            this._parsedDataLoaded = true;
            this.resumeData = { ...this.resumeData, ...resumeData };
            this._buildEmploymentHistoryText();
            this._buildEducationHistoryText();
            this.isOpen = true;
            this.isEditing = false;
        }

        // Automatically save the newly parsed data to Salesforce so it survives a page reload
        try {
            this.isLoading = true;
            this.loadingMessage = 'Saving parsed data...';
            await this._syncData();
        } catch (err) {
            console.error('[rspLayout] Failed to auto-save parsed data:', err);
            this._showToast('Warning', 'Resume was parsed, but failed to save automatically: ' + this._getErrorMessage(err), 'warning');
        } finally {
            this.isLoading = false;
        }

        // Delay the iframe refresh slightly so Salesforce has time to
        // fully commit the DML before the VF page queries the Contact.
        setTimeout(() => {
            const previewCmp = this.template.querySelector('c-rsp-preview');
            if (previewCmp) previewCmp.refresh();
        }, 1500);

        const parser = this.template.querySelector('c-resume-upload-parser');
        if (parser && typeof parser.onResumeConfirmed === 'function') parser.onResumeConfirmed();
    }

    handleClose() {
        if (this.recordId) {
            const targetId = this.jobApplicantId || this.recordId;

            // Dispatch event for VF page wrapper to catch
            this.dispatchEvent(new CustomEvent('closemodal', {
                bubbles: true,
                detail: { recordId: targetId }
            }));

            // Fallback for standard Lightning navigation if not in VF Lightning Out
            try {
                this[NavigationMixin.Navigate]({
                    type: 'standard__recordPage',
                    attributes: {
                        recordId: targetId,
                        actionName: 'view'
                    }
                });
            } catch (e) {
                window.location.href = '/' + targetId;
            }

            // Close Quick Action Modal (delayed to ensure navigation fires first)
            setTimeout(() => {
                this.dispatchEvent(new CloseActionScreenEvent());
            }, 750);
        }
    }

    _resetState() {
        this.isEditing = false;
        this._setDefaultTemplate();
        this.errorMessage = '';
        this.contentDocumentId = '';
        this.photoUrl = '';
        this._dataLoaded = false;
        this._modalRequested = false;
        this._parsedDataLoaded = false;
        this.employmentEntries = [];
        this.educationEntries = [];
        this.showSubmissionWizard = false;
        this.preSelectedResumeId = null;
        this.preSelectedResumeName = '';

        // reset any needed toolbar state if applicable
        this.resumeData = {
            firstName: '', lastName: '', title: '', email: '', phone: '', mobile: '',
            currentLocation: '', linkedInUrl: '', primarySpecialty: '', professionalDiscipline: '',
            yearsOfExperience: '', summary: '', skills: '', employmentHistory: '', educationHistory: '',
            boardCertifications: '', licenseNumber: '', licenseIssuingState: '', languagesSpoken: '',
            statesWillWork: '', mostProudAccomplishment: '', desiredPay: '', employmentType: '',
            availabilityStatus: '', availableToStart: '', recommendation: ''
        };
    }

    // ── Helpers ───────────────────────────────────────────────────────────────
    _showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    closeCustomToast() {
        // No-op since customToast is removed
    }

    _getErrorMessage(err) {
        if (!err) return 'Unknown error.';
        if (err.body?.message) return err.body.message;
        if (err.message) return err.message;
        return JSON.stringify(err);
    }
}