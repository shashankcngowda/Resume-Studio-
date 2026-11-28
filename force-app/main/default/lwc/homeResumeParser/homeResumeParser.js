import { LightningElement, track, wire } from 'lwc';
import { ShowToastEvent }  from 'lightning/platformShowToastEvent';
import LightningConfirm    from 'lightning/confirm';
import { NavigationMixin } from 'lightning/navigation';
import { loadScript, loadStyle } from 'lightning/platformResourceLoader';
import mammothScript       from '@salesforce/resourceUrl/mammoth';
import jszipScript         from '@salesforce/resourceUrl/jszip';
import { extractPdfText, isPdfFile } from 'c/pdfTextExtractor';
import { extractDocText, isZipFile } from 'c/docTextExtractor';
import { ocrImage, ocrPdf, isImageFile } from 'c/ocrTextExtractor';

// Fewer than this many letters means the PDF has no real text layer (scanned / image-only)
const MIN_PDF_TEXT_LETTERS = 50;
function hasReadableText(text) {
    return !!text && text.replace(/[^A-Za-z]/g, '').length >= MIN_PDF_TEXT_LETTERS;
}
import hideHeaderCss       from '@salesforce/resourceUrl/HideAppPageHeader';

import parseAndCreateContact from '@salesforce/apex/HomeResumeParserController.parseAndCreateContact';
import resolveDuplicate      from '@salesforce/apex/HomeResumeParserController.resolveDuplicateWithRules';
import getDuplicateUpdatePreview from '@salesforce/apex/HomeResumeParserController.getDuplicateUpdatePreview';
import getLogFieldChanges    from '@salesforce/apex/HomeResumeParserController.getLogFieldChanges';
import getParsingStats       from '@salesforce/apex/HomeResumeParserController.getParsingStats';
import getRecentLogs         from '@salesforce/apex/HomeResumeParserController.getRecentLogs';
import retrySingleInstantParse from '@salesforce/apex/HomeResumeParserController.retrySingleInstantParse';
import getParserSettings     from '@salesforce/apex/HomeResumeParserController.getParserSettings';
import getContactFieldLabels from '@salesforce/apex/HomeResumeParserController.getContactFieldLabels';
import getLiveDuplicateContacts from '@salesforce/apex/HomeResumeParserController.getLiveDuplicateContacts';
// ─── NEW: Assignments Panel imports ─────────────────────────────────────────
import getFormFields         from '@salesforce/apex/HomeResumeParserController.getFormFields';
import getMultiSelectPicklistMetadata from '@salesforce/apex/HomeResumeParserController.getMultiSelectPicklistMetadata';
import getJobObjectApiName   from '@salesforce/apex/HomeResumeParserController.getJobObjectApiName';
import getRecentJobs         from '@salesforce/apex/HomeResumeParserController.getRecentJobs';

function stripNs(obj) {
    if (!obj || typeof obj !== 'object') return obj;
    const newObj = {};
    for (const key in obj) {
        let newKey = key;
        if (key.indexOf('__') !== -1 && key.endsWith('__c')) {
            const parts = key.split('__');
            if (parts.length === 3) {
                newKey = parts[1] + '__' + parts[2];
            }
        }
        newObj[newKey] = obj[key];
    }
    return newObj;
}

// Values longer than this are cut to one line in the Review / View Changes modals and get a "Show full" toggle
const REVIEW_TRUNCATE_LENGTH = 32;

// Files above this can't be sent to Apex: base64 adds ~33%, and an LWC → Apex request is capped at ~4 MB.
// Larger DOCX files get their images compressed for the attached copy; larger PDFs/images are rejected up front.
const MAX_FILE_BYTES = 3 * 1024 * 1024;
const MAX_IMAGE_DIMENSION = 1600;
const MIN_IMAGE_BYTES_TO_SHRINK = 100 * 1024;

const STATUS = {
    PENDING   : 'pending',
    EXTRACTING: 'extracting',
    READING   : 'reading',
    READY     : 'ready',
    PARSING   : 'parsing',
    QUEUED    : 'queued',
    PROCESSING: 'processing',
    DONE      : 'done',
    ERROR     : 'error',
    DUPLICATE : 'duplicate'
};

export default class HomeResumeParser extends NavigationMixin(LightningElement) {

    @track isBatchParsing = false;
    @track showOnlyFailed = false;
    @track showOnlyDuplicates = false;
    @track bulkDuplicateAction = 'Update';
    @track parseError     = '';
    @track fileQueue      = [];
    @track recentLogs     = [];
    @track historySelectedTime = 'current';
    @track showHistoryBtn = true;
    @track showClearBtn = true;
    @track showInstantParseBtn = true;
    // Modals
    @track isAnalyticsModalOpen = false;
    @track isUsageModalOpen = false;
    @track isMultipleDupeModalOpen = false;
    @track currentMultipleDupes = [];
    currentMultipleDupeEntryId = null;

    // Custom Duplicate File Prompt State
    @track isDuplicateModalOpen = false;
    @track duplicateFilesList = [];
    duplicatePromptResolver = null;
    
    @track selectedAccountId;
    @track selectedJobId;
    @track multipleDupeColumns;
    // ─── NEW: Assignments Panel state ────────────────────────────────────────
    @track dynamicFormFields  = [];
    @track visibleFormFields  = [];
    @track formFieldsLoaded   = false;
    @track isFieldSettingsModalOpen = false;
    @track fieldRows          = [];
    @track fieldSettings      = [];
    @track recentJobs         = [];
    initialFieldSettings      = [];
    draggedFieldId            = null;
    
    // Action Visibility
    @track showAllowAction = true;
    @track showUpdateAction = true;
    @track showSkipAction = true;
    
    @track usageData = {
        totalSuccess: 0,
        totalFailed : 0,
        currentlyProcessing: 0,
        currentlyQueued: 0,
        successRate : 0
    };
    @track usageLoading = true;
    @track usageError   = '';

    _mammothLoaded  = false;
    _jszipLoaded    = false;
    _createdContacts = [];

    connectedCallback() {
        this.loadSettings();
        this.loadUsage();
        this.loadRecentLogs();
        loadStyle(this, hideHeaderCss).catch(err => console.error('Error loading hideHeader CSS:', err));
        // ─── NEW: Load recent jobs for quick-select chips ─────────────────
        getRecentJobs()
            .then(result => { if (result && result.length > 0) this.recentJobs = result; })
            .catch(err  => console.error('Error fetching recent jobs:', err));
    }

    disconnectedCallback() {
        if (this._historyPoller) {
            clearInterval(this._historyPoller);
            this._historyPoller = null;
        }
    }

    async loadSettings() {
        try {
            const rawSettings = await getParserSettings();
            if (rawSettings) {
                const settings = stripNs(rawSettings);
                
                if (settings.Hide_Allow_Action__c === true) this.showAllowAction = false;
                if (settings.Hide_Update_Action__c === true) this.showUpdateAction = false;
                if (settings.Hide_Skip_Action__c === true) this.showSkipAction = false;
                
                if (settings.Hide_History_Action__c === true) this.showHistoryBtn = false;
                if (settings.Hide_Clear_Action__c === true) this.showClearBtn = false;
                if (settings.Hide_Instant_Parse_Action__c === true) this.showInstantParseBtn = false;
                
                if (settings.Default_Account_Id__c) {
                    this.selectedAccountId = settings.Default_Account_Id__c;
                }
                
                if (settings.Duplicate_Table_Columns__c) {
                    const fields = settings.Duplicate_Table_Columns__c.split(',').map(s => s.trim()).filter(Boolean);
                    if (fields.length > 0) {
                        try {
                            const labelsMap = await getContactFieldLabels({ apiNames: fields });
                            let newCols = [
                                { label: 'Name', fieldName: 'contactUrl', type: 'url', typeAttributes: { label: { fieldName: 'Name' }, target: '_blank' } }
                            ];
                            for(let apiName of fields) {
                                if(apiName.toLowerCase() !== 'name') {
                                    newCols.push({ label: labelsMap[apiName] || apiName, fieldName: apiName });
                                }
                            }
                            this.multipleDupeColumns = newCols;
                        } catch(labelErr) {
                            console.error('Error fetching field labels:', labelErr);
                        }
                    }
                }
            }
        } catch(e) {
            console.error('Error loading custom settings:', e);
        }
    }

    async loadRecentLogs() {
        try {
            const result = await getRecentLogs();
            
            let currentSessionLabel = null;
            let lastDate = null;

            this.recentLogs = result.map((rawLog, index) => {
                const log = stripNs(rawLog);
                const dateObj = new Date(log.CreatedDate);
                
                if (index === 0) {
                    currentSessionLabel = dateObj.toLocaleDateString() + ', ' + dateObj.toLocaleTimeString([], {hour: '2-digit', minute:'2-digit'});
                    lastDate = dateObj;
                } else {
                    const diffMinutes = Math.abs(lastDate - dateObj) / (1000 * 60);
                    if (diffMinutes > 5) {
                        currentSessionLabel = dateObj.toLocaleDateString() + ', ' + dateObj.toLocaleTimeString([], {hour: '2-digit', minute:'2-digit'});
                    }
                    lastDate = dateObj;
                }

                const dateStr = currentSessionLabel;
                
                let hasJson = false;
                let parsedJsonObj = null;
                let dupesList = [];
                let parsedContact = null;
                
                if (log.Parsed_JSON__c) {
                    try {
                        parsedJsonObj = JSON.parse(log.Parsed_JSON__c);
                        if (parsedJsonObj && parsedJsonObj._duplicateContacts) {
                            hasJson = true;
                            dupesList = parsedJsonObj._duplicateContacts;
                            parsedContact = parsedJsonObj._parsedContact;
                        }
                    } catch(e) {}
                }
                
                const isAbandonedDuplicate = log.Status__c === 'Processing' && log.Result__c && log.Result__c.includes('Duplicate');
                const isAwaiting = isAbandonedDuplicate && hasJson;
                const isError = log.Status__c === 'Failed' || (isAbandonedDuplicate && !hasJson);

                // PRESERVE ACTIVE UI STATE (Duplicate resolution or active parsing)
                if (this.recentLogs) {
                    const existing = this.recentLogs.find(l => l.id === log.Id);
                    if (existing && (existing.statusIsDuplicate || existing.statusIsProcessing)) {
                        // Only preserve if the DB status hasn't moved on to Completed or Failed
                        if (log.Status__c !== 'Completed' && log.Status__c !== 'Failed') {
                            // If the existing state doesn't have the duplicate UI yet but it is Awaiting, we let it update
                            if (!(!existing.statusIsDuplicate && isAwaiting && existing.statusIsProcessing === false)) {
                                return existing;
                            }
                        }
                    }
                }
                
                return {
                    ...log,
                    isQueued: log.Status__c === 'Queued',
                    isProcessing: log.Status__c === 'Processing' && !isAbandonedDuplicate,
                    isCompleted: log.Status__c === 'Completed',
                    isFailed: isError,
                    isAwaiting: isAwaiting,
                    isError: isError,
                    formattedDate: dateStr,
                    isHistory: true,
                    // map properties so the UI list handles it cleanly:
                    id: log.Id,
                    name: log.File_Name__c,
                    contactId: log.Candidate__c,
                    contactUrl: log.Candidate__c ? `/lightning/r/Contact/${log.Candidate__c}/view` : null,
                    logId: log.Id,
                    error: isError ? log.Result__c : null,
                    statusIsQueued: log.Status__c === 'Queued',
                    statusIsProcessing: log.Status__c === 'Processing' && !isAbandonedDuplicate,
                    statusIsDone: log.Status__c === 'Completed',
                    statusIsError: isError,
                    statusIsDuplicate: isAwaiting,
                    canReparse: log.Status__c === 'Completed' || isError,
                    iconName: 'utility:page',
                    // Duplicate UI properties:
                    duplicateContacts: dupesList,
                    hasMultipleDuplicates: dupesList.length > 1,
                    duplicateContactId: dupesList.length > 0 ? dupesList[0].Id : null,
                    parsedContact: parsedContact,
                    parsedJsonStr: log.Parsed_JSON__c,
                    hasFieldChanges: log.Status__c === 'Completed' && !!log.Result__c && log.Result__c.startsWith('Success! Contact updated'),
                    base64: '' // Handled by Apex resolving with logId
                };
            });
            
            // If there's no active queue polling, start polling for recent logs
            // Wait, we can just poll it directly in the background
            if(!this._historyPoller) {
                this._historyPoller = setInterval(() => {
                    this.loadRecentLogs();
                }, 10000);
            }
        } catch(e) {
            console.error('Error loading recent logs:', e);
        }
    }
    
    // --- Handle Record Selection ---
    handleAccountChange(event) {
        this.selectedAccountId = event.detail.recordId;
    }


    async loadUsage() {
        this.usageLoading = true;
        this.usageError   = '';
        try {
            const data = await getParsingStats();
            if (data && data.success) {
                this.usageData = {
                    totalSuccess: this.fmt(data.totalSuccess ?? 0),
                    totalFailed : this.fmt(data.totalFailed  ?? 0),
                    currentlyProcessing: this.fmt(data.currentlyProcessing ?? 0),
                    currentlyQueued: this.fmt(data.currentlyQueued ?? 0),
                    successRate : data.successRate ?? 0
                };
            } else {
                this.usageError = (data && data.error) ? data.error : 'Failed to load usage.';
            }
        } catch (e) {
            this.usageError = e.body ? e.body.message : e.message;
        } finally {
            this.usageLoading = false;
        }
    }

    fmt(n) {
        return Number(n).toLocaleString('en-US');
    }

    get successRateStyle() {
        const pct = Math.min(100, this.usageData.successRate ?? 0);
        let color = '#0176D3'; // Brand blue
        if (pct < 80) color = '#E28705'; // Warning orange
        if (pct < 50) color = '#BA0517'; // Error red
        return `width:${pct}%; background-color:${color}; height:100%; transition:width 0.5s;`;
    }

    openAnalyticsModal() {
        this.isAnalyticsModalOpen = true;
        this.loadUsage();
    }

    closeAnalyticsModal() {
        this.isAnalyticsModalOpen = false;
        if(this._analyticsPoller) {
            clearInterval(this._analyticsPoller);
            this._analyticsPoller = null;
        }
    }

    get isCurrentSession() {
        return this.historySelectedTime === 'current';
    }

    get historyDropdownOptions() {
        const options = [];
        const seen = new Set();
        
        for(let log of this.recentLogs) {
            if(!log.formattedDate) continue;
            if(!seen.has(log.formattedDate)) {
                seen.add(log.formattedDate);
                const count = this.recentLogs.filter(l => l.formattedDate === log.formattedDate).length;
                options.push({
                    value: log.formattedDate,
                    label: `${log.formattedDate} (${count} files)`,
                    checked: this.historySelectedTime === log.formattedDate
                });
            }
        }
        return options.slice(0, 6);
    }

    get displayedQueue() {
        let q = [];
        if(this.isCurrentSession) {
            q = this.fileQueue;
        } else {
            q = this.recentLogs.filter(l => l.formattedDate === this.historySelectedTime);
        }
        if (this.showOnlyDuplicates) {
            return q.filter(l => l.status === STATUS.DUPLICATE || l.statusIsDuplicate);
        }
        if (this.showOnlyFailed && !this.isCurrentSession) {
            return q.filter(l => l.statusIsError);
        }
        return q;
    }

    toggleDuplicateFilter() {
        this.showOnlyDuplicates = !this.showOnlyDuplicates;
        if(this.showOnlyDuplicates) this.showOnlyFailed = false;
    }

    get duplicateFilterIconVariant() {
        return this.showOnlyDuplicates ? 'brand' : 'bare';
    }
    
    get showDuplicateBulkOptions() {
        const dupeCount = this.displayedQueue.filter(f => f.status === STATUS.DUPLICATE || f.statusIsDuplicate).length;
        return dupeCount > 1;
    }
    
    bulkDuplicateAction = '';
    get bulkDuplicateOptions() {
        let opts = [{ label: 'Select Action...', value: '' }];
        if (this.showSkipAction) opts.push({ label: 'Skip All', value: 'Skip' });
        if (this.showUpdateAction) opts.push({ label: 'Update All (Latest)', value: 'Update' });
        if (this.showAllowAction) opts.push({ label: 'Allow All (New Contacts)', value: 'Allow' });
        return opts;
    }

    @track multipleDupeColumns = [
        { label: 'Name', fieldName: 'contactUrl', type: 'url', typeAttributes: { label: { fieldName: 'Name' }, target: '_blank' } },
        { label: 'Email', fieldName: 'Email' },
        { label: 'Phone', fieldName: 'Phone' }
    ];
    currentMultipleDupesData = [];
    selectedDupeIds = [];

    get disableUpdateSelected() {
        return this.selectedDupeIds.length === 0;
    }
    
    handleBulkDuplicateActionChange(event) {
        this.bulkDuplicateAction = event.detail.value;
    }
    
    async applyBulkDuplicateAction() {
        if (!this.bulkDuplicateAction) {
            this.showToast('Error', 'Please select a bulk action', 'error');
            return;
        }
        const dupes = this.displayedQueue.filter(f => f.status === STATUS.DUPLICATE || f.statusIsDuplicate);
        for(let entry of dupes) {
            let targetDupeId = entry.duplicateContactId;
            if(!targetDupeId && entry.duplicateContacts && entry.duplicateContacts.length > 0) {
                targetDupeId = entry.duplicateContacts[0].Id;
            }
            await this.resolveSingleDuplicate(entry.id, this.bulkDuplicateAction, targetDupeId);
        }
        this.showToast('Success', `Applied ${this.bulkDuplicateAction} to all duplicates`, 'success');
    }

    async handleInlineDuplicateAction(event) {
        const entryId = event.target.dataset.id;
        const action = event.target.dataset.action;
        const dupeId = event.target.dataset.dupeid;
        if (action === 'Update') {
            const entry = this._findDupeEntry(entryId);
            if (!entry) return;
            let targetId = dupeId || entry.duplicateContactId;
            if (!targetId && entry.duplicateContacts && entry.duplicateContacts.length > 0) {
                targetId = entry.duplicateContacts[0].Id;
            }
            await this.openReviewModal(entryId, [targetId]);
            return;
        }
        await this.resolveSingleDuplicate(entryId, action, dupeId);
    }

    _findDupeEntry(entryId) {
        return this.fileQueue.find(f => f.id === entryId) || this.recentLogs.find(f => f.id === entryId);
    }

    // --- Review Changes Modal (Old candidate data vs New resume data) ---

    isReviewModalOpen = false;
    reviewLoading = false;
    reviewEntryId = null;
    @track reviewTargets = [];

    get reviewRuleOptions() {
        return [
            { label: 'Always Update', value: 'Always Update' },
            { label: 'Update if Empty', value: 'Update if Empty' },
            { label: 'Skip', value: 'Skip' }
        ];
    }

    get hasMultipleReviewTargets() {
        return this.reviewTargets.length > 1;
    }

    get singleReviewTarget() {
        return this.reviewTargets.length === 1 ? this.reviewTargets[0] : null;
    }

    get disableReviewConfirm() {
        return this.reviewLoading || this.reviewTargets.length === 0;
    }

    _decorateReviewRow(row) {
        const oldEmpty = !row.oldValue;
        let outcome;
        let outcomeClass;
        if (row.rule === 'Skip') {
            outcome = 'Will be skipped';
            outcomeClass = 'rv-tag rv-tag-skip';
        } else if (!row.isChanged) {
            outcome = 'No change';
            outcomeClass = 'rv-tag rv-tag-same';
        } else if (row.rule === 'Update if Empty' && !oldEmpty) {
            outcome = 'Keeps current value';
            outcomeClass = 'rv-tag rv-tag-skip';
        } else {
            outcome = 'Will update';
            outcomeClass = 'rv-tag rv-tag-update';
        }
        const willUpdate = outcome === 'Will update';
        return {
            ...row,
            ...this._expandProps(row.oldValue, row.newValue, row.expanded),
            oldDisplay: oldEmpty ? '—' : row.oldValue,
            outcome,
            outcomeClass,
            rowClass: willUpdate ? 'rv-row rv-row-update' : 'rv-row rv-row-muted'
        };
    }

    // Long values are truncated to one line; "Show full" expands the row to show the whole Old and New text.
    _expandProps(oldValue, newValue, expanded) {
        const isLong = (oldValue || '').length > REVIEW_TRUNCATE_LENGTH || (newValue || '').length > REVIEW_TRUNCATE_LENGTH;
        const isExpanded = isLong && !!expanded;
        return {
            expanded: isExpanded,
            isLong,
            toggleLabel: isExpanded ? 'Show less ▴' : 'Show full ▾',
            oldClass: isExpanded ? 'rv-col-val rv-old rv-expanded' : 'rv-col-val rv-old',
            newClass: isExpanded ? 'rv-col-val rv-new rv-expanded' : 'rv-col-val rv-new'
        };
    }

    handleReviewRowToggle(event) {
        event.preventDefault();
        const contactId = event.currentTarget.dataset.contact;
        const fieldApi = event.currentTarget.dataset.field;
        this.reviewTargets = this.reviewTargets.map(t => {
            if (t.contactId !== contactId) return t;
            return {
                ...t,
                fields: t.fields.map(f => (f.fieldApi === fieldApi ? this._decorateReviewRow({ ...f, expanded: !f.expanded }) : f))
            };
        });
    }

    handleChangesRowToggle(event) {
        event.preventDefault();
        const key = event.currentTarget.dataset.key;
        this.changesEntries = this.changesEntries.map(e => ({
            ...e,
            changes: e.changes.map(c => (c.key === key ? { ...c, ...this._expandProps(c.oldValue, c.newValue, !c.expanded) } : c))
        }));
    }

    _decorateReviewTarget(target) {
        const fields = target.fields.map(f => this._decorateReviewRow(f));
        const updateCount = fields.filter(f => f.outcome === 'Will update').length;
        const history = (target.history || []).map(h => this._decorateHistorySection(h));
        const replacedLabels = history.filter(h => h.willReplace).map(h => h.label);
        const addedParts = history.filter(h => h.willAdd).map(h => `${h.addCount} ${h.label}`);
        let summary = `${updateCount} of ${fields.length} field(s) will be updated`;
        if (replacedLabels.length > 0) {
            summary += ` · ${replacedLabels.join(', ')} will be replaced`;
        }
        if (addedParts.length > 0) {
            summary += ` · ${addedParts.join(', ')} record(s) will be added`;
        }
        return {
            ...target,
            fields,
            history,
            hasHistory: history.length > 0,
            hasFields: fields.length > 0,
            tabLabel: `${target.contactName} (${updateCount})`,
            summary
        };
    }

    get historyRuleOptions() {
        return [
            { label: 'Replace', value: 'Replace' },
            { label: 'Add new only', value: 'Add new only' },
            { label: 'Keep existing', value: 'Keep existing' }
        ];
    }

    // History section (Employment, Education, ...): old records vs new records,
    // with a Replace / Add new only / Keep existing rule.
    _decorateHistorySection(h) {
        const keep = h.rule === 'Keep existing';
        const addNew = h.rule === 'Add new only';
        const decorateRecords = (records, side) => (records || []).map((r, i) => {
            const key = `${h.objectName}_${side}_${i}`;
            const status = r.status || 'Same';
            // What the tag shows depends on the rule: with "Add new only" old records are all kept,
            // and resume entries that already exist are not added.
            let shownStatus = status;
            if (addNew && side === 'old') {
                shownStatus = 'Same';
            } else if (addNew && side === 'new' && status !== 'New') {
                shownStatus = 'Exists';
            }
            const hasDetails = r.details && r.details.length > 0;
            return {
                ...r,
                key,
                status,
                shownStatus,
                shownLabel: shownStatus === 'Exists' ? 'Already exists' : shownStatus,
                hasDetails,
                expanded: !!r.expanded,
                toggleLabel: r.expanded ? 'Hide details ▴' : 'Details ▾',
                details: (r.details || []).map((d, j) => ({ ...d, key: `${key}_${j}` })),
                showStatus: shownStatus !== 'Same',
                statusClass: 'rv-tag rv-tag-hist-' + shownStatus.toLowerCase(),
                cardClass: 'rv-hist-card rv-hist-card-' + shownStatus.toLowerCase()
            };
        });
        const oldRecords = decorateRecords(h.oldRecords, 'old');
        const newRecords = decorateRecords(h.newRecords, 'new');
        const addCount = newRecords.filter(r => r.status === 'New').length;
        let outcome;
        let outcomeClass;
        if (keep) {
            outcome = 'Existing kept';
            outcomeClass = 'rv-tag rv-tag-skip';
        } else if (addNew) {
            outcome = addCount > 0 ? `Will add ${addCount}` : 'Nothing new';
            outcomeClass = addCount > 0 ? 'rv-tag rv-tag-update' : 'rv-tag rv-tag-same';
        } else if (!h.isChanged) {
            outcome = 'No change';
            outcomeClass = 'rv-tag rv-tag-same';
        } else {
            outcome = 'Will replace';
            outcomeClass = 'rv-tag rv-tag-update';
        }
        const changes = addNew ? addCount > 0 : (!keep && h.isChanged);
        return {
            ...h,
            oldRecords,
            newRecords,
            hasOld: oldRecords.length > 0,
            hasNew: newRecords.length > 0,
            oldCountLabel: `Old (Candidate – ${oldRecords.length})`,
            newCountLabel: `New (Resume – ${newRecords.length})`,
            willReplace: !keep && !addNew && h.isChanged,
            willAdd: addNew && addCount > 0,
            addCount,
            outcome,
            outcomeClass,
            sectionClass: changes ? 'rv-hist' : 'rv-hist rv-row-muted'
        };
    }

    handleHistoryRuleChange(event) {
        const contactId = event.target.dataset.contact;
        const objectName = event.target.dataset.object;
        const rule = event.detail.value;
        this.reviewTargets = this.reviewTargets.map(t => {
            if (t.contactId !== contactId) return t;
            return this._decorateReviewTarget({
                ...t,
                history: t.history.map(h => (h.objectName === objectName ? { ...h, rule } : h))
            });
        });
    }

    handleHistoryRecordToggle(event) {
        event.preventDefault();
        const contactId = event.currentTarget.dataset.contact;
        const recKey = event.currentTarget.dataset.key;
        const toggle = records => records.map(r => (r.key === recKey ? { ...r, expanded: !r.expanded } : r));
        this.reviewTargets = this.reviewTargets.map(t => {
            if (t.contactId !== contactId) return t;
            return this._decorateReviewTarget({
                ...t,
                history: t.history.map(h => ({ ...h, oldRecords: toggle(h.oldRecords), newRecords: toggle(h.newRecords) }))
            });
        });
    }

    handleChangesHistoryToggle(event) {
        event.preventDefault();
        const recKey = event.currentTarget.dataset.key;
        const toggle = records => records.map(r => (r.key === recKey
            ? { ...r, expanded: !r.expanded, toggleLabel: !r.expanded ? 'Hide details ▴' : 'Details ▾' }
            : r));
        this.changesEntries = this.changesEntries.map(e => ({
            ...e,
            history: e.history.map(h => ({ ...h, oldRecords: toggle(h.oldRecords), newRecords: toggle(h.newRecords) }))
        }));
    }

    async openReviewModal(entryId, targetIds) {
        const entry = this._findDupeEntry(entryId);
        if (!entry || !targetIds || targetIds.length === 0) return;

        this.reviewEntryId = entryId;
        this.reviewTargets = [];
        this.reviewLoading = true;
        this.isReviewModalOpen = true;

        try {
            const previews = await Promise.all(targetIds.map(id => getDuplicateUpdatePreview({
                parsedContactJson: JSON.stringify(entry.parsedContact),
                duplicateContactId: id,
                parsedJsonStr: entry.parsedJsonStr || null
            })));
            this.reviewTargets = previews.map(p => this._decorateReviewTarget({
                contactId: p.contactId,
                contactName: p.contactName,
                contactUrl: `/lightning/r/Contact/${p.contactId}/view`,
                fields: (p.fields || []).map(f => ({ ...f, key: p.contactId + '_' + f.fieldApi })),
                history: p.history || []
            }));
        } catch (e) {
            this.showToast('Error', (e.body ? e.body.message : e.message), 'error');
            this.closeReviewModal();
        } finally {
            this.reviewLoading = false;
        }
    }

    handleReviewRuleChange(event) {
        const contactId = event.target.dataset.contact;
        const fieldApi = event.target.dataset.field;
        const rule = event.detail.value;
        this.reviewTargets = this.reviewTargets.map(t => {
            if (t.contactId !== contactId) return t;
            return this._decorateReviewTarget({
                ...t,
                fields: t.fields.map(f => (f.fieldApi === fieldApi ? { ...f, rule } : f))
            });
        });
    }

    closeReviewModal() {
        this.isReviewModalOpen = false;
        this.reviewTargets = [];
        this.reviewEntryId = null;
        this.reviewLoading = false;
    }

    async handleReviewConfirm() {
        const entryId = this.reviewEntryId;
        const targets = this.reviewTargets.map(t => {
            const rules = t.fields.reduce((acc, f) => { acc[f.fieldApi] = f.rule; return acc; }, {});
            (t.history || []).forEach(h => { rules['object:' + h.objectName] = h.rule; });
            return { contactId: t.contactId, fieldRulesJson: JSON.stringify(rules) };
        });
        this.closeReviewModal();
        await this.runDuplicateUpdates(entryId, targets);
    }

    // "Update All": overwrite every reviewed field with the resume value and replace all history, for every candidate.
    async handleReviewUpdateAll() {
        const entryId = this.reviewEntryId;
        const reviewTargets = this.reviewTargets;
        if (!entryId || reviewTargets.length === 0) return;

        const fieldCount = reviewTargets.reduce((sum, t) => sum + t.fields.filter(f => f.isChanged).length, 0);
        const historyLabels = [...new Set(reviewTargets.flatMap(t => (t.history || []).filter(h => h.isChanged).map(h => h.label)))];
        const who = reviewTargets.length === 1 ? reviewTargets[0].contactName : `${reviewTargets.length} candidates`;
        let message = `This will overwrite ${fieldCount} field(s)`;
        if (historyLabels.length > 0) {
            message += ` and replace ${historyLabels.join(', ')} history`;
        }
        message += ` for ${who} with the data from the uploaded resume.`;

        const confirmed = await LightningConfirm.open({
            message,
            label: 'Update all fields with resume data?',
            theme: 'warning'
        });
        if (!confirmed) return;

        const targets = reviewTargets.map(t => {
            const rules = t.fields.reduce((acc, f) => { acc[f.fieldApi] = 'Always Update'; return acc; }, {});
            (t.history || []).forEach(h => { rules['object:' + h.objectName] = 'Replace'; });
            return { contactId: t.contactId, fieldRulesJson: JSON.stringify(rules) };
        });
        this.closeReviewModal();
        await this.runDuplicateUpdates(entryId, targets);
    }

    // --- View Changes Modal (saved change log) ---

    isChangesModalOpen = false;
    changesLoading = false;
    @track changesEntries = [];

    get hasChangesEntries() {
        return this.changesEntries.length > 0;
    }

    async openFieldChangesModal(event) {
        event.preventDefault();
        const logId = event.currentTarget.dataset.id;
        if (!logId) return;
        this.changesEntries = [];
        this.changesLoading = true;
        this.isChangesModalOpen = true;
        try {
            const json = await getLogFieldChanges({ logId });
            const list = json ? JSON.parse(json) : [];
            this.changesEntries = list.map((e, i) => ({
                key: 'chg_' + i,
                contactName: e.contactName,
                contactUrl: `/lightning/r/Contact/${e.contactId}/view`,
                updatedOn: e.updatedOn ? new Date(e.updatedOn).toLocaleString() : '',
                hasChanges: e.changes && e.changes.length > 0,
                hasHistory: e.historyChanges && e.historyChanges.length > 0,
                hasNothing: !(e.changes && e.changes.length > 0) && !(e.historyChanges && e.historyChanges.length > 0),
                history: (e.historyChanges || []).map((h, k) => {
                    const recs = (list, side) => (list || []).map((r, m) => {
                        const key = `hist_${i}_${k}_${side}_${m}`;
                        const status = r.status || 'Same';
                        return {
                            key,
                            summary: r.summary,
                            details: (r.details || []).map((d, n) => ({ ...d, key: `${key}_${n}` })),
                            hasDetails: r.details && r.details.length > 0,
                            expanded: false,
                            toggleLabel: 'Details ▾',
                            showStatus: status !== 'Same',
                            status,
                            shownLabel: status,
                            statusClass: 'rv-tag rv-tag-hist-' + status.toLowerCase(),
                            cardClass: 'rv-hist-card rv-hist-card-' + status.toLowerCase()
                        };
                    });
                    const oldRecords = recs(h.oldRecords, 'old');
                    const newRecords = recs(h.newRecords, 'new');
                    const addedOnly = h.rule === 'Add new only';
                    return {
                        key: `hist_${i}_${k}`,
                        label: h.label,
                        ruleLabel: addedOnly ? 'New entries added' : 'Replaced',
                        oldRecords,
                        newRecords,
                        hasOld: oldRecords.length > 0,
                        hasNew: newRecords.length > 0,
                        oldCountLabel: addedOnly
                            ? `Existing (Kept – ${oldRecords.length})`
                            : `Old (Before Update – ${oldRecords.length})`,
                        newCountLabel: addedOnly
                            ? `Added (From Resume – ${newRecords.length})`
                            : `New (From Resume – ${newRecords.length})`
                    };
                }),
                changes: (e.changes || []).map((c, j) => ({
                    key: 'chg_' + i + '_' + j,
                    fieldLabel: c.fieldLabel,
                    oldValue: c.oldValue,
                    oldDisplay: c.oldValue ? c.oldValue : '—',
                    newValue: c.newValue,
                    ...this._expandProps(c.oldValue, c.newValue, false)
                }))
            }));
        } catch (e) {
            this.showToast('Error', (e.body ? e.body.message : e.message), 'error');
        } finally {
            this.changesLoading = false;
        }
    }

    closeFieldChangesModal() {
        this.isChangesModalOpen = false;
        this.changesEntries = [];
    }
    
    // --- Multiple Duplicates Modal ---
    
    async openMultipleDuplicatesModal(event) {
        event.preventDefault();
        const entryId = event.target.dataset.id;
        let entry = this.fileQueue.find(f => f.id === entryId);
        if (!entry) {
            entry = this.recentLogs.find(f => f.id === entryId);
        }
        
        if (entry && entry.duplicateContacts) {
            this.currentMultipleDupeEntryId = entryId;
            this.currentMultipleDupes = entry.duplicateContacts;
            
            try {
                const contactIds = entry.duplicateContacts.map(c => c.Id);
                const liveContacts = await getLiveDuplicateContacts({ contactIds: contactIds });
                if (liveContacts && liveContacts.length > 0) {
                    this.currentMultipleDupesData = liveContacts.map(c => ({
                        ...c,
                        contactUrl: `/lightning/r/Contact/${c.Id}/view`
                    }));
                } else {
                    this.currentMultipleDupesData = entry.duplicateContacts.map(c => ({
                        ...c,
                        contactUrl: `/lightning/r/Contact/${c.Id}/view`
                    }));
                }
            } catch(e) {
                console.error('Error fetching live duplicates:', e);
                this.currentMultipleDupesData = entry.duplicateContacts.map(c => ({
                    ...c,
                    contactUrl: `/lightning/r/Contact/${c.Id}/view`
                }));
            }
            
            this.selectedDupeIds = [];
            this.isMultipleDupeModalOpen = true;
        }
    }

    handleDupeRowSelection(event) {
        this.selectedDupeIds = event.detail.selectedRows.map(row => row.Id);
    }

    async handleUpdateSelectedDupes() {
        if (this.selectedDupeIds.length === 0) return;

        const entryId = this.currentMultipleDupeEntryId;
        const targetIds = [...this.selectedDupeIds];
        this.closeMultipleDupeModal();
        await this.openReviewModal(entryId, targetIds);
    }

    // Runs 'Update' against each target contact with the rules chosen in the Review Changes modal.
    async runDuplicateUpdates(entryId, targets) {
        const entry = this._findDupeEntry(entryId);
        if (!entry || !targets || targets.length === 0) return;

        if (this.recentLogs.find(f => f.id === entryId)) {
            this.recentLogs = this.recentLogs.map(l => l.id === entryId ? { ...l, statusIsProcessing: true, statusIsDuplicate: false } : l);
        } else {
            this._updateEntry(entryId, { status: STATUS.PROCESSING, statusIsDuplicate: false });
        }

        try {
            let lastContactId = null;
            let hasFieldChanges = false;
            for (const target of targets) {
                const result = await resolveDuplicate({
                    action: 'Update',
                    parsedContactJson: JSON.stringify(entry.parsedContact),
                    duplicateContactId: target.contactId,
                    parsedJsonStr: entry.parsedJsonStr,
                    fileName: entry.name,
                    mimeType: entry.mimeType,
                    accountId: this.selectedAccountId,
                    jobId: this.selectedJobId || null,
                    logId: entry.logId,
                    fileBase64: entry.base64 || '',
                    fieldRulesJson: target.fieldRulesJson
                });
                if (result.status === 'SUCCESS') {
                    lastContactId = result.contactId;
                    hasFieldChanges = hasFieldChanges || result.hasFieldChanges;
                }
            }
            if (lastContactId) {
                if (this.recentLogs.find(f => f.id === entryId)) this.loadRecentLogs();
                else this._updateEntry(entryId, { status: STATUS.DONE, contactId: lastContactId, hasFieldChanges, contactUrl: lastContactId ? `/lightning/r/Contact/${lastContactId}/view` : null });
            } else {
                if (this.recentLogs.find(f => f.id === entryId)) this.loadRecentLogs();
                else this._updateEntry(entryId, { status: STATUS.DONE, error: 'Update failed or was skipped.' });
            }
        } catch(e) {
            const errorMsg = 'Failed to update duplicates: ' + (e.body ? e.body.message : e.message);
            this.showToast('Error', errorMsg, 'error');
            if (this.recentLogs.find(f => f.id === entryId)) {
                this.recentLogs = this.recentLogs.map(l => 
                    l.id === entryId ? { ...l, statusIsProcessing: false, statusIsDuplicate: true } : l
                );
            } else {
                this._updateEntry(entryId, { status: STATUS.ERROR, error: errorMsg });
            }
        }
    }

    closeMultipleDupeModal() {
        this.isMultipleDupeModalOpen = false;
        this.currentMultipleDupes = [];
        this.currentMultipleDupeEntryId = null;
    }

    async handleDuplicateAction(event) {
        const action = event.target.value;
        const entryId = event.target.dataset.id;
        await this.resolveSingleDuplicate(entryId, action, null);
    }
    
    async resolveSingleDuplicate(entryId, action, specificDupeId) {
        let entry = this.fileQueue.find(f => f.id === entryId);
        let isHistory = false;
        if(!entry) {
            entry = this.recentLogs.find(f => f.id === entryId);
            isHistory = true;
        }
        if(!entry) return;
        
        let targetId = specificDupeId || entry.duplicateContactId;
        if (!targetId && entry.duplicateContacts && entry.duplicateContacts.length > 0) {
            targetId = entry.duplicateContacts[0].Id;
        }
        
        if (isHistory) {
            this.recentLogs = this.recentLogs.map(l => l.id === entryId ? { ...l, statusIsProcessing: true, statusIsDuplicate: false } : l);
        } else {
            this._updateEntry(entryId, { status: STATUS.PROCESSING, statusIsDuplicate: false });
        }

        try {
            const result = await resolveDuplicate({
                action: action,
                parsedContactJson: JSON.stringify(entry.parsedContact),
                duplicateContactId: targetId,
                parsedJsonStr: entry.parsedJsonStr,
                fileName: entry.name,
                mimeType: entry.mimeType,
                accountId: this.selectedAccountId,
                logId: entry.logId,
                fileBase64: entry.base64 || '',
                jobId: this.selectedJobId || null
            });
            if(result.status === 'SKIPPED') {
                if(isHistory) this.loadRecentLogs();
                else this._updateEntry(entryId, { status: STATUS.DONE, error: 'Skipped Duplicate.' });
            } else if (result.status === 'SUCCESS') {
                if(isHistory) this.loadRecentLogs();
                else this._updateEntry(entryId, { status: STATUS.DONE, contactId: result.contactId, hasFieldChanges: !!result.hasFieldChanges, contactUrl: result.contactId ? `/lightning/r/Contact/${result.contactId}/view` : null });
            }
        } catch(e) {
            const errorMsg = 'Failed to resolve duplicate: ' + (e.body ? e.body.message : e.message);
            this.showToast('Error', errorMsg, 'error');
            if(isHistory) {
                this.recentLogs = this.recentLogs.map(l => 
                    l.id === entryId ? { ...l, statusIsProcessing: false, statusIsDuplicate: true } : l
                );
            } else {
                this._updateEntry(entryId, { status: STATUS.ERROR, error: errorMsg });
            }
        }
    }

    toggleFailedFilter() {
        this.showOnlyFailed = !this.showOnlyFailed;
        if(this.showOnlyFailed) this.showOnlyDuplicates = false;
    }

    get filterIconVariant() {
        return this.showOnlyFailed ? 'brand' : 'bare';
    }

    get hasDisplayedQueue() {
        return this.displayedQueue && this.displayedQueue.length > 0;
    }

    get hasFailedFiles() {
        if(this.isCurrentSession) return false;
        return this.displayedQueue.some(l => l.statusIsError);
    }

    get isSelectAll() {
        if (this.fileQueue.length === 0) return false;
        return this.fileQueue.every(f => f.isSelected !== false);
    }

    get showSelectAll() {
        return this.fileQueue && this.fileQueue.length > 1;
    }

    handleSelectAll(event) {
        const checked = event.target.checked;
        this.fileQueue = this.fileQueue.map(f => {
            return this._stampFlags({ ...f, isSelected: checked });
        });
    }

    handleRowSelection(event) {
        const checked = event.target.checked;
        const entryId = event.target.dataset.id;
        this.fileQueue = this.fileQueue.map(f => {
            if (f.id === entryId) {
                return this._stampFlags({ ...f, isSelected: checked });
            }
            return f;
        });
    }

    handleHistorySelect(event) {
        this.historySelectedTime = event.detail.value;
        this.showOnlyFailed = false; // Reset filter on switch
        this.showOnlyDuplicates = false;
    }

    backToCurrentSession() {
        this.historySelectedTime = 'current';
        this.showOnlyFailed = false;
        this.showOnlyDuplicates = false;
    }

    get hasFiles() {
        return this.fileQueue.length > 0;
    }

    async handleRetryFailedInstant() {
        const failedLogs = this.displayedQueue.filter(l => l.statusIsError).map(l => l.id);
        if(failedLogs.length === 0) return;
        
        for (let logId of failedLogs) {
            try {
                // Update UI to show processing immediately
                this.recentLogs = this.recentLogs.map(l => 
                    l.id === logId ? { ...l, statusIsProcessing: true, statusIsError: false, isFailed: false, isError: false } : l
                );
                
                // Instantly parse one by one
                await retrySingleInstantParse({ logId: logId });
            } catch (e) {
                console.error('Error on instant retry:', e);
            }
        }
        
        // Refresh the complete state from server
        this.loadRecentLogs();
        this.dispatchEvent(
            new ShowToastEvent({
                title: 'Success',
                message: `Instantly retried ${failedLogs.length} failed file(s)!`,
                variant: 'success'
            })
        );
    }

    get isContinueDisabled() {
        if (this.isBatchParsing) return true;
        return !this.fileQueue.some(f => f.status === STATUS.READY && f.isSelected !== false);
    }

    get totalCount() {
        return this.fileQueue.length;
    }

    get parseButtonLabel() {
        return 'Instant Parse';
    }

    triggerFileInput(event) {
        if (event) {
            event.stopPropagation();
            if (event.target && event.target.tagName === 'INPUT') return;
        }
        const input = this.template.querySelector('.file-input');
        if (input) input.click();
    }

    handleDragOver(event)  { event.preventDefault(); }
    handleDragLeave(event) { event.preventDefault(); }

    handleDrop(event) {
        event.preventDefault();
        const files = event.dataTransfer.files;
        if (files && files.length > 0) this._addFiles(Array.from(files));
    }

    openCandidate(event) {
        event.preventDefault();
        const contactId = event.target.dataset.id;
        if(contactId) {
            const url = `/lightning/r/Contact/${contactId}/view`;
            window.open(url, '_blank');
        }
    }

    openLog(event) {
        const logId = event.target.dataset.id;
        if(logId) {
            const url = `/lightning/r/${logId}/view`;
            window.open(url, '_blank');
        }
    }

    handleFileSelect(event) {
        const files = event.target.files;
        if (files && files.length > 0) this._addFiles(Array.from(files));
        event.target.value = '';
    }

    _stampFlags(entry) {
        let icon = 'doctype:unknown';
        const n = entry.name.toLowerCase();
        if (n.endsWith('.pdf')) icon = 'doctype:pdf';
        else if (n.endsWith('.doc') || n.endsWith('.docx')) icon = 'doctype:word';
        else if (n.endsWith('.zip')) icon = 'doctype:zip';
        else if (n.endsWith('.jpg') || n.endsWith('.jpeg') || n.endsWith('.png') || n.endsWith('.webp') || n.endsWith('.gif')) icon = 'doctype:image';

        return {
            ...entry,
            iconName           : icon,
            statusIsExtracting : entry.status === STATUS.EXTRACTING,
            statusIsReading    : entry.status === STATUS.READING,
            statusIsReady      : entry.status === STATUS.READY,
            statusIsParsing    : entry.status === STATUS.PARSING,
            parsingLabel       : entry.ocrStatus || 'Parsing...',
            statusIsQueued     : entry.status === STATUS.QUEUED,
            statusIsProcessing : entry.status === STATUS.PROCESSING,
            statusIsDone       : entry.status === STATUS.DONE,
            statusIsDuplicate  : entry.status === STATUS.DUPLICATE,
            statusIsError      : entry.status === STATUS.ERROR,
            canReparse         : (entry.status === STATUS.ERROR || entry.status === STATUS.DONE) && !entry.tooLarge,
            isSelected         : entry.isSelected !== false
        };
    }

    async _addFiles(files) {
        this.parseError = '';
        const valid   = files.filter(f => /\.(zip|pdf|docx?|jpg|jpeg|png|webp|gif)$/i.test(f.name));
        const invalid = files.filter(f => !/\.(zip|pdf|docx?|jpg|jpeg|png|webp|gif)$/i.test(f.name));

        if (invalid.length > 0) {
            this.parseError = `${invalid.length} file(s) skipped — only ZIP, PDF, DOC, DOCX, or Images allowed.`;
        }

        // Separate new files and duplicates
        const duplicateFiles = [];
        const newFiles = [];
        
        for (const file of valid) {
            // Bypass duplicate checks for ZIP containers, their contents will be checked after extraction
            if (file.name.toLowerCase().endsWith('.zip')) {
                newFiles.push(file);
                continue;
            }

            const isDuplicate = this.fileQueue.some(f => f.name === file.name);
            if (isDuplicate) {
                duplicateFiles.push(file);
            } else {
                newFiles.push(file);
            }
        }

        let filesToAdd = [...newFiles];

        // If there are duplicates, show the batch modal
        if (duplicateFiles.length > 0) {
            const selectedDuplicates = await this.promptDuplicatesList(duplicateFiles);
            filesToAdd = [...filesToAdd, ...selectedDuplicates];
        }

        for (const file of filesToAdd) {
            const entry = this._stampFlags({
                id       : Date.now() + '_' + Math.random(),
                name     : file.name,
                mimeType : file.type || 'application/octet-stream',
                status   : STATUS.READING,
                base64   : '',
                docxText : '',
                error    : '',
                contactId: null
            });
            this.fileQueue = [...this.fileQueue, entry];
            this._readFile(file, entry.id);
        }
    }

    async promptDuplicatesList(files) {
        this.duplicateFilesList = files.map(f => ({ name: f.name, checked: false, fileRef: f }));
        this.isDuplicateModalOpen = true;
        return new Promise((resolve) => {
            this.duplicatePromptResolver = resolve;
        });
    }

    get isAllDuplicatesSelected() {
        return this.duplicateFilesList.length > 0 && this.duplicateFilesList.every(f => f.checked);
    }

    handleDuplicateSelectAllChange(event) {
        const checked = event.target.checked;
        this.duplicateFilesList = this.duplicateFilesList.map(f => ({ ...f, checked }));
    }

    handleDuplicateCheckboxChange(event) {
        const name = event.target.dataset.name;
        const checked = event.target.checked;
        this.duplicateFilesList = this.duplicateFilesList.map(f => {
            if (f.name === name) {
                return { ...f, checked };
            }
            return f;
        });
    }

    handleDuplicateConfirm() {
        this.isDuplicateModalOpen = false;
        const selectedFiles = this.duplicateFilesList.filter(f => f.checked).map(f => f.fileRef);
        if (this.duplicatePromptResolver) {
            this.duplicatePromptResolver(selectedFiles);
            this.duplicatePromptResolver = null;
        }
    }

    handleDuplicateCancel() {
        this.isDuplicateModalOpen = false;
        if (this.duplicatePromptResolver) {
            this.duplicatePromptResolver([]); // Return empty array to skip all
            this.duplicatePromptResolver = null;
        }
    }

    async _readFile(file, entryId) {
        try {
            const nameLower = file.name.toLowerCase();
            
            if (nameLower.endsWith('.zip')) {
                if (!this._jszipLoaded) {
                    await loadScript(this, jszipScript);
                    this._jszipLoaded = true;
                }
                this._updateEntry(entryId, { status: STATUS.EXTRACTING });
                const arrayBuffer = await file.arrayBuffer();
                
                // eslint-disable-next-line no-undef
                const zip = await JSZip.loadAsync(arrayBuffer);
                const newFiles = [];
                zip.forEach((relativePath, zipEntry) => {
                    if (!zipEntry.dir && /\.(pdf|docx?|jpg|jpeg|png|webp|gif)$/i.test(zipEntry.name)) {
                        newFiles.push(zipEntry);
                    }
                });

                if (newFiles.length === 0) {
                    this._updateEntry(entryId, { status: STATUS.ERROR, error: 'No valid resumes found in ZIP.' });
                    return;
                }

                // Extract each file into an array first
                const extractedFilesArray = [];
                for (const zipEntry of newFiles) {
                    // Yield to the event loop so FileReader can process and UI can update
                    await new Promise(res => setTimeout(res, 0));
                    
                    const blob = await zipEntry.async('blob');
                    
                    // Sanitize filename from paths inside ZIP
                    const cleanName = zipEntry.name.split('/').pop() || zipEntry.name;
                    
                    let mime = 'application/octet-stream';
                    if (cleanName.toLowerCase().endsWith('.pdf')) mime = 'application/pdf';
                    else if (cleanName.toLowerCase().endsWith('.docx')) mime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
                    else if (cleanName.toLowerCase().endsWith('.doc')) mime = 'application/msword';
                    else if (cleanName.toLowerCase().endsWith('.jpg') || cleanName.toLowerCase().endsWith('.jpeg')) mime = 'image/jpeg';
                    else if (cleanName.toLowerCase().endsWith('.png')) mime = 'image/png';
                    
                    const extractedFile = new File([blob], cleanName, { type: mime });
                    extractedFilesArray.push(extractedFile);
                }

                // Check for duplicates
                const duplicateZippedFiles = [];
                const newZippedFiles = [];
                
                for (const file of extractedFilesArray) {
                    const isDuplicate = this.fileQueue.some(f => f.name === file.name);
                    if (isDuplicate) {
                        duplicateZippedFiles.push(file);
                    } else {
                        newZippedFiles.push(file);
                    }
                }

                let filesToAddFromZip = [...newZippedFiles];

                // If there are duplicates, show the batch modal
                if (duplicateZippedFiles.length > 0) {
                    const selectedDuplicates = await this.promptDuplicatesList(duplicateZippedFiles);
                    filesToAddFromZip = [...filesToAddFromZip, ...selectedDuplicates];
                }

                // Now queue and read the accepted files
                for (const extractedFile of filesToAddFromZip) {
                    const newEntryId = Date.now() + '_' + Math.random();
                    const entry = this._stampFlags({
                        id: newEntryId,
                        name: extractedFile.name,
                        mimeType: extractedFile.type,
                        status: STATUS.READING,
                        base64: '', docxText: '', error: '', contactId: null
                    });
                    
                    this.fileQueue = [...this.fileQueue, entry];
                    await this._readFile(extractedFile, newEntryId);
                }
                // Mark original ZIP as done
                const skippedCount = extractedFilesArray.length - filesToAddFromZip.length;
                let zipMsg = `Extracted ${newFiles.length} files.`;
                if (skippedCount > 0) {
                    zipMsg += ` (${skippedCount} skipped as duplicates)`;
                }
                this._updateEntry(entryId, { status: STATUS.DONE, error: zipMsg });
                
            } else if (nameLower.endsWith('.doc')) {
                // Legacy Word 97-2003 (.doc): mammoth.js can't read it, so extract the text with c/docTextExtractor.
                // A ".doc" that is really a .docx (zip) still goes through mammoth.
                const arrayBuffer = await file.arrayBuffer();
                let docText;
                if (isZipFile(arrayBuffer)) {
                    if (!this._mammothLoaded) {
                        await loadScript(this, mammothScript);
                        this._mammothLoaded = true;
                    }
                    // eslint-disable-next-line no-undef
                    docText = (await window.mammoth.extractRawText({ arrayBuffer })).value || '';
                } else {
                    try {
                        docText = extractDocText(arrayBuffer);
                    } catch (docErr) {
                        this._updateEntry(entryId, { status: STATUS.ERROR, error: docErr.message || String(docErr) });
                        return;
                    }
                }
                // .doc files can't be compressed; if too large, parse from the text and skip attaching the file
                const base64 = file.size > MAX_FILE_BYTES ? '' : await this._fileToBase64(file);
                this._updateEntry(entryId, {
                    docxText : docText,
                    base64   : base64,
                    status   : STATUS.READY
                });

            } else if (nameLower.endsWith('.docx')) {
                if (!this._mammothLoaded) {
                    await loadScript(this, mammothScript);
                    this._mammothLoaded = true;
                }
                const arrayBuffer = await file.arrayBuffer();
                // eslint-disable-next-line no-undef
                const result = await window.mammoth.extractRawText({ arrayBuffer });
                let combinedText = result.value || '';

                // Extract headers/footers directly using JSZip since mammoth skips them
                try {
                    if (!this._jszipLoaded) {
                        await loadScript(this, jszipScript);
                        this._jszipLoaded = true;
                    }
                    // eslint-disable-next-line no-undef
                    const zip = await JSZip.loadAsync(arrayBuffer);
                    const headerTexts = [];
                    zip.forEach((relativePath, zipEntry) => {
                        if (relativePath.startsWith('word/header')) {
                            headerTexts.push(zipEntry.async('string'));
                        }
                    });
                    if (headerTexts.length > 0) {
                        const xmls = await Promise.all(headerTexts);
                        const extraText = xmls.map(xml => {
                            return xml.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim();
                        }).filter(t => t.length > 0).join('\n\n');
                        if (extraText) {
                            combinedText = extraText + '\n\n---\n\n' + combinedText;
                        }
                    }
                } catch (e) {
                    console.warn('Error extracting docx headers/footers', e);
                }

                // Text above always comes from the original file; only the copy attached to the Contact is compressed
                // If even the compressed copy is too large, parse from text only and skip attaching the file
                let fileToAttach = file;
                if (file.size > MAX_FILE_BYTES) {
                    const slimDocx = await this._shrinkDocx(arrayBuffer);
                    fileToAttach = (slimDocx && slimDocx.size <= MAX_FILE_BYTES) ? slimDocx : null;
                }

                const base64 = fileToAttach ? await this._fileToBase64(fileToAttach) : '';
                this._updateEntry(entryId, {
                    docxText : combinedText,
                    base64   : base64,
                    status   : STATUS.READY
                });

            } else {
                if (file.size > MAX_FILE_BYTES) {
                    this._updateEntry(entryId, {
                        status  : STATUS.ERROR,
                        tooLarge: true,
                        error   : `File is ${this._formatMb(file.size)} MB. Max ${this._formatMb(MAX_FILE_BYTES)} MB for PDF/images. Please compress it and upload again.`
                    });
                    return;
                }
                const base64 = await this._fileToBase64(file);
                this._updateEntry(entryId, { base64, status: STATUS.READY });
            }
            
        } catch (err) {
            this._updateEntry(entryId, {
                status : STATUS.ERROR,
                error  : 'Could not read file: ' + (err.message || err)
            });
        }
    }

    _formatMb(bytes) {
        return (bytes / (1024 * 1024)).toFixed(2);
    }

    // Re-packs a DOCX with its embedded images downscaled. Returns a Blob, or null if it could not be shrunk.
    async _shrinkDocx(arrayBuffer) {
        try {
            if (!this._jszipLoaded) {
                await loadScript(this, jszipScript);
                this._jszipLoaded = true;
            }
            // eslint-disable-next-line no-undef
            const zip = await JSZip.loadAsync(arrayBuffer);
            const imagePaths = [];
            zip.forEach((relativePath, zipEntry) => {
                if (!zipEntry.dir && /^word\/media\/.+\.(png|jpe?g)$/i.test(relativePath)) {
                    imagePaths.push(relativePath);
                }
            });

            for (const path of imagePaths) {
                const original = await zip.file(path).async('blob');
                if (original.size < MIN_IMAGE_BYTES_TO_SHRINK) continue;
                const mime   = /\.png$/i.test(path) ? 'image/png' : 'image/jpeg';
                const smaller = await this._downscaleImage(new Blob([original], { type: mime }), mime);
                if (smaller && smaller.size < original.size) {
                    zip.file(path, smaller);
                }
            }

            return await zip.generateAsync({
                type: 'blob',
                mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
                compression: 'DEFLATE',
                compressionOptions: { level: 6 }
            });
        } catch (e) {
            console.warn('Could not compress DOCX images', e);
            return null;
        }
    }

    // Keeps the image format so the references inside the DOCX stay valid
    _downscaleImage(blob, mime) {
        return new Promise(resolve => {
            const url = URL.createObjectURL(blob);
            const img = new Image();
            img.onload = () => {
                try {
                    const scale  = Math.min(1, MAX_IMAGE_DIMENSION / Math.max(img.width, img.height));
                    const canvas = document.createElement('canvas');
                    canvas.width  = Math.max(1, Math.round(img.width * scale));
                    canvas.height = Math.max(1, Math.round(img.height * scale));
                    const ctx = canvas.getContext('2d');
                    if (mime === 'image/jpeg') {
                        ctx.fillStyle = '#ffffff';
                        ctx.fillRect(0, 0, canvas.width, canvas.height);
                    }
                    ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
                    canvas.toBlob(result => {
                        URL.revokeObjectURL(url);
                        resolve(result);
                    }, mime, 0.8);
                } catch (e) {
                    URL.revokeObjectURL(url);
                    resolve(null);
                }
            };
            img.onerror = () => {
                URL.revokeObjectURL(url);
                resolve(null);
            };
            img.src = url;
        });
    }

    _fileToBase64(file) {
        return new Promise((resolve, reject) => {
            const reader = new FileReader();
            reader.onload  = e => resolve(e.target.result.split(',')[1]);
            reader.onerror = e => reject(e);
            reader.readAsDataURL(file);
        });
    }

    _updateEntry(entryId, patch) {
        this.fileQueue = this.fileQueue.map(f =>
            f.id === entryId ? this._stampFlags({ ...f, ...patch }) : f
        );
    }

    removeFile(event) {
        const entryId = event.currentTarget.dataset.id;
        this.fileQueue = this.fileQueue.filter(f => f.id !== entryId);
    }

    async reparseFile(event) {
        const entryId = event.currentTarget.dataset.id;
        if (this.isCurrentSession) {
            this._updateEntry(entryId, {
                status: STATUS.READY,
                contactId: null,
                error: '',
                duplicateContacts: [],
                duplicateContactId: null,
                hasMultipleDuplicates: false
            });
        } else {
            const entry = this.recentLogs.find(f => f.id === entryId);
            if(entry && entry.logId) {
                try {
                    // Update UI to show parsing status immediately
                    this.recentLogs = this.recentLogs.map(l => 
                        l.id === entryId ? { ...l, statusIsError: false, statusIsDone: false, statusIsProcessing: true, statusIsDuplicate: false, canReparse: false, error: 'Parsing...' } : l
                    );

                    const result = await retrySingleInstantParse({ logId: entry.logId });
                    
                    if(result.status === 'DUPLICATE_FOUND') {
                        let dupesList = result.duplicateContacts || [];
                        this.recentLogs = this.recentLogs.map(l => 
                            l.id === entryId ? {
                                ...l,
                                statusIsProcessing: false,
                                statusIsDuplicate: true,
                                isAwaiting: true,
                                isFailed: false,
                                isError: false,
                                duplicateContacts: dupesList,
                                hasMultipleDuplicates: dupesList.length > 1,
                                duplicateContactId: dupesList.length > 0 ? dupesList[0].Id : result.duplicateContactId,
                                parsedContact: result.parsedContact,
                                parsedJsonStr: result.parsedJsonStr,
                                base64: result.fileBase64 || ''
                            } : l
                        );
                        this.showToast('Warning', 'Duplicate found. Please review and resolve.', 'warning');
                    } else {
                        this.showToast('Success', 'Reparse request completed.', 'success');
                        this.loadRecentLogs();
                    }
                } catch(e) {
                    this.showToast('Error', 'Reparse failed: ' + (e.body ? e.body.message : e.message), 'error');
                    this.loadRecentLogs(); // Ensure inline UI updates to show the Failed status!
                }
            }
        }
    }

    clearQueue() {
        this.fileQueue = [];
        this.parseError = '';
    }

    async handleContinue() {
        if (!this.validateFormFields()) {
            this.showToast('Validation Error', 'Please complete all required fields before parsing.', 'error');
            return;
        }
        if (this.isBatchParsing) return;
        this.isBatchParsing   = true;
        this.parseError       = '';
        this._createdContacts = [];
        let successCount = 0;
        let failCount    = 0;

        const CONCURRENT_LIMIT = 1; // One file at a time keeps Apex governor usage per request low
        
        // Mark all ready files as queued immediately so UI shows the badge
        this.fileQueue
            .filter(f => (f.status === STATUS.READY || f.status === STATUS.ERROR) && f.isSelected !== false && !f.tooLarge)
            .forEach(f => this._updateEntry(f.id, { status: STATUS.QUEUED, error: '' }));

        while (true) {
            // ERROR is excluded so a failed file isn't re-parsed in an endless loop; it is re-queued on the next click.
            const readyFiles = this.fileQueue.filter(f => (f.status === STATUS.QUEUED || f.status === STATUS.READY) && f.isSelected !== false && !f.tooLarge);
            
            if (readyFiles.length === 0) {
                // If there are files still being extracted or read, we wait a bit and loop again
                const stillProcessing = this.fileQueue.some(f => (f.status === STATUS.EXTRACTING || f.status === STATUS.READING) && f.isSelected !== false);
                if (stillProcessing) {
                    await new Promise(res => setTimeout(res, 1000));
                    continue;
                } else {
                    break; // Fully done
                }
            }

            const chunk = readyFiles.slice(0, CONCURRENT_LIMIT);
            const promises = chunk.map(async (entry) => {
                this._updateEntry(entry.id, { status: STATUS.PARSING, error: '' });
                const isDocx       = entry.name.toLowerCase().endsWith('.docx') || entry.docxText;
                const base64ToSend = entry.base64;
                let textToSend     = isDocx ? entry.docxText : null;

                try {
                    // The parser needs plain text: extract it from PDFs in the browser (OCR for scanned PDFs)
                    if (!textToSend && isPdfFile(entry.name, entry.mimeType) && base64ToSend) {
                        if (!entry.pdfText) {
                            let pdfText = '';
                            try {
                                pdfText = await extractPdfText(this, base64ToSend);
                            } catch (pdfErr) {
                                console.error('PDF text extraction failed', pdfErr);
                                this._updateEntry(entry.id, {
                                    status: STATUS.ERROR,
                                    error: 'Could not read the PDF text: ' + (pdfErr && pdfErr.message ? pdfErr.message : pdfErr)
                                });
                                return { success: false };
                            }
                            // Scanned / image-only PDF: no text layer, so read the pages with OCR
                            if (!hasReadableText(pdfText)) {
                                try {
                                    pdfText = await ocrPdf(this, base64ToSend,
                                        msg => this._updateEntry(entry.id, { ocrStatus: msg }));
                                } catch (ocrErr) {
                                    console.error('PDF OCR failed', ocrErr);
                                    this._updateEntry(entry.id, {
                                        status: STATUS.ERROR, ocrStatus: '',
                                        error: 'Could not read the scanned PDF (OCR): ' + (ocrErr && ocrErr.message ? ocrErr.message : ocrErr)
                                    });
                                    return { success: false };
                                }
                                this._updateEntry(entry.id, { ocrStatus: '' });
                            }
                            entry.pdfText = pdfText;
                            this._updateEntry(entry.id, { pdfText });
                        }
                        textToSend = entry.pdfText || null;
                    } else if (!textToSend && isImageFile(entry.name, entry.mimeType) && base64ToSend) {
                        // Image resume (PNG/JPG...): read the text with OCR
                        if (!entry.pdfText) {
                            let imgText = '';
                            try {
                                imgText = await ocrImage(this, base64ToSend,
                                    msg => this._updateEntry(entry.id, { ocrStatus: msg }));
                            } catch (ocrErr) {
                                console.error('Image OCR failed', ocrErr);
                                this._updateEntry(entry.id, {
                                    status: STATUS.ERROR, ocrStatus: '',
                                    error: 'Could not read the image (OCR): ' + (ocrErr && ocrErr.message ? ocrErr.message : ocrErr)
                                });
                                return { success: false };
                            }
                            entry.pdfText = imgText;
                            this._updateEntry(entry.id, { pdfText: imgText, ocrStatus: '' });
                        }
                        textToSend = entry.pdfText || null;
                    }
                    const result = await parseAndCreateContact({
                        fileBase64   : base64ToSend,
                        mimeType     : entry.mimeType,
                        fileName     : entry.name,
                        extractedText: textToSend,
                        accountId    : this.selectedAccountId,
                        defaultFieldsJson: this.getDefaultFieldValues(),
                        jobId        : this.selectedJobId || null
                    });
                    if(result.status === 'DUPLICATE_FOUND') {
                        let dupesList = result.duplicateContacts || [];
                        this._updateEntry(entry.id, { 
                            status: STATUS.DUPLICATE, 
                            duplicateContacts: dupesList,
                            hasMultipleDuplicates: dupesList.length > 1,
                            duplicateContactId: dupesList.length > 0 ? dupesList[0].Id : result.duplicateContactId,
                            logId: result.logId,
                            parsedContact: result.parsedContact,
                            parsedJsonStr: result.parsedJsonStr
                        });
                        return { success: false, duplicate: true };
                    } else {
                        this._updateEntry(entry.id, { status: STATUS.DONE, contactId: result.contactId, contactUrl: result.contactId ? `/lightning/r/Contact/${result.contactId}/view` : null, logId: result.logId });
                        return { success: true, id: result.contactId, name: entry.name };
                    }
                } catch (error) {
                    const msg = error.body ? error.body.message : (error.message || 'Unknown error');
                    this._updateEntry(entry.id, { status: STATUS.ERROR, error: msg });
                    return { success: false };
                }
            });

            const results = await Promise.all(promises);
            results.forEach(r => {
                if (r.success) {
                    successCount++;
                    this._createdContacts.push({ id: r.id, name: r.name });
                } else {
                    failCount++;
                }
            });
        }

        this.isBatchParsing = false;
        this.loadUsage();

        let duplicateCount = this.fileQueue.filter(f => f.status === STATUS.DUPLICATE).length;

        if (successCount === 0 && failCount === 0 && duplicateCount === 0) return;

        if (successCount > 0 && failCount === 0 && duplicateCount === 0) {
            this.showToast('Success', `${successCount} contact(s) created successfully!`, 'success');
        } else if (duplicateCount > 0) {
            this.showToast('Duplicates Found', `Please review and resolve the ${duplicateCount} highlighted file(s).`, 'warning');
        } else if (successCount > 0 && failCount > 0) {
            this.showToast('Partial Success', `${successCount} created, ${failCount} failed. Check the list.`, 'warning');
        } else {
            this.showToast('Error', `All ${failCount} resume(s) failed to parse.`, 'error');
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    // ═══════════════════════════════════════════════════════════════════════
    // NEW: Assignments Panel — Wire, Field Settings Modal, Job Picker
    // ═══════════════════════════════════════════════════════════════════════

    @wire(getJobObjectApiName)
    wiredJobObjectApiName({ error, data }) {
        if (data) {
            this.trueJobObjectName = data;
            this._updateJobPickerName();
        }
    }

    @wire(getFormFields)
    wiredFormFields({ error, data }) {
        if (data) {
            let modifiableData = data.map(rawF => {
                const f = stripNs(rawF);
                return {
                    ...f,
                    isAccount : f.DeveloperName === 'Account',
                    isJob     : f.DeveloperName === 'Job',
                    isStandard: (f.DeveloperName !== 'Account' && f.DeveloperName !== 'Job'),
                    pickerObjectName: f.DeveloperName === 'Job' ? (this.trueJobObjectName || 'Job__c') : null
                };
            });

            const standardApiNames = modifiableData.filter(f => f.isStandard).map(f => f.Target_Field__c);

            if (standardApiNames.length > 0) {
                getMultiSelectPicklistMetadata({ apiNames: standardApiNames })
                    .then(metadata => {
                        modifiableData = modifiableData.map(f => {
                            if (f.isStandard && metadata[f.Target_Field__c] && metadata[f.Target_Field__c].isMultiSelect) {
                                const meta = metadata[f.Target_Field__c];
                                return { ...f, isMultiSelect: true, picklistOptions: meta.options, isStandardNotMulti: false };
                            }
                            return { ...f, isStandardNotMulti: f.isStandard };
                        });
                        this._finishWiredFormFields(modifiableData);
                    })
                    .catch(err => {
                        console.error('Error fetching picklist metadata', err);
                        modifiableData = modifiableData.map(f => ({ ...f, isStandardNotMulti: f.isStandard }));
                        this._finishWiredFormFields(modifiableData);
                    });
            } else {
                modifiableData = modifiableData.map(f => ({ ...f, isStandardNotMulti: f.isStandard }));
                this._finishWiredFormFields(modifiableData);
            }
        } else if (error) {
            console.error('Error fetching form fields', error);
        }
    }

    _finishWiredFormFields(modifiableData) {
        this.dynamicFormFields = modifiableData;

        // Apply defaults for Account and Job pickers
        const accountField = this.dynamicFormFields.find(f => f.isAccount);
        if (accountField && accountField.Default_Value__c && !this.selectedAccountId) {
            this.selectedAccountId = accountField.Default_Value__c;
        }
        const jobField = this.dynamicFormFields.find(f => f.isJob);
        if (jobField && jobField.Default_Value__c && !this.selectedJobId) {
            this.selectedJobId = jobField.Default_Value__c;
        }

        // Load saved visibility/required settings from localStorage
        let parsedSettings = [];
        try {
            const saved = localStorage.getItem('resumeParser_fieldSettings');
            if (saved) parsedSettings = JSON.parse(saved);
        } catch (e) {}

        let finalSettings = [];
        parsedSettings.forEach(s => {
            const d = this.dynamicFormFields.find(d => d.Id === s.id);
            if (d) {
                if (s.isRequired === undefined) s.isRequired = d.Is_Required__c;
                finalSettings.push(s);
            }
        });
        this.dynamicFormFields.forEach(d => {
            if (!finalSettings.find(s => s.id === d.Id)) {
                finalSettings.push({ id: d.Id, visible: true, isRequired: d.Is_Required__c });
            }
        });
        this.fieldSettings = finalSettings;
        this._updateVisibleFields();
        this._updateFieldRows();
        this.formFieldsLoaded = true;
    }

    _updateJobPickerName() {
        if (this.dynamicFormFields && this.trueJobObjectName) {
            this.dynamicFormFields = this.dynamicFormFields.map(f => {
                if (f.isJob) {
                    return { ...f, pickerObjectName: this.trueJobObjectName };
                }
                return f;
            });
            this._updateVisibleFields();
        }
    }

    _updateVisibleFields() {
        let visibleFields = [];
        let zIndex = 100;
        this.fieldSettings.forEach(s => {
            if (s.visible) {
                const f = this.dynamicFormFields.find(d => d.Id === s.id);
                if (f) {
                    visibleFields.push({ ...f, isRequiredUI: s.isRequired,
                        wrapperStyle: `flex: 1 1 200px; max-width: 260px; min-width: 180px; position: relative; z-index: ${zIndex--}; overflow: visible;` });
                }
            }
        });
        this.visibleFormFields = visibleFields;
    }

    _updateFieldRows() {
        if (!this.dynamicFormFields) return;
        this.fieldRows = this.fieldSettings.map((s, index) => {
            const field = this.dynamicFormFields.find(d => d.Id === s.id);
            if (!field) return null;
            const label = field.MasterLabel || field.Target_Field__c;
            return {
                id          : s.id,
                order       : index + 1,
                masterLabel : label,
                apiName     : field.Target_Field__c,
                visible     : s.visible,
                isRequired  : s.isRequired,
                visibleLabel : s.visible  ? 'Yes' : 'No',
                requiredLabel: s.isRequired ? 'Yes' : 'No',
                dragOverClass: 'field-row'
            };
        }).filter(r => r !== null);
    }

    get hasRecentJobs() {
        return this.recentJobs && this.recentJobs.length > 0;
    }

    // Settings Modal
    openFieldSettingsModal() {
        this.initialFieldSettings = JSON.parse(JSON.stringify(this.fieldSettings));
        this._updateFieldRows();
        this.isFieldSettingsModalOpen = true;
    }

    closeFieldSettingsModal() {
        if (this.initialFieldSettings && this.initialFieldSettings.length > 0) {
            this.fieldSettings = JSON.parse(JSON.stringify(this.initialFieldSettings));
            this._updateVisibleFields();
        }
        this.isFieldSettingsModalOpen = false;
    }

    handleVisibilityToggle(event) {
        const id    = event.target.dataset.id;
        const index = this.fieldSettings.findIndex(s => s.id === id);
        if (index !== -1) {
            this.fieldSettings[index].visible = event.target.checked;
            this._updateFieldRows();
            this._updateVisibleFields();
        }
    }

    handleRequiredToggle(event) {
        const id    = event.target.dataset.id;
        const index = this.fieldSettings.findIndex(s => s.id === id);
        if (index !== -1) {
            this.fieldSettings[index].isRequired = event.target.checked;
            this._updateFieldRows();
            this._updateVisibleFields();
        }
    }

    saveFieldSettings() {
        localStorage.setItem('resumeParser_fieldSettings', JSON.stringify(this.fieldSettings));
        this._updateVisibleFields();
        this.isFieldSettingsModalOpen = false;
    }

    // Drag-and-drop field reorder in settings modal
    handleFieldDragStart(event) {
        this.draggedFieldId = event.currentTarget.dataset.id;
        event.dataTransfer.effectAllowed = 'move';
        event.dataTransfer.setData('text/plain', this.draggedFieldId);
    }

    handleFieldDragEnd() {
        this.fieldRows = this.fieldRows.map(r => ({ ...r, dragOverClass: 'field-row' }));
        this.draggedFieldId = null;
    }

    handleFieldDragOver(event) {
        event.preventDefault();
        event.dataTransfer.dropEffect = 'move';
    }

    handleFieldDragEnter(event) {
        event.preventDefault();
        const targetId = event.currentTarget.dataset.id;
        if (targetId && targetId !== this.draggedFieldId) {
            this.fieldRows = this.fieldRows.map(r =>
                r.id === targetId ? { ...r, dragOverClass: 'field-row drag-over' } : r
            );
        }
    }

    handleFieldDragLeave(event) {
        const targetId = event.currentTarget.dataset.id;
        if (targetId) {
            this.fieldRows = this.fieldRows.map(r =>
                r.id === targetId ? { ...r, dragOverClass: 'field-row' } : r
            );
        }
    }

    handleFieldDrop(event) {
        event.preventDefault();
        const targetId = event.currentTarget.dataset.id;
        if (!targetId || targetId === this.draggedFieldId) return;
        const draggedIndex = this.fieldSettings.findIndex(s => s.id === this.draggedFieldId);
        const targetIndex  = this.fieldSettings.findIndex(s => s.id === targetId);
        if (draggedIndex !== -1 && targetIndex !== -1) {
            const newSettings = [...this.fieldSettings];
            const [draggedItem] = newSettings.splice(draggedIndex, 1);
            newSettings.splice(targetIndex, 0, draggedItem);
            this.fieldSettings = newSettings;
            this._updateFieldRows();
            this._updateVisibleFields();
        }
    }

    // Job picker
    handleJobChange(event) {
        this.selectedJobId = event.detail.recordId;
    }

    handleRecentJobSelect(event) {
        event.preventDefault();
        this.selectedJobId = event.currentTarget.dataset.id;
    }

    // Collect default field values from Assignments panel to pass to Apex
    getDefaultFieldValues() {
        let defaultValues = {};
        const inputs = this.template.querySelectorAll('.assignments-card-body lightning-input-field');
        if (inputs) {
            inputs.forEach(input => {
                if (input.value !== null && input.value !== undefined && input.value !== '') {
                    defaultValues[input.fieldName] = input.value;
                }
            });
        }
        const customCombos = this.template.querySelectorAll('.assignments-card-body c-multi-select-combobox');
        if (customCombos) {
            customCombos.forEach(combo => {
                if (combo.value) defaultValues[combo.dataset.field] = combo.value;
            });
        }
        return Object.keys(defaultValues).length > 0 ? JSON.stringify(defaultValues) : null;
    }

    // Validate required fields before parse
    validateFormFields() {
        let isValid = true;
        const pickers = this.template.querySelectorAll('.assignments-card-body lightning-record-picker');
        if (pickers) {
            pickers.forEach(picker => {
                if (picker.required && !picker.value) {
                    picker.setCustomValidity('Complete this field.');
                    picker.reportValidity();
                    isValid = false;
                } else if (picker.reportValidity) {
                    picker.setCustomValidity('');
                    picker.reportValidity();
                }
            });
        }
        const inputFields = this.template.querySelectorAll('.assignments-card-body lightning-input-field');
        if (inputFields) {
            inputFields.forEach(field => {
                const fieldConfig = this.visibleFormFields.find(f => f.Target_Field__c === field.fieldName);
                if (fieldConfig && fieldConfig.isRequiredUI) {
                    if (field.value === null || field.value === undefined || field.value === '') {
                        if (field.reportValidity) field.reportValidity();
                        isValid = false;
                    }
                }
            });
        }
        return isValid;
    }
}