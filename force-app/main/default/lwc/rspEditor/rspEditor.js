import { LightningElement, api, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getActiveEditorTabs from '@salesforce/apex/ResumeGeneratorController.getActiveEditorTabs';



export default class RspEditor extends LightningElement {
    @api contactId = '';
    @api recordId = '';
    @api employmentEntries = [];
    @api educationEntries = [];
    @api photoUrl = '';

    get effectiveContactId() {
        if (this.contactId) return this.contactId;
        if (this.recordId) return this.recordId;
        if (this.resumeData?.contactId) return this.resumeData.contactId;
        if (this.resumeData?.Id) return this.resumeData.Id;
        // The record Id always comes from the parent component, never from the browser URL
        return null;
    }

    // ── Dynamic Tabs State ──────────────────────────────────────────────────
    @track rawMetadataTabs = [];
    @track activeTabId = null;

    @wire(getActiveEditorTabs)
    wiredTabs({ error, data }) {
        if (data && data.length > 0) {
            this.rawMetadataTabs = data;
            if (!this.activeTabId) {
                this.activeTabId = data[0].Id;
            }
        } else if (error) {
            console.error('Error loading metadata tabs', error);
        }
    }

    get metadataTabs() {
        return this.rawMetadataTabs.map(tab => ({
            ...tab,
            btnClass: this.activeTabId === tab.Id ? 'rg-tab-btn active' : 'rg-tab-btn'
        }));
    }

    get activeMetadataTab() {
        if (!this.rawMetadataTabs || this.rawMetadataTabs.length === 0) return null;
        return this.rawMetadataTabs.find(t => t.Id === this.activeTabId) || this.rawMetadataTabs[0];
    }

    get activeTabComponentName() {
        if (!this.activeMetadataTab) return null;
        return this.activeMetadataTab.Component_Name__c || this.activeMetadataTab.RSPB__Component_Name__c;
    }

    get isGeneralInfoTab() {
        return this.activeTabComponentName === 'rspTabGeneralInfo';
    }
    get isJobHistoryTab() {
        return this.activeTabComponentName === 'rspTabJobHistory';
    }
    get isEducationTab() {
        return this.activeTabComponentName === 'rspTabEducation';
    }
    get isAdditionalTab() {
        return this.activeTabComponentName === 'rspTabAdditional';
    }

    get currentTabCustomFields() {
        const tab = this.activeMetadataTab;
        if (!tab) return [];
        const mapping = {
            'rspTabGeneralInfo': 'generalInfo',
            'rspTabJobHistory': 'jobHistory',
            'rspTabEducation': 'education',
            'rspTabAdditional': 'additional'
        };
        const key = mapping[this.activeTabComponentName];
        if (key && this.customFieldsStore[key]) {
            return this.customFieldsStore[key];
        }
        return [];
    }

    switchTab(event) {
        this.activeTabId = event.currentTarget.dataset.tabId;
    }

    get isFirstTab() {
        if (this.rawMetadataTabs.length === 0) return true;
        return this.rawMetadataTabs[0].Id === this.activeTabId;
    }

    get nextTabLabel() {
        if (this.rawMetadataTabs.length === 0) return 'Next';
        const idx = this.rawMetadataTabs.findIndex(t => t.Id === this.activeTabId);
        if (idx === -1 || idx === this.rawMetadataTabs.length - 1) return 'Finish';
        return this.rawMetadataTabs[idx + 1].MasterLabel;
    }

    goPrevTab() {
        const idx = this.rawMetadataTabs.findIndex(t => t.Id === this.activeTabId);
        if (idx > 0) this.activeTabId = this.rawMetadataTabs[idx - 1].Id;
    }

    goNextTab() {
        const idx = this.rawMetadataTabs.findIndex(t => t.Id === this.activeTabId);
        if (idx === -1 || idx === this.rawMetadataTabs.length - 1) {
            this.handleClose();
        } else {
            this.activeTabId = this.rawMetadataTabs[idx + 1].Id;
        }
    }

    handleClose() {
        this.dispatchEvent(new CustomEvent('rspeditorclosed', { bubbles: true, composed: true }));
    }

    handleResumeDataChange(event) {
        this.dispatchEvent(new CustomEvent('rspresumedatachange', { bubbles: true, composed: true, detail: event.detail }));
    }
    handleEmploymentChange(event) {
        this.dispatchEvent(new CustomEvent('rspemploymentchange', { bubbles: true, composed: true, detail: event.detail }));
    }
    handleEducationChange(event) {
        this.dispatchEvent(new CustomEvent('rspeducationchange', { bubbles: true, composed: true, detail: event.detail }));
    }
    handlePhotoChange(event) {
        this.dispatchEvent(new CustomEvent('rspphotochange', { bubbles: true, composed: true, detail: event.detail }));
    }

    // ── Tab-level Custom Fields state ─────────────────────────────────────────
    @track customFieldsStore = { generalInfo: [], jobHistory: [], education: [], additional: [] };
    @track showFieldManagerModal = false;
    @track showCustomFieldDeleteConfirm = false;
    @track fieldManagerMode = 'create';
    @track currentFieldDefinition = {};
    @track fieldToDelete = null;
    @track validationError = '';

    get fieldManagerTitle() { return this.fieldManagerMode === 'create' ? 'Create Custom Field' : 'Edit Custom Field'; }
    get isPicklistType() { return this.currentFieldDefinition.type === 'picklist'; }
    get showInitialValueInput() { return this.currentFieldDefinition.type !== 'picklist'; }
    get initialValueInputType() {
        const t = this.currentFieldDefinition.type;
        return t === 'number' ? 'number' : (t === 'date' ? 'date' : (t === 'checkbox' ? 'checkbox' : 'text'));
    }
    get fieldTypeOptions() {
        return [
            { label: 'Text', value: 'text' }, { label: 'Long Text (Textarea)', value: 'textarea' },
            { label: 'Number', value: 'number' }, { label: 'Date', value: 'date' },
            { label: 'Checkbox', value: 'checkbox' }, { label: 'Picklist', value: 'picklist' }
        ];
    }
    get picklistValuesString() { return (this.currentFieldDefinition.picklistValues || []).join(', '); }

    parseCustomFieldsFromJSON(jsonString) {
        try {
            if (!jsonString || jsonString.trim() === '') return { generalInfo: [], jobHistory: [], education: [], additional: [] };
            const parsed = JSON.parse(jsonString);
            return {
                generalInfo: parsed.generalInfo || [], jobHistory: parsed.jobHistory || [],
                education: parsed.education || [], additional: parsed.additional || []
            };
        } catch (error) { return { generalInfo: [], jobHistory: [], education: [], additional: [] }; }
    }
    serializeCustomFieldsToJSON() {
        try { return JSON.stringify(this.customFieldsStore); } catch (e) { return '{"generalInfo":[],"jobHistory":[],"education":[],"additional":[]}'; }
    }

    @api set customFieldsJson(val) {
        if (val) this.customFieldsStore = this.parseCustomFieldsFromJSON(val);
    }
    get customFieldsJson() { return this.serializeCustomFieldsToJSON(); }

    handleCustomFieldValueChangeChild(event) {
        const { fieldId, value } = event.detail;
        const mapping = { 'rspTabGeneralInfo': 'generalInfo', 'rspTabJobHistory': 'jobHistory', 'rspTabEducation': 'education', 'rspTabAdditional': 'additional' };
        const tabKey = mapping[this.activeTabComponentName];
        const idx = this.customFieldsStore[tabKey].findIndex(f => String(f.id) === String(fieldId));
        if (idx === -1) return;
        const updatedStore = JSON.parse(JSON.stringify(this.customFieldsStore));
        updatedStore[tabKey][idx] = { ...updatedStore[tabKey][idx], value };
        this.customFieldsStore = updatedStore;
        this.dispatchCustomFieldChangeEvent('update', { tab: tabKey, field: updatedStore[tabKey][idx] });
    }

    handleCustomFieldAction(event) {
        const detail = event.detail;
        if (detail.action === 'openmanager') {
            this.fieldManagerMode = 'create'; this.currentFieldDefinition = { label: '', type: 'text', value: '', picklistValues: [] };
            this.validationError = ''; this.showFieldManagerModal = true;
        } else if (detail.action === 'edit') {
            const mapping = { 'rspTabGeneralInfo': 'generalInfo', 'rspTabJobHistory': 'jobHistory', 'rspTabEducation': 'education', 'rspTabAdditional': 'additional' };
            const tabKey = mapping[this.activeTabComponentName];
            const field = this.customFieldsStore[tabKey].find(f => String(f.id) === String(detail.id));
            if (field) { this.fieldManagerMode = 'edit'; this.currentFieldDefinition = { ...field }; this.validationError = ''; this.showFieldManagerModal = true; }
        } else if (detail.action === 'delete') {
            const mapping = { 'rspTabGeneralInfo': 'generalInfo', 'rspTabJobHistory': 'jobHistory', 'rspTabEducation': 'education', 'rspTabAdditional': 'additional' };
            const tabKey = mapping[this.activeTabComponentName];
            const field = this.customFieldsStore[tabKey].find(f => String(f.id) === String(detail.id));
            if (field) { this.fieldToDelete = { id: detail.id, label: field.label, tab: tabKey }; this.showCustomFieldDeleteConfirm = true; }
        } else if (detail.action === 'dragstart') {
            this._dragCustomFieldId = detail.id;
        } else if (detail.action === 'drop') {
            const dragId = detail.dragId, dropId = detail.dropId;
            if (dragId && dropId && dragId !== dropId) {
                const mapping = { 'rspTabGeneralInfo': 'generalInfo', 'rspTabJobHistory': 'jobHistory', 'rspTabEducation': 'education', 'rspTabAdditional': 'additional' };
                const tabKey = mapping[this.activeTabComponentName];
                const list = JSON.parse(JSON.stringify(this.customFieldsStore[tabKey]));
                const di = list.findIndex(f => String(f.id) === String(dragId));
                const dp = list.findIndex(f => String(f.id) === String(dropId));
                if (di !== -1 && dp !== -1) {
                    const [d] = list.splice(di, 1); list.splice(dp, 0, d);
                    list.forEach((f, i) => { f.order = i; });
                    this.customFieldsStore = { ...this.customFieldsStore, [tabKey]: list };
                    this.dispatchCustomFieldChangeEvent('reorder', { tab: tabKey });
                }
            }
        }
    }

    closeFieldManager() { this.showFieldManagerModal = false; this.currentFieldDefinition = {}; this.validationError = ''; }
    handleFieldLabelChange(event) { this.currentFieldDefinition = { ...this.currentFieldDefinition, label: event.target.value }; }
    handleInitialValueChange(event) { this.currentFieldDefinition = { ...this.currentFieldDefinition, value: event.target.value }; }
    handlePicklistValuesChange(event) { this.currentFieldDefinition = { ...this.currentFieldDefinition, picklistValues: event.target.value.split(',').map(v => v.trim()).filter(v => v !== '') }; }
    handleFieldTypeChange(event) {
        const newType = event.target.value, oldType = this.currentFieldDefinition.type;
        let newValue = this.currentFieldDefinition.value;
        const compatible = { text: ['textarea'], textarea: ['text'], number: ['text'] };
        if (oldType !== newType && !compatible[oldType]?.includes(newType) && !compatible[newType]?.includes(oldType)) { newValue = ''; }
        this.currentFieldDefinition = { ...this.currentFieldDefinition, type: newType, value: newValue };
    }

    saveCustomField() {
        if (!this.currentFieldDefinition.label || this.currentFieldDefinition.label.trim() === '') { this.validationError = 'Field label is required.'; return; }
        if (this.currentFieldDefinition.type === 'picklist' && (!this.currentFieldDefinition.picklistValues || this.currentFieldDefinition.picklistValues.length === 0)) { this.validationError = 'Picklist values are required.'; return; }
        const mapping = { 'rspTabGeneralInfo': 'generalInfo', 'rspTabJobHistory': 'jobHistory', 'rspTabEducation': 'education', 'rspTabAdditional': 'additional' };
        const tabKey = mapping[this.activeTabComponentName];
        const testStore = JSON.parse(JSON.stringify(this.customFieldsStore));
        if (this.fieldManagerMode === 'create') {
            testStore[tabKey].push({ id: String(Date.now()), label: this.currentFieldDefinition.label, type: this.currentFieldDefinition.type, value: this.currentFieldDefinition.value || '', picklistValues: this.currentFieldDefinition.picklistValues || [], order: testStore[tabKey].length });
        } else {
            const idx = testStore[tabKey].findIndex(f => String(f.id) === String(this.currentFieldDefinition.id));
            if (idx !== -1) { testStore[tabKey][idx] = { ...testStore[tabKey][idx], label: this.currentFieldDefinition.label, type: this.currentFieldDefinition.type, value: this.currentFieldDefinition.value || '', picklistValues: this.currentFieldDefinition.picklistValues || [] }; }
        }
        this.customFieldsStore = testStore;
        this.closeFieldManager();
        this.dispatchCustomFieldChangeEvent(this.fieldManagerMode === 'create' ? 'create' : 'update', { tab: tabKey });
    }

    cancelDeleteCustomField() { this.showCustomFieldDeleteConfirm = false; this.fieldToDelete = null; }
    confirmDeleteCustomField() {
        if (!this.fieldToDelete) return;
        const { id, tab } = this.fieldToDelete;
        const updatedStore = JSON.parse(JSON.stringify(this.customFieldsStore));
        updatedStore[tab] = updatedStore[tab].filter(f => String(f.id) !== String(id));
        this.customFieldsStore = updatedStore;
        this.showCustomFieldDeleteConfirm = false; this.fieldToDelete = null;
        this.dispatchCustomFieldChangeEvent('delete', { tab, fieldId: id });
    }

    dispatchCustomFieldChangeEvent(action, data) {
        this.dispatchEvent(new CustomEvent('rspcustomfieldchange', { bubbles: true, composed: true, detail: { action, tab: data.tab, field: data.field, fieldId: data.fieldId, customFieldsJSON: this.serializeCustomFieldsToJSON() } }));
    }

    // ── Record-level custom field management ──
    @track showRecordFieldModal = false;
    @track recordFieldContext = null;
    @track recordFieldModalLabel = '';
    @track recordFieldModalType = 'text';
    @track recordFieldValidError = '';

    get recordFieldTypeOptions() { return [{ label: 'Text', value: 'text' }, { label: 'Long Text', value: 'textarea' }]; }

    openRecordFieldManager(event) {
        this.recordFieldContext = event.detail;
        this.recordFieldModalLabel = ''; this.recordFieldModalType = 'text'; this.recordFieldValidError = '';
        this.showRecordFieldModal = true;
    }
    handleRecordFieldLabelChange(event) { this.recordFieldModalLabel = event.target.value; }
    handleRecordFieldTypeChange(event) { this.recordFieldModalType = event.target.value; }
    closeRecordFieldModal() { this.showRecordFieldModal = false; this.recordFieldContext = null; this.recordFieldModalLabel = ''; this.recordFieldValidError = ''; }

    saveRecordField() {
        const label = (this.recordFieldModalLabel || '').trim();
        if (!label) { this.recordFieldValidError = 'Field label is required.'; return; }
        const newField = { id: 'cf_' + Date.now(), label: label, type: this.recordFieldModalType || 'text', value: '' };

        // Find the active component and call its method
        let activeComponent = this.template.querySelector('c-rsp-tab-general-info')
            || this.template.querySelector('c-rsp-tab-job-history')
            || this.template.querySelector('c-rsp-tab-education')
            || this.template.querySelector('c-rsp-tab-additional');

        if (activeComponent && activeComponent.addRecordCustomField) {
            activeComponent.addRecordCustomField(newField);
        }
        this.closeRecordFieldModal();
    }

    // ── Contact Field Settings state ──────────────────────────────────────────
    @track showContactSettingsModal = false;
    @track contactFieldSettings = {};

    @track _dynamicFieldDefs = null;
    _settingsInitialized = false;

    @api set fieldDefinitions(val) {
        if (val && val.length > 0) {
            this._dynamicFieldDefs = val.map(f => {
                let newKey = f.key;
                if (newKey && newKey.includes('_')) {
                    newKey = newKey.replace(/_([a-z])/g, function (g) { return g[1].toUpperCase(); });
                }
                return { ...f, key: newKey };
            });
            this._initializeFieldSettings();
        }
    }
    get fieldDefinitions() { return this._dynamicFieldDefs || []; }

    _resumeData = {};
    @api set resumeData(val) {
        this._resumeData = val;
        this._initializeFieldSettings();
    }
    get resumeData() { return this._resumeData; }

    _initializeFieldSettings() {
        if (!this._dynamicFieldDefs || this._dynamicFieldDefs.length === 0) return;
        if (!this._resumeData || Object.keys(this._resumeData).length === 0) return;
        if (this._settingsInitialized) return;

        let saved = {};
        try {
            const raw = localStorage.getItem(this._contactSettingsStorageKey());
            if (raw) saved = JSON.parse(raw);
        } catch (e) {
            console.warn('Failed to parse contact field settings', e);
        }

        const settings = {};
        
        // 1. Initialize ALL data fields from resumeData
        for (let key in this._resumeData) {
            let val = this._resumeData[key];
            let hasData = (val !== null && val !== undefined && val !== '' && (Array.isArray(val) ? val.length > 0 : true));
            settings[key] = hasData;
        }

        // 2. Ensure dynamic field def keys are also processed
        this._dynamicFieldDefs.forEach(f => {
            let val = this._resumeData[f.key];
            let hasData = (val !== null && val !== undefined && val !== '' && (Array.isArray(val) ? val.length > 0 : true));
            settings[f.key] = hasData;
        });

        // 3. Override with any saved user preferences
        for (let key in saved) {
            settings[key] = saved[key];
        }

        this.contactFieldSettings = settings;
        this._emitFieldSettings(settings);
        this._settingsInitialized = true;
    }

    get generalInfoFieldDefs() { return this.fieldDefinitions.filter(f => f.section === 'general').map(f => ({ ...f, isVisible: this.contactFieldSettings[f.key] !== false })); }
    get additionalFieldDefs() { return this.fieldDefinitions.filter(f => f.section === 'additional').map(f => ({ ...f, isVisible: this.contactFieldSettings[f.key] !== false })); }

    _contactSettingsStorageKey() { return 'rspContactFieldSettings_v4_' + (this.effectiveContactId || 'default'); }
    _saveContactFieldSettings() { try { localStorage.setItem(this._contactSettingsStorageKey(), JSON.stringify(this.contactFieldSettings)); } catch (e) { } }

    openContactSettings() { this.showContactSettingsModal = true; }
    closeContactSettings() { this.showContactSettingsModal = false; }
    handleContactFieldToggle(event) {
        const key = event.target.dataset.fieldKey;
        const isChecked = event.target.checked;
        this.contactFieldSettings = { ...this.contactFieldSettings, [key]: isChecked };
        this._saveContactFieldSettings();
        this._emitFieldSettings(this.contactFieldSettings);
    }
    resetContactFieldSettings() {
        const defaults = {};
        this.fieldDefinitions.forEach(f => { defaults[f.key] = true; });
        this.contactFieldSettings = defaults;
        this._saveContactFieldSettings();
        this._emitFieldSettings(this.contactFieldSettings);
        this.dispatchEvent(new ShowToastEvent({ title: 'Settings Reset', message: 'All fields are now visible.', variant: 'success' }));
    }
    _emitFieldSettings(settings) {
        this.dispatchEvent(new CustomEvent('rspcontactsettingschange', { bubbles: true, composed: true, detail: { settings } }));
    }
}