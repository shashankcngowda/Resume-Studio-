import { LightningElement, api, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { CloseActionScreenEvent } from 'lightning/actions';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { loadScript } from 'lightning/platformResourceLoader';
import mammothScript from '@salesforce/resourceUrl/mammoth';

import parseResumeForContact from '@salesforce/apex/HomeResumeParserController.parseResumeForContact';
import applyContactUpdates from '@salesforce/apex/HomeResumeParserController.applyContactUpdates';
import getContactFiles from '@salesforce/apex/HomeResumeParserController.getContactFiles';
import getExistingFileData from '@salesforce/apex/HomeResumeParserController.getExistingFileData';
import { extractResumeText } from 'c/ocrTextExtractor';

export default class ContactResumeParser extends LightningElement {
    @api recordId; // The Contact ID

    @track isLoading = false;
    @track isReviewing = false;
    
    @track mappedFields = [];
    @track excludedFields = [];
    
    @track existingFiles = [];
    @track hasExistingFiles = false;

    // State to hold data between parse and save
    parsedJsonStr = '';
    fileBase64 = '';
    fileName = '';
    mimeType = '';
    existingContentDocId = ''; // Used if parsing an existing file

    @track fileSelected = false;
    selectedFile = null;

    @track excludedFields = [];
    @track fieldRules = {};

    _mammothLoaded = false;
    _boundCloseAllDropdowns = this.closeAllDropdowns.bind(this);

    connectedCallback() {
        window.addEventListener('click', this._boundCloseAllDropdowns);
    }

    disconnectedCallback() {
        window.removeEventListener('click', this._boundCloseAllDropdowns);
    }

    closeAllDropdowns() {
        if (!this.mappedFields) return;
        this.mappedFields = this.mappedFields.map(f => {
            return { ...f, isDropdownOpen: false };
        });
    }

    @wire(getContactFiles, { contactId: '$recordId' })
    wiredFiles({ error, data }) {
        if (data) {
            this.existingFiles = data.map(file => ({
                ...file,
                formattedSize: this.formatBytes(file.size),
                icon: file.fileType === 'PDF' ? 'doctype:pdf' : 'doctype:word'
            }));
            this.hasExistingFiles = data.length > 0;
        } else if (error) {
            console.error('Error fetching existing files:', error);
        }
    }

    formatBytes(bytes, decimals = 1) {
        if (!+bytes) return '0 Bytes';
        const k = 1024;
        const dm = decimals < 0 ? 0 : decimals;
        const sizes = ['Bytes', 'KB', 'MB'];
        const i = Math.floor(Math.log(bytes) / Math.log(k));
        return `${parseFloat((bytes / Math.pow(k, i)).toFixed(dm))} ${sizes[i]}`;
    }

    triggerFileInput(event) {
        if (event) {
            event.stopPropagation();
            if (event.target && event.target.tagName === 'INPUT') return;
        }
        const input = this.template.querySelector('.file-input');
        if (input) input.click();
    }

    handleInternalDragStart(event) {
        const id = event.currentTarget.dataset.id;
        const title = event.currentTarget.dataset.title;
        const type = event.currentTarget.dataset.type;
        
        event.dataTransfer.setData('internalFileId', id);
        event.dataTransfer.setData('internalFileTitle', title);
        event.dataTransfer.setData('internalFileType', type);
        event.dataTransfer.effectAllowed = 'copy';
    }

    handleDragOver(event) {
        event.preventDefault();
        const dropZone = this.template.querySelector('.drag-drop-zone');
        if(dropZone) dropZone.classList.add('drag-over');
    }

    handleDragLeave(event) {
        event.preventDefault();
        const dropZone = this.template.querySelector('.drag-drop-zone');
        if(dropZone) dropZone.classList.remove('drag-over');
    }

    handleDrop(event) {
        event.preventDefault();
        const dropZone = this.template.querySelector('.drag-drop-zone');
        if(dropZone) dropZone.classList.remove('drag-over');
        
        const internalFileId = event.dataTransfer.getData('internalFileId');
        if (internalFileId) {
            const title = event.dataTransfer.getData('internalFileTitle');
            const type = event.dataTransfer.getData('internalFileType');
            this.setExistingFile(internalFileId, title, type);
            return;
        }

        const files = event.dataTransfer.files;
        if (files && files.length > 0) {
            this.setFile(files[0]);
        }
    }

    handleFileSelected(event) {
        const file = event.target.files[0];
        if (!file) return;
        this.setFile(file);
    }

    setFile(file) {
        this.selectedFile = file;
        this.fileName = file.name;
        this.mimeType = file.type || 'application/octet-stream';
        this.existingContentDocId = ''; // Reset existing file ID
        this.fileSelected = true;
    }

    async setExistingFile(id, title, type) {
        this.isLoading = true;
        try {
            this.existingContentDocId = id;
            this.existingFileType = type;
            this.selectedFile = null;
            
            const fileData = await getExistingFileData({ contentDocumentId: id });
            this.fileBase64 = fileData.base64;
            this.mimeType = fileData.mimeType;
            this.fileName = fileData.fileName;
            
            this.fileSelected = true;
        } catch (e) {
            this.showToast('Error', 'Could not load existing file.', 'error');
        } finally {
            this.isLoading = false;
        }
    }

    clearFile() {
        this.selectedFile = null;
        this.fileName = '';
        this.mimeType = '';
        this.fileBase64 = '';
        this.existingContentDocId = '';
        this.existingFileType = '';
        this.fileSelected = false;
    }

    async startParsing() {
        if (this.selectedFile) {
            this.processFile(this.selectedFile);
        } else if (this.fileBase64) {
            let extractedText = '';
            
            const isDocx = this.existingFileType === 'WORD_X' 
                        || this.existingFileType === 'WORD' 
                        || (this.fileName && this.fileName.toLowerCase().endsWith('.docx'));
                        
            if (isDocx) {
                this.isLoading = true;
                try {
                    if (!this._mammothLoaded) {
                        await loadScript(this, mammothScript);
                        this._mammothLoaded = true;
                    }
                    const binaryString = window.atob(this.fileBase64);
                    const len = binaryString.length;
                    const bytes = new Uint8Array(len);
                    for (let i = 0; i < len; i++) {
                        bytes[i] = binaryString.charCodeAt(i);
                    }
                    // eslint-disable-next-line no-undef
                    const result = await window.mammoth.extractRawText({ arrayBuffer: bytes.buffer });
                    extractedText = result.value || '';
                } catch (e) {
                    console.error('Error extracting text from existing DOCX:', e);
                    this.showToast('Error', 'Failed to extract text from DOCX.', 'error');
                } finally {
                    this.isLoading = false;
                }
            }
            
            this.callParseAPI(extractedText);
        }
    }

    async processFile(file) {
        this.isLoading = true;
        try {
            const nameLower = file.name.toLowerCase();
            let extractedText = '';

            if (nameLower.endsWith('.docx')) {
                if (!this._mammothLoaded) {
                    await loadScript(this, mammothScript);
                    this._mammothLoaded = true;
                }
                const arrayBuffer = await file.arrayBuffer();
                // eslint-disable-next-line no-undef
                const result = await window.mammoth.extractRawText({ arrayBuffer });
                extractedText = result.value || '';
            }

            this.fileBase64 = await this.fileToBase64(file);
            await this.callParseAPI(extractedText);
        } catch (error) {
            this.showToast('Error parsing resume', error.body ? error.body.message : error.message, 'error');
            this.isLoading = false;
        }
    }

    async callParseAPI(extractedText) {
        this.isLoading = true;
        try {
            // PDFs, scanned PDFs, images and legacy .doc files are read in the browser (DOCX was handled above)
            if (!extractedText) {
                extractedText = await extractResumeText(this, this.fileBase64, this.fileName, this.mimeType);
            }
            const response = await parseResumeForContact({
                fileBase64: this.fileBase64,
                mimeType: this.mimeType,
                fileName: this.fileName,
                extractedText: extractedText,
                contactId: this.recordId
            });

            if (response && response.status === 'SUCCESS') {
                this.parsedJsonStr = response.parsedJsonStr;
                this.mappedFields = response.mappedFields.map((f, index, array) => {
                    this.fieldRules[f.fieldApi] = f.reason;
                    
                    const dropStyle = 'top: 100%; right: 0; position: absolute; z-index: 9999; margin-top: 4px;';
                    const dropClass = 'custom-dropdown-menu slds-dropdown slds-dropdown_right slds-dropdown_small';

                    return {
                        ...f,
                        displayOldValue: this.stripHtml(f.oldValue),
                        displayNewValue: this.stripHtml(f.newValue),
                        currentRule: f.reason,
                        badgeClass: this.getBadgeClass(f.reason),
                        isDropdownOpen: false,
                        dropdownStyle: dropStyle,
                        dropdownClass: dropClass
                    };
                });
                this.isReviewing = true;
            } else {
                throw new Error(response.error || 'Unknown error occurred.');
            }
        } catch (error) {
            this.showToast('Error parsing resume', error.body ? error.body.message : error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    stripHtml(html) {
        if (!html) return html;
        // DOMParser builds an inert document: no scripts run and no images/resources load
        const doc = new DOMParser().parseFromString(String(html), 'text/html');
        return (doc.body && doc.body.textContent) || '';
    }

    getBadgeClass(rule) {
        if (rule === 'Always Update') return 'badge-update';
        if (rule === 'Skip') return 'badge-skip badge-user-excluded';
        return 'badge-skip'; // Update if Empty
    }

    get hasMappedFields() {
        return this.mappedFields && this.mappedFields.length > 0;
    }

    get hasNoMappedFields() {
        return !this.mappedFields || this.mappedFields.length === 0;
    }

    toggleDropdown(event) {
        event.stopPropagation();
        const apiName = event.currentTarget.dataset.api;
        
        this.mappedFields = this.mappedFields.map(f => {
            if (f.fieldApi === apiName) {
                return { ...f, isDropdownOpen: !f.isDropdownOpen };
            }
            return { ...f, isDropdownOpen: false };
        });
    }

    selectRule(event) {
        event.stopPropagation();
        const apiName = event.currentTarget.dataset.api;
        const selectedRule = event.currentTarget.dataset.rule;
        
        this.fieldRules[apiName] = selectedRule;

        this.mappedFields = this.mappedFields.map(f => {
            if (f.fieldApi === apiName) {
                return {
                    ...f,
                    currentRule: selectedRule,
                    badgeClass: this.getBadgeClass(selectedRule),
                    isDropdownOpen: false
                };
            }
            return f;
        });
    }

    async handleUpdateContact() {
        this.isLoading = true;
        try {
            const result = await applyContactUpdates({
                contactId: this.recordId,
                parsedJsonStr: this.parsedJsonStr,
                fileBase64: this.fileBase64,
                fileName: this.fileName,
                mimeType: this.mimeType,
                fieldRulesJson: JSON.stringify(this.fieldRules),
                existingContentDocId: this.existingContentDocId || null
            });

            if (result === 'SUCCESS') {
                this.showToast('Success', 'Contact updated successfully with new child records!', 'success');
                this.closeAction();
                // Refresh the record page
                notifyRecordUpdateAvailable([{recordId: this.recordId}]);
            } else {
                throw new Error(result);
            }
        } catch (error) {
            this.showToast('Error updating contact', error.body ? error.body.message : error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    fileToBase64(file) {
        return new Promise((resolve, reject) => {
            const reader = new FileReader();
            reader.onload = () => resolve(reader.result.split(',')[1]);
            reader.onerror = error => reject(error);
            reader.readAsDataURL(file);
        });
    }

    closeAction() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}