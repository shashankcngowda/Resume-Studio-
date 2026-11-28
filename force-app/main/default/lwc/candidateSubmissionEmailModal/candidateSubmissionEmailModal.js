import { LightningElement, api, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import searchContacts from '@salesforce/apex/CandidateSubmissionReviewController.searchContacts';
import getEmailTemplateFolders from '@salesforce/apex/CandidateSubmissionReviewController.getEmailTemplateFolders';
import getEmailTemplatesByFolder from '@salesforce/apex/CandidateSubmissionReviewController.getEmailTemplatesByFolder';
import renderEmailTemplate from '@salesforce/apex/CandidateSubmissionReviewController.renderEmailTemplate';
import getEmailAttachments from '@salesforce/apex/CandidateSubmissionReviewController.getEmailAttachments';
export default class CandidateSubmissionEmailModal extends LightningElement {
    @api recordId;
    @api emailActionLabel = 'Send Email';
    @api showReviewerNotes = false;
    
    _toRecipients = [];
    @api get toRecipients() { return this._toRecipients; }
    set toRecipients(value) { this._toRecipients = value ? [...value] : []; }

    _ccRecipients = [];
    @api get ccRecipients() { return this._ccRecipients; }
    set ccRecipients(value) { this._ccRecipients = value ? [...value] : []; }

    _bccRecipients = [];
    @api get bccRecipients() { return this._bccRecipients; }
    set bccRecipients(value) { this._bccRecipients = value ? [...value] : []; }
    @api emailSubject = '';
    @api emailBody = '';
    @api comments = '';

    // Properties passed from wizard state to show accurate attachments before DB save
    // Defaulting to null ensures that if they are omitted (like from the Review page), the Apex controller falls back to saved DB state.
    @api isCombineEnabled = null;
    @api mergedAttachmentId = null;
    @api individualDocIds = null;

    @track isUpdating = false;
    @track isSendingEmail = false;

    // Attachments
    @track attachments = [];
    @track hasAttachments = false;

    @wire(getEmailAttachments, { 
        recordId: '$recordId',
        isCombineEnabled: '$isCombineEnabled',
        mergedDocIdStr: '$mergedAttachmentId',
        individualDocIdsStr: '$individualDocIds'
    })
    wiredAttachments({ error, data }) {
        if (data) {
            this.attachments = data;
            this.hasAttachments = data.length > 0;
        } else if (error) {
            console.error('Error loading attachments:', error);
        }
    }

    // Contact Search
    @track contactSearchTerm = '';
    @track contactSuggestions = [];
    @track activeSearchField = '';
    @track isSearchingContacts = false;
    @track showContactSuggestions = false;

    get showContactSuggestionsTo() { return this.activeSearchField === 'to' && this.showContactSuggestions; }
    get showContactSuggestionsCc() { return this.activeSearchField === 'cc' && this.showContactSuggestions; }
    get showContactSuggestionsBcc() { return this.activeSearchField === 'bcc' && this.showContactSuggestions; }

    // Template Picker
    @track templateFolders = [];
    @track folderTemplates = [];
    @track selectedFolderId = '';
    @track selectedTemplateId = '';

    get isTemplatePickerDisabled() {
        return !this.folderTemplates || this.folderTemplates.length === 0;
    }

    _hasInitializedRichText = false;

    // ─── Lifecycle Hooks ─────────────────────────────────────────────────────
    connectedCallback() {
        getEmailTemplateFolders()
            .then(folders => {
                this.templateFolders = folders.map(f => ({ label: f.name, value: f.id }));
            })
            .catch(error => console.error(error));
    }

    renderedCallback() {
        if (!this._hasInitializedRichText) {
            const richTextEl = this.template.querySelector('lightning-input-rich-text');
            if (richTextEl) {
                richTextEl.value = this.emailBody;
                this._hasInitializedRichText = true;
            }
        }
    }

    // ─── Event dispatchers ───────────────────────────────────────────────────

    closeEmailModal() {
        this.dispatchEvent(new CustomEvent('close'));
    }

    handleSendEmail() {
        if (this.showReviewerNotes && !this.comments) {
            // Let the parent handle validation if they want
        }

        const toStr = this.toRecipients.map(r => r.email).join(',');
        
        if (!toStr) {
            this.dispatchEvent(new ShowToastEvent({
                title: 'Missing Recipient',
                message: 'Please provide at least one email address in the "To" field.',
                variant: 'error'
            }));
            return;
        }

        const ccStr = this.ccRecipients.map(r => r.email).join(',');
        const bccStr = this.bccRecipients.map(r => r.email).join(',');

        const richTextEl = this.template.querySelector('lightning-input-rich-text');
        const finalBody = richTextEl ? richTextEl.value : this.emailBody;

        this.dispatchEvent(new CustomEvent('send', {
            detail: {
                toAddress: toStr,
                ccAddress: ccStr,
                bccAddress: bccStr,
                subject: this.emailSubject,
                body: finalBody,
                comments: this.comments
            }
        }));
    }

    @api
    setSendingState(isSending) {
        this.isSendingEmail = isSending;
    }

    // ─── Template Handling ───────────────────────────────────────────────────

    handleFolderChange(event) {
        this.selectedFolderId = event.target.value;
        this.selectedTemplateId = '';
        this.folderTemplates = [];
        if (!this.selectedFolderId) return;

        this.isUpdating = true;
        getEmailTemplatesByFolder({ folderId: this.selectedFolderId })
            .then(templates => {
                this.folderTemplates = templates.map(t => ({ label: t.Name, value: t.Id }));
            })
            .catch(error => {
                console.error(error);
            })
            .finally(() => {
                this.isUpdating = false;
            });
    }

    handleTemplateChange(event) {
        this.selectedTemplateId = event.target.value;
        if (!this.selectedTemplateId) return;

        this.isUpdating = true;
        renderEmailTemplate({ recordId: this.recordId, templateId: this.selectedTemplateId })
            .then(result => {
                this.emailSubject = result.subject;
                
                let bodyHtml = result.body || '';
                // WORKAROUND: lightning-input-rich-text (Quill.js) does not support <table> tags and will 
                // instantly delete them the moment the user clicks to edit. We convert simple tables to paragraphs.
                bodyHtml = bodyHtml.replace(/<table[^>]*>/gi, '');
                bodyHtml = bodyHtml.replace(/<\/table>/gi, '');
                bodyHtml = bodyHtml.replace(/<tr[^>]*>/gi, '<p>');
                bodyHtml = bodyHtml.replace(/<\/tr>/gi, '</p>');
                bodyHtml = bodyHtml.replace(/<td[^>]*>/gi, '');
                bodyHtml = bodyHtml.replace(/<\/td>/gi, ' ');
                bodyHtml = bodyHtml.replace(/<tbody[^>]*>/gi, '');
                bodyHtml = bodyHtml.replace(/<\/tbody>/gi, '');
                bodyHtml = bodyHtml.replace(/<html[^>]*>/gi, '');
                bodyHtml = bodyHtml.replace(/<\/html>/gi, '');
                bodyHtml = bodyHtml.replace(/<body[^>]*>/gi, '');
                bodyHtml = bodyHtml.replace(/<\/body>/gi, '');

                this.emailBody = bodyHtml;
                const richTextEl = this.template.querySelector('lightning-input-rich-text');
                if (richTextEl) {
                    richTextEl.value = bodyHtml;
                }
            })
            .catch(error => {
                console.error(error);
                let msg = 'Unknown error';
                if (error && error.body && error.body.message) {
                    msg = error.body.message;
                } else if (error && error.message) {
                    msg = error.message;
                }
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Error Rendering Template',
                    message: msg,
                    variant: 'error',
                    mode: 'sticky'
                }));
            })
            .finally(() => {
                this.isUpdating = false;
            });
    }

    // ─── Email Form Handling ─────────────────────────────────────────────────

    handleSubjectChange(event) {
        this.emailSubject = event.target.value;
    }
    
    handleCommentChange(event) {
        this.comments = event.target.value;
    }

    // ─── Contact Search (Pills) ──────────────────────────────────────────────

    get hasContactSuggestions() {
        return this.contactSuggestions && this.contactSuggestions.length > 0;
    }

    handleRecipientFocus(event) {
        this.activeSearchField = event.target.dataset.field;
        this.contactSearchTerm = event.target.value;
        if (this.contactSearchTerm && this.contactSearchTerm.length > 1) {
            this.showContactSuggestions = true;
        }
    }

    handleRecipientBlur() {
        setTimeout(() => {
            this.showContactSuggestions = false;
            if (this.contactSearchTerm && this.activeSearchField) {
                const term = this.contactSearchTerm.trim();
                if (term.includes('@')) {
                    this.addPill(this.activeSearchField, term, term);
                }
            }
            this.contactSearchTerm = '';
            const inputs = this.template.querySelectorAll('.csr-pm-input-wrapper input');
            inputs.forEach(input => input.value = '');
        }, 200);
    }

    handleRecipientSearch(event) {
        this.activeSearchField = event.target.dataset.field;
        this.contactSearchTerm = event.target.value;

        if (this.contactSearchTerm.length < 2) {
            this.contactSuggestions = [];
            this.showContactSuggestions = false;
            return;
        }

        this.isSearchingContacts = true;
        this.showContactSuggestions = true;
        searchContacts({ searchTerm: this.contactSearchTerm })
            .then(result => {
                const selectedEmails = new Set();
                [...this.toRecipients, ...this.ccRecipients, ...this.bccRecipients].forEach(p => {
                    if (p.email) selectedEmails.add(p.email.toLowerCase());
                });

                this.contactSuggestions = result
                    .filter(c => !selectedEmails.has(c.Email.toLowerCase()))
                    .map(c => ({
                        ...c,
                        initials: c.Name.substring(0, 2).toUpperCase()
                    }));
            })
            .catch(error => {
                console.error('Contact search error', error);
            })
            .finally(() => {
                this.isSearchingContacts = false;
            });
    }

    handleContactSelect(event) {
        const name = event.currentTarget.dataset.name;
        const email = event.currentTarget.dataset.email;

        this.addPill(this.activeSearchField, name, email);
        
        this.contactSearchTerm = '';
        this.showContactSuggestions = false;
        
        const inputs = this.template.querySelectorAll('.csr-pm-input-wrapper input');
        inputs.forEach(input => input.value = '');
    }

    handleRecipientKeydown(event) {
        if (event.key === 'Enter' || event.key === ',' || event.key === ';') {
            event.preventDefault();
            const term = event.target.value.trim();
            if (term && term.includes('@')) {
                this.addPill(this.activeSearchField, term, term);
                event.target.value = '';
                this.contactSearchTerm = '';
                this.showContactSuggestions = false;
            }
        }
    }

    addPill(field, name, email) {
        const pill = { name, email, isAutoFill: 'false' };
        if (field === 'to') {
            this._toRecipients = [...this._toRecipients, pill];
        } else if (field === 'cc') {
            this._ccRecipients = [...this._ccRecipients, pill];
        } else if (field === 'bcc') {
            this._bccRecipients = [...this._bccRecipients, pill];
        }
    }

    handleRemovePill(event) {
        const field = event.currentTarget.dataset.field;
        const index = parseInt(event.currentTarget.dataset.index, 10);
        
        if (field === 'to') {
            const arr = [...this._toRecipients];
            arr.splice(index, 1);
            this._toRecipients = arr;
        } else if (field === 'cc') {
            const arr = [...this._ccRecipients];
            arr.splice(index, 1);
            this._ccRecipients = arr;
        } else if (field === 'bcc') {
            const arr = [...this._bccRecipients];
            arr.splice(index, 1);
            this._bccRecipients = arr;
        }
    }
}