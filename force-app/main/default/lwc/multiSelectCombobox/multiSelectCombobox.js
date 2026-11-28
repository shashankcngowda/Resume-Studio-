import { LightningElement, api, track } from 'lwc';

export default class MultiSelectCombobox extends LightningElement {
    @api label;
    @api required = false;
    @api disabled = false;
    @api placeholder = 'Select Options...';
    
    @track _options = [];
    @track _values = [];
    @track dropdownOpen = false;
    @track showError = false;
    @track isDirty = false;

    @api
    get options() {
        return this._options;
    }
    set options(val) {
        this._options = val || [];
    }

    @api
    get value() {
        return this._values.join(';');
    }
    set value(val) {
        if (!val) {
            this._values = [];
        } else if (Array.isArray(val)) {
            this._values = val;
        } else if (typeof val === 'string') {
            this._values = val.split(';').map(v => v.trim()).filter(Boolean);
        }
    }

    @api
    reportValidity() {
        if (this.required && this._values.length === 0) {
            this.showError = true;
            return false;
        }
        this.showError = false;
        return true;
    }

    get processedOptions() {
        return this._options.map(opt => {
            const isSelected = this._values.includes(opt.value);
            return {
                ...opt,
                selected: isSelected,
                optionClass: isSelected 
                    ? 'slds-media slds-listbox__option slds-listbox__option_plain slds-media_small slds-is-selected'
                    : 'slds-media slds-listbox__option slds-listbox__option_plain slds-media_small'
            };
        });
    }

    get selectedValuesString() {
        if (this._values.length === 0) return '';
        const selectedLabels = this._options
            .filter(opt => this._values.includes(opt.value))
            .map(opt => opt.label);
        return selectedLabels.join(', ');
    }

    get comboboxClass() {
        let cls = 'slds-combobox slds-dropdown-trigger slds-dropdown-trigger_click';
        if (this.dropdownOpen) {
            cls += ' slds-is-open';
        }
        return cls;
    }

    get formElementClass() {
        let cls = 'slds-form-element';
        if (this.showError) {
            cls += ' slds-has-error';
        }
        return cls;
    }

    toggleDropdown(event) {
        if (this.disabled) return;
        this.dropdownOpen = !this.dropdownOpen;
    }

    handleBlur() {
        // Delay closing to allow onmousedown on list items to process first
        setTimeout(() => {
            this.dropdownOpen = false;
            if (this.isDirty) {
                this.reportValidity();
            }
        }, 200);
    }

    handleOptionSelect(event) {
        event.preventDefault();
        
        const val = event.currentTarget.dataset.value;
        const index = this._values.indexOf(val);
        
        if (index > -1) {
            this._values.splice(index, 1);
        } else {
            this._values.push(val);
        }
        
        this._values = [...this._values];
        this.isDirty = true;
        this.reportValidity();

        const changeEvent = new CustomEvent('change', {
            detail: { value: this._values.join(';') }
        });
        this.dispatchEvent(changeEvent);
    }
}