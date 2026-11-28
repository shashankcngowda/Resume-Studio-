import { LightningElement, api, track } from 'lwc';

// Hides day when it is '01' (start-date default) OR last day of month (end-date default)
function formatDateUSA(raw) {
    if (!raw) return '';
    const t = raw.trim();
    if (/^present$/i.test(t) || /^current$/i.test(t)) return t;
    const isLastDay = (d, m, y) =>
        parseInt(d, 10) === new Date(parseInt(y, 10), parseInt(m, 10), 0).getDate();
    if (/^\d{4}-\d{2}-\d{2}$/.test(t)) {
        const [y, m, d] = t.split('-');
        if (d === '01' || isLastDay(d, m, y)) return `${m}/${y}`;
        return `${m}/${d}/${y}`;
    }
    if (/^\d{4}-\d{2}$/.test(t)) {
        const [y, m] = t.split('-');
        return `${m}/${y}`;
    }
    if (/^\d{2}\/\d{2}\/\d{4}$/.test(t)) {
        const [m, d, y] = t.split('/');
        if (d === '01' || isLastDay(d, m, y)) return `${m}/${y}`;
        return t;
    }
    return t;
}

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

// Convert plain-text (newline-separated) description to HTML paragraphs for rich text editor.
// If content is already HTML, return as-is.
function toRichTextHtml(text) {
    if (!text) return '';
    if (text.trim().startsWith('<')) return text;
    return text.split('\n')
        .filter(line => line.trim().length > 0)
        .map(line => `<p>${line.trim()}</p>`)
        .join('');
}

export default class RspTabJobHistory extends LightningElement {
    @api employmentEntries = [];
    @api educationEntries = [];
    @api resumeData = {};
    @api contactSettings = {};
    @api photoUrl = '';
    @api customFields = [];

    @track showAddEmployment = false;
    @track newEmployment = {};
    @track editEmployment = {};
    @track editingEmploymentId = null;

    _dragId = null;
    _dragType = null;

    get hasEmploymentEntries() { return this.employmentEntries && this.employmentEntries.length > 0; }
    get hasCustomFields() { return this.customFields && this.customFields.length > 0; }

    connectedCallback() {
        if (this.employmentEntries) {
            const editingEntry = this.employmentEntries.find(e => e.isEditing);
            if (editingEntry) {
                this.editingEmploymentId = editingEntry.id;
                const arr = parseRecordCustomFields(editingEntry.customFields);
                this.editEmployment = {
                    id: editingEntry.id,
                    positionTitle: editingEntry.positionTitle || '',
                    organizationName: editingEntry.organizationName || '',
                    positionType: editingEntry.positionType || '',
                    startDate: formatDateUSA(editingEntry.startDate || ''),
                    endDate:   formatDateUSA(editingEntry.endDate   || ''),
                    city: editingEntry.city || '',
                    state: editingEntry.state || '',
                    description: editingEntry.description || '',
                    jobDuties: editingEntry.jobDuties || '',
                    customFields: editingEntry.customFields || '[]',
                    customFieldsList: buildCustomFieldsList(arr),
                    hasCustomFields: arr.length > 0,
                };
            }
        }
    }

    get enrichedEmploymentEntries() {
        return (this.employmentEntries || []).map(emp => {
            const arr = parseRecordCustomFields(emp.customFields);
            // Strip HTML tags for the collapsed card preview
            const plainDesc = (emp.description || '').replace(/<[^>]+>/g, '').trim();
            // Format date range for display (hide default day-01 / last-day)
            let dateRange = '';
            if (emp.startDate) dateRange += formatDateUSA(emp.startDate);
            if (emp.endDate) dateRange += (dateRange ? ' – ' : '') + formatDateUSA(emp.endDate);
            else if (emp.startDate) dateRange += ' – Present';
            return {
                ...emp,
                displayStartDate: formatDateUSA(emp.startDate || ''),
                displayEndDate:   formatDateUSA(emp.endDate   || ''),
                dateRange,
                descriptionPreview: plainDesc,
                customFieldsList: buildCustomFieldsList(arr),
                hasCustomFields: arr.length > 0
            };
        });
    }

    handleInputChange(event) {
        const { field, group } = event.currentTarget.dataset;
        let value = event.target.value || '';
        value = value.replace(/[\u{1F300}-\u{1F9FF}\u{2600}-\u{26FF}\u{2700}-\u{27BF}\u{1F1E6}-\u{1F1FF}\u{1F600}-\u{1F64F}]/gu, '');

        if (group === 'newEmployment') { this.newEmployment = { ...this.newEmployment, [field]: value }; }
        else if (group === 'editEmployment') { this.editEmployment = { ...this.editEmployment, [field]: value }; }
    }

    handleRichTextChange(event) {
        const { field, group } = event.currentTarget.dataset;
        const value = event.target.value || '';
        if (group === 'newEmployment') { this.newEmployment = { ...this.newEmployment, [field]: value }; }
        else if (group === 'editEmployment') { this.editEmployment = { ...this.editEmployment, [field]: value }; }
    }

    addEmploymentEntry() {
        this.showAddEmployment = true;
        this.editingEmploymentId = null;
        this.newEmployment = { positionTitle: '', organizationName: '', positionType: '', startDate: '', endDate: '', city: '', state: '', description: '', jobDuties: '' };
        this._fireEmployment(this.employmentEntries.map(e => ({ ...e, isEditing: false })));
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

    saveEmploymentEntry() {
        if (!this.validateInputs()) return;
        const updated = [...this.employmentEntries, { id: Date.now(), ...this.newEmployment, customFields: '[]', isEditing: false }];
        this.showAddEmployment = false;
        this._fireEmployment(updated);
    }

    cancelEmploymentEntry() { this.showAddEmployment = false; }

    removeEmploymentEntry(event) {
        event.stopPropagation();
        const id = event.currentTarget.dataset.id;
        this._fireEmployment(this.employmentEntries.filter(e => String(e.id) !== String(id)));
    }

    editEmploymentEntry(event) {
        event.stopPropagation();
        const id = event.currentTarget.dataset.id;
        const entry = this.employmentEntries.find(e => String(e.id) === String(id));
        if (!entry) return;
        this.editingEmploymentId = id;
        const arr = parseRecordCustomFields(entry.customFields);
        this.editEmployment = {
            id: entry.id,
            positionTitle: entry.positionTitle || '',
            organizationName: entry.organizationName || '',
            positionType: entry.positionType || '',
            startDate: formatDateUSA(entry.startDate || ''),
            endDate:   formatDateUSA(entry.endDate   || ''),
            city: entry.city || '',
            state: entry.state || '',
            description: toRichTextHtml(entry.description || ''),
            jobDuties: entry.jobDuties || '',
            customFields: entry.customFields || '[]',
            customFieldsList: buildCustomFieldsList(arr),
            hasCustomFields: arr.length > 0,
        };
        this.showAddEmployment = false;
        this._fireEmployment(this.employmentEntries.map(e => ({ ...e, isEditing: String(e.id) === String(id) })));
    }

    saveEditedEmployment() {
        if (!this.validateInputs()) return;
        const updated = this.employmentEntries.map(e =>
            String(e.id) === String(this.editingEmploymentId)
                ? {
                    ...e,
                    positionTitle: this.editEmployment.positionTitle,
                    organizationName: this.editEmployment.organizationName,
                    positionType: this.editEmployment.positionType,
                    startDate: this.editEmployment.startDate,
                    endDate: this.editEmployment.endDate,
                    city: this.editEmployment.city,
                    state: this.editEmployment.state,
                    description: this.editEmployment.description,
                    jobDuties: this.editEmployment.jobDuties,
                    customFields: this.editEmployment.customFields || '[]',
                    customFieldsList: this.editEmployment.customFieldsList || [],
                    hasCustomFields: this.editEmployment.hasCustomFields || false,
                    isEditing: false,
                  }
                : { ...e, isEditing: false }
        );
        this.editingEmploymentId = null;
        this._fireEmployment(updated);
    }

    cancelEditEmployment() {
        this.editingEmploymentId = null;
        this._fireEmployment(this.employmentEntries.map(e => ({ ...e, isEditing: false })));
    }

    handleRecordCustomFieldChange(event) {
        const fieldId = event.currentTarget.dataset.fieldId;
        const newValue = event.target.type === 'checkbox' ? event.target.checked : event.target.value;
        const arr = parseRecordCustomFields(this.editEmployment.customFields);
        const idx = arr.findIndex(f => f.id === fieldId);
        if (idx > -1) {
            arr[idx] = { ...arr[idx], value: newValue };
            this.editEmployment = {
                ...this.editEmployment,
                customFields: JSON.stringify(arr),
                customFieldsList: buildCustomFieldsList(arr),
            };
        }
    }

    openRecordFieldManager(event) {
        const detail = {
            recordType: event.currentTarget.dataset.recordType,
            recordId: event.currentTarget.dataset.recordId
        };
        this.dispatchEvent(new CustomEvent('openrecordfieldmanager', { detail }));
    }

    @api
    addRecordCustomField(newField) {
        if (!this.editingEmploymentId) return;
        const arr = parseRecordCustomFields(this.editEmployment.customFields);
        arr.push(newField);
        this.editEmployment = {
            ...this.editEmployment,
            customFields: JSON.stringify(arr),
            customFieldsList: buildCustomFieldsList(arr),
            hasCustomFields: true,
        };
    }

    handleDragStartEmployment(event) {
        const id = event.currentTarget.dataset.id;
        try { event.dataTransfer.setData('text/plain', JSON.stringify({ id, type: 'employment' })); } catch (e) { }
        event.dataTransfer.effectAllowed = 'move';
        this._dragId = id; this._dragType = 'employment';
    }
    handleDragOverEmployment(event) { event.preventDefault(); event.dataTransfer.dropEffect = 'move'; }
    handleDropEmployment(event) {
        event.preventDefault();
        const dropId = event.currentTarget.dataset.id;
        let dragId = this._dragId;
        try { const raw = event.dataTransfer.getData('text/plain'); if (raw) { dragId = JSON.parse(raw).id; } } catch (e) { }
        if (!dragId || String(dragId) === String(dropId)) return;
        const list = [...this.employmentEntries];
        const di = list.findIndex(i => String(i.id) === String(dragId));
        const dp = list.findIndex(i => String(i.id) === String(dropId));
        if (di > -1 && dp > -1) { const [d] = list.splice(di, 1); list.splice(dp, 0, d); this._fireEmployment(list); }
        this._dragId = null; this._dragType = null;
    }

    _fireEmployment(entries) {
        this.dispatchEvent(new CustomEvent('rspemploymentchange', { bubbles: true, composed: true, detail: { entries } }));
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