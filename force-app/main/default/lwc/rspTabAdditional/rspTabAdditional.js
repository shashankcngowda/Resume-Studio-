import { LightningElement, api } from 'lwc';

export default class RspTabAdditional extends LightningElement {
    @api resumeData = {};
    @api contactSettings = {};
    @api employmentEntries = [];
    @api educationEntries = [];
    @api photoUrl = '';
    @api fieldDefinitions = [];
    @api customFields = [];

    get hasCustomFields() {
        return this.customFields && this.customFields.length > 0;
    }

    get dynamicAdditionalFields() {
        if (!this.fieldDefinitions) return [];
        return this.fieldDefinitions
            .filter(f => f.section === 'additional' && this.contactSettings[f.key] !== false)
            .map(f => {
                return {
                    ...f,
                    value: (this.resumeData && this.resumeData[f.key] != null) ? this.resumeData[f.key] : '',
                    fieldClass: f.type === 'textarea' ? 'rg-field rg-span2' : 'rg-field',
                    isTextarea: f.type === 'textarea',
                    isDate: f.type === 'date',
                    isNumber: f.type === 'number',
                    isEmail: f.type === 'email',
                    isTel: f.type === 'tel',
                    isUrl: f.type === 'url',
                    isPicklist: f.type === 'picklist',
                    picklistOptions: f.picklistOptions || [],
                    isText: (!f.type || f.type === 'text')
                };
            });
    }

    handleInputChange(event) {
        const field = event.currentTarget.dataset.field;
        let value = event.target.value || '';
        value = value.replace(/[\u{1F300}-\u{1F9FF}\u{2600}-\u{26FF}\u{2700}-\u{27BF}\u{1F1E6}-\u{1F1FF}\u{1F600}-\u{1F64F}]/gu, '');
        this.dispatchEvent(new CustomEvent('resumedatachange', { detail: { field, value } }));
    }

    handleCustomFieldValueChange(event) {
        const fieldId = event.currentTarget.dataset.fieldId;
        const newValue = event.target.type === 'checkbox' ? event.target.checked : event.target.value;
        this.dispatchEvent(new CustomEvent('customfieldchange', { detail: { fieldId, value: newValue } }));
    }

    openFieldManager() {
        this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'openmanager' } }));
    }

    openFieldManagerForEdit(event) {
        this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'edit', id: event.currentTarget.dataset.id } }));
    }

    deleteCustomFieldConfirm(event) {
        this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'delete', id: event.currentTarget.dataset.id } }));
    }

    handleCustomFieldDragStart(event) {
        this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'dragstart', id: event.currentTarget.dataset.id }, effectAllowed: 'move' }));
        try { event.dataTransfer.setData('text/plain', event.currentTarget.dataset.id); } catch(e){}
    }

    handleCustomFieldDragOver(event) {
        event.preventDefault();
        event.dataTransfer.dropEffect = 'move';
    }

    handleCustomFieldDrop(event) {
        event.preventDefault();
        let dragId;
        try { dragId = event.dataTransfer.getData('text/plain'); } catch(e){}
        if (!dragId) return;
        this.dispatchEvent(new CustomEvent('customfieldaction', { detail: { action: 'drop', dragId, dropId: event.currentTarget.dataset.id } }));
    }
}