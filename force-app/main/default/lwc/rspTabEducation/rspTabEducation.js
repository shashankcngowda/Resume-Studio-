import { LightningElement, api, track } from 'lwc';

function buildCustomFieldsList(arr) {
    return (arr || []).map(f => ({
        ...f,
        isText:     f.type === 'text',
        isTextarea: f.type === 'textarea',
        isNumber:   f.type === 'number',
        isDate:     f.type === 'date',
        isCheckbox: f.type === 'checkbox',
        isPicklist: f.type === 'picklist',
    }));
}

function parseRecordCustomFields(jsonString) {
    try { return JSON.parse(jsonString || '[]'); } catch (e) { return []; }
}

export default class RspTabEducation extends LightningElement {
    @api educationEntries = [];
    @api employmentEntries = [];
    @api resumeData = {};
    @api contactSettings = {};
    @api photoUrl = '';
    @api customFields = [];

    @track showAddEducation = false;
    @track newEducation = {};
    @track editEducation = {};
    @track editingEducationId = null;

    _dragId = null;
    _dragType = null;

    get hasEducationEntries() { return this.educationEntries && this.educationEntries.length > 0; }
    get hasCustomFields() { return this.customFields && this.customFields.length > 0; }

    connectedCallback() {
        if (this.educationEntries) {
            const editingEntry = this.educationEntries.find(e => e.isEditing);
            if (editingEntry) {
                this.editingEducationId = editingEntry.id;
                const arr = parseRecordCustomFields(editingEntry.customFields);
                this.editEducation = {
                    id: editingEntry.id,
                    degree: editingEntry.degree || '',
                    major: editingEntry.major || '',
                    school: editingEntry.school || '',
                    city: editingEntry.city || '',
                    state: editingEntry.state || '',
                    startDate: editingEntry.startDate || '',
                    endDate: editingEntry.endDate || '',
                    gpa: editingEntry.gpa || '',
                    graduated: editingEntry.graduated || '',
                    customFields: editingEntry.customFields || '[]',
                    customFieldsList: buildCustomFieldsList(arr),
                    hasCustomFields: arr.length > 0,
                };
            }
        }
    }

    get enrichedEducationEntries() {
        return (this.educationEntries || []).map(edu => {
            const arr = parseRecordCustomFields(edu.customFields);
            return {
                ...edu,
                customFieldsList: buildCustomFieldsList(arr),
                hasCustomFields: arr.length > 0
            };
        });
    }

    handleInputChange(event) {
        const { field, group } = event.currentTarget.dataset;
        let value = event.target.value || '';
        value = value.replace(/[\u{1F300}-\u{1F9FF}\u{2600}-\u{26FF}\u{2700}-\u{27BF}\u{1F1E6}-\u{1F1FF}\u{1F600}-\u{1F64F}]/gu, '');

        if (group === 'newEducation') { this.newEducation = { ...this.newEducation, [field]: value }; }
        else if (group === 'editEducation') { this.editEducation = { ...this.editEducation, [field]: value }; }
    }

    addEducationEntry() {
        this.showAddEducation = true;
        this.editingEducationId = null;
        this.newEducation = { degree: '', school: '', major: '', city: '', state: '', startDate: '', endDate: '', gpa: '', graduated: '' };
        this._fireEducation(this.educationEntries.map(e => ({ ...e, isEditing: false })));
    }

    validateInputs() {
        const inputs = this.template.querySelectorAll('input.rg-input');
        let isValid = true;
        inputs.forEach(input => {
            if (!input.checkValidity()) {
                input.reportValidity();
                isValid = false;
            }
        });
        return isValid;
    }

    saveEducationEntry() {
        if (!this.validateInputs()) return;
        const updated = [...this.educationEntries, { id: Date.now(), ...this.newEducation, customFields: '[]', isEditing: false }];
        this.showAddEducation = false;
        this._fireEducation(updated);
    }

    cancelEducationEntry() { this.showAddEducation = false; }

    removeEducationEntry(event) {
        event.stopPropagation();
        const id = event.currentTarget.dataset.id;
        this._fireEducation(this.educationEntries.filter(e => String(e.id) !== String(id)));
    }

    editEducationEntry(event) {
        event.stopPropagation();
        const id = event.currentTarget.dataset.id;
        const entry = this.educationEntries.find(e => String(e.id) === String(id));
        if (!entry) return;
        this.editingEducationId = id;
        const arr = parseRecordCustomFields(entry.customFields);
        this.editEducation = {
            id: entry.id,
            degree: entry.degree || '',
            major: entry.major || '',
            school: entry.school || '',
            city: entry.city || '',
            state: entry.state || '',
            startDate: entry.startDate || '',
            endDate: entry.endDate || '',
            gpa: entry.gpa || '',
            graduated: entry.graduated || '',
            customFields: entry.customFields || '[]',
            customFieldsList: buildCustomFieldsList(arr),
            hasCustomFields: arr.length > 0,
        };
        this.showAddEducation = false;
        this._fireEducation(this.educationEntries.map(e => ({ ...e, isEditing: String(e.id) === String(id) })));
    }

    saveEditedEducation() {
        if (!this.validateInputs()) return;
        const updated = this.educationEntries.map(e =>
            String(e.id) === String(this.editingEducationId)
                ? {
                    ...e,
                    degree: this.editEducation.degree,
                    major: this.editEducation.major,
                    school: this.editEducation.school,
                    city: this.editEducation.city,
                    state: this.editEducation.state,
                    startDate: this.editEducation.startDate,
                    endDate: this.editEducation.endDate,
                    gpa: this.editEducation.gpa,
                    graduated: this.editEducation.graduated,
                    customFields: this.editEducation.customFields || '[]',
                    customFieldsList: this.editEducation.customFieldsList || [],
                    hasCustomFields: this.editEducation.hasCustomFields || false,
                    isEditing: false,
                  }
                : { ...e, isEditing: false }
        );
        this.editingEducationId = null;
        this._fireEducation(updated);
    }

    cancelEditEducation() {
        this.editingEducationId = null;
        this._fireEducation(this.educationEntries.map(e => ({ ...e, isEditing: false })));
    }

    handleRecordCustomFieldChange(event) {
        const fieldId = event.currentTarget.dataset.fieldId;
        const newValue = event.target.type === 'checkbox' ? event.target.checked : event.target.value;
        const arr = parseRecordCustomFields(this.editEducation.customFields);
        const idx = arr.findIndex(f => f.id === fieldId);
        if (idx > -1) {
            arr[idx] = { ...arr[idx], value: newValue };
            this.editEducation = {
                ...this.editEducation,
                customFields: JSON.stringify(arr),
                customFieldsList: buildCustomFieldsList(arr),
            };
        }
    }

    openRecordFieldManager(event) {
        // Bubble up to parent rspEditor
        const detail = {
            recordType: event.currentTarget.dataset.recordType,
            recordId: event.currentTarget.dataset.recordId
        };
        this.dispatchEvent(new CustomEvent('openrecordfieldmanager', { detail }));
    }
    
    // EXPOSED METHOD for parent to call when a new per-record field is created
    @api
    addRecordCustomField(newField) {
        if (!this.editingEducationId) return;
        const arr = parseRecordCustomFields(this.editEducation.customFields);
        arr.push(newField);
        this.editEducation = {
            ...this.editEducation,
            customFields: JSON.stringify(arr),
            customFieldsList: buildCustomFieldsList(arr),
            hasCustomFields: true,
        };
    }

    handleDragStartEducation(event) {
        const id = event.currentTarget.dataset.id;
        try { event.dataTransfer.setData('text/plain', JSON.stringify({ id, type: 'education' })); } catch (e) { }
        event.dataTransfer.effectAllowed = 'move';
        this._dragId = id; this._dragType = 'education';
    }
    handleDragOverEducation(event) { event.preventDefault(); event.dataTransfer.dropEffect = 'move'; }
    handleDropEducation(event) {
        event.preventDefault();
        const dropId = event.currentTarget.dataset.id;
        let dragId = this._dragId;
        try { const raw = event.dataTransfer.getData('text/plain'); if (raw) { dragId = JSON.parse(raw).id; } } catch (e) { }
        if (!dragId || String(dragId) === String(dropId)) return;
        const list = [...this.educationEntries];
        const di = list.findIndex(i => String(i.id) === String(dragId));
        const dp = list.findIndex(i => String(i.id) === String(dropId));
        if (di > -1 && dp > -1) { const [d] = list.splice(di, 1); list.splice(dp, 0, d); this._fireEducation(list); }
        this._dragId = null; this._dragType = null;
    }

    _fireEducation(entries) {
        this.dispatchEvent(new CustomEvent('rspeducationchange', { bubbles: true, composed: true, detail: { entries } }));
    }

    // ── Tab-level Custom Fields ──
    handleCustomFieldValueChange(event) {
        const fieldId = event.currentTarget.dataset.fieldId;
        const newValue = event.target.type === 'checkbox' ? event.target.checked : event.target.value;
        this.dispatchEvent(new CustomEvent('customfieldchange', { detail: { fieldId, value: newValue } }));
    }
    openFieldManager() { this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'openmanager' } })); }
    openFieldManagerForEdit(event) { this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'edit', id: event.currentTarget.dataset.id } })); }
    deleteCustomFieldConfirm(event) { this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'delete', id: event.currentTarget.dataset.id } })); }
    handleCustomFieldDragStart(event) { this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'dragstart', id: event.currentTarget.dataset.id }, effectAllowed: 'move' })); try { event.dataTransfer.setData('text/plain', event.currentTarget.dataset.id); } catch(e){} }
    handleCustomFieldDragOver(event) { event.preventDefault(); event.dataTransfer.dropEffect = 'move'; }
    handleCustomFieldDrop(event) { event.preventDefault(); let dragId; try { dragId = event.dataTransfer.getData('text/plain'); } catch(e){} if (!dragId) return; this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'drop', dragId, dropId: event.currentTarget.dataset.id } })); }
}