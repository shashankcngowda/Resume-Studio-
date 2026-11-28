import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import sendResumeEmail         from '@salesforce/apex/RspEmailController.sendResumeEmail';
import getEmailTemplatePreview from '@salesforce/apex/RspEmailController.getEmailTemplatePreview';
import searchContacts          from '@salesforce/apex/RspEmailController.searchContacts';

/**
 * rspEmail
 * ─────────────────────────────────────────────────────────────────────────────
 * Email compose modal for Resume Studio Pro.
 * Self-contained: manages its own modal state, contact typeahead, rich-text
 * body, and send logic. The shell wires up the recordId and provides a
 * contentDocumentId (pre-generated PDF) before calling open().
 *
 * Events dispatched:
 *   rspemailsent — (no detail) — email sent successfully
 * ─────────────────────────────────────────────────────────────────────────────
 */
export default class RspEmail extends LightningElement {

    @api recordId;
    @api candidateName = 'Candidate';

    // ── Modal state ───────────────────────────────────────────────────────────
    @track showEmailForm = false;
    @track isLoading     = false;
    @track errorMessage  = '';

    // ── Email form data ───────────────────────────────────────────────────────
    @track emailData = { to: '', subject: '', body: '' };

    // ── Contact typeahead ─────────────────────────────────────────────────────
    @track recipientSearchTerm    = '';
    @track contactSuggestions     = [];
    @track showContactSuggestions = false;
    @track isSearchingContacts    = false;
    @track selectedContacts       = [];
    @track currentStep            = 1;
    _highlightedIdx               = -1;
    _searchDebounceTimer          = null;

    // Stored before opening — passed by shell after PDF is generated
    _contentDocumentId = '';

    // ── Public API ────────────────────────────────────────────────────────────

    /**
     * @api open
     * Opens the email modal. Shell must pass contentDocumentId of the
     * already-generated PDF to attach.
     * @param {string} contentDocumentId
     */
    @api
    async open(contentDocumentId) {
        this._contentDocumentId    = contentDocumentId || '';
        this.recipientSearchTerm   = '';
        this.selectedContacts      = [];
        this.contactSuggestions    = [];
        this.showContactSuggestions = false;
        this._highlightedIdx       = -1;
        this.errorMessage          = '';
        this.showEmailForm         = true;
        this.currentStep           = 1;

        // Pre-load email template
        if (this.recordId) {
            try {
                this.isLoading = true;
                const preview = await getEmailTemplatePreview({
                    contactId    : this.recordId,
                    developerName: 'Resume_Studio_Email'
                });
                if (preview) {
                    this.emailData = {
                        ...this.emailData,
                        subject: preview.subject  || this.emailData.subject,
                        body   : preview.htmlBody || this.emailData.body
                    };
                }
            } catch (e) {
                console.error('[rspEmail] Template preview error:', e);
            } finally {
                this.isLoading = false;
            }
        }
    }

    closeEmailModal() {
        this.showEmailForm = false;
        this.errorMessage  = '';
    }

    // ── Getters ─────────────────────────────────────────────────────────────
    get hasContactSuggestions() {
        return this.contactSuggestions && this.contactSuggestions.length > 0;
    }
    
    get hasSelectedContacts() {
        return this.selectedContacts.length > 0;
    }

    get isStep1() {
        return this.currentStep === 1;
    }

    get isStep2() {
        return this.currentStep === 2;
    }
    
    get canProceedToStep2() {
        return this.selectedContacts.length > 0 || (this.recipientSearchTerm && this.recipientSearchTerm.includes('@'));
    }

    get isNextDisabled() {
        return !this.canProceedToStep2;
    }

    // ── Typeahead handlers ────────────────────────────────────────────────────
    handleRecipientSearch(event) {
        const val = event.target.value || '';
        this.recipientSearchTerm = val;
        if (!val.trim()) {
            this.contactSuggestions  = [];
            this.showContactSuggestions = false;
            return;
        }
        clearTimeout(this._searchDebounceTimer);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._searchDebounceTimer = setTimeout(() => { this._runContactSearch(val); }, 300);
    }

    handleRecipientFocus() {
        if (this.recipientSearchTerm && this.recipientSearchTerm.trim().length > 0) {
            this._runContactSearch(this.recipientSearchTerm);
        }
    }

    async _runContactSearch(term) {
        if (!term || term.trim().length < 1) { this.showContactSuggestions = false; return; }
        try {
            this.isSearchingContacts    = true;
            this.showContactSuggestions = true;
            const results = await searchContacts({ searchTerm: term.trim() });
            this.contactSuggestions = (results || []).map((c, idx) => {
                const parts    = (c.Name || '').split(' ');
                const initials = ((parts[0]||'').charAt(0) + (parts[parts.length-1]||'').charAt(0)).toUpperCase();
                return { ...c, initials, itemClass: this._itemClass(idx) };
            });
        } catch (e) {
            console.error('[rspEmail] Contact search error:', e);
            this.contactSuggestions = [];
        } finally {
            this.isSearchingContacts = false;
        }
    }

    _itemClass(idx) {
        return idx === this._highlightedIdx ? 'rg-contact-item rg-contact-item--active' : 'rg-contact-item';
    }

    _refreshItemClasses() {
        this.contactSuggestions = this.contactSuggestions.map((c, idx) => ({ ...c, itemClass: this._itemClass(idx) }));
    }

    handleContactSelect(event) {
        event.preventDefault();
        const id    = event.currentTarget.dataset.id;
        const name  = event.currentTarget.dataset.name  || '';
        const email = event.currentTarget.dataset.email || '';
        if (!email) {
            this.dispatchEvent(new ShowToastEvent({ title: 'No Email', message: `${name} has no email address.`, variant: 'warning' }));
            return;
        }
        
        // Don't add duplicates
        if (!this.selectedContacts.some(c => c.Id === id)) {
            this.selectedContacts = [...this.selectedContacts, { Id: id, Name: name, Email: email }];
        }
        
        this.recipientSearchTerm    = '';
        this.showContactSuggestions = false;
        this.contactSuggestions     = [];
        this._highlightedIdx        = -1;
    }

    handleSuggestionHover(event) {
        const email = event.currentTarget.dataset.email;
        const idx   = this.contactSuggestions.findIndex(c => c.Email === email);
        this._highlightedIdx = idx;
        this._refreshItemClasses();
    }

    handleRecipientBlur() {
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(() => { this.showContactSuggestions = false; }, 200);
    }

    handleRecipientKeydown(event) {
        if (!this.showContactSuggestions) return;
        const len = this.contactSuggestions.length;
        if (event.key === 'ArrowDown') {
            event.preventDefault();
            this._highlightedIdx = Math.min(this._highlightedIdx + 1, len - 1);
            this._refreshItemClasses();
        } else if (event.key === 'ArrowUp') {
            event.preventDefault();
            this._highlightedIdx = Math.max(this._highlightedIdx - 1, 0);
            this._refreshItemClasses();
        } else if (event.key === 'Enter') {
            event.preventDefault();
            if (this._highlightedIdx >= 0 && this._highlightedIdx < len) {
                const c = this.contactSuggestions[this._highlightedIdx];
                if (c && c.Email) {
                    if (!this.selectedContacts.some(sc => sc.Id === c.Id)) {
                        this.selectedContacts = [...this.selectedContacts, { Id: c.Id, Name: c.Name, Email: c.Email }];
                    }
                    this.recipientSearchTerm    = '';
                    this.showContactSuggestions = false;
                    this.contactSuggestions     = [];
                    this._highlightedIdx        = -1;
                }
            }
        } else if (event.key === 'Escape') {
            this.showContactSuggestions = false;
            this._highlightedIdx = -1;
        }
    }

    removeSelectedContact(event) {
        const idToRemove = event.currentTarget.dataset.id;
        this.selectedContacts = this.selectedContacts.filter(c => c.Id !== idToRemove);
    }
    
    // ── Multi-Step Flow ───────────────────────────────────────────────────────
    handleNext() {
        if (!this.canProceedToStep2) return;
        
        // If they typed an email address manually but didn't select from dropdown
        if (this.recipientSearchTerm && this.recipientSearchTerm.includes('@')) {
            const tempId = Date.now().toString();
            this.selectedContacts = [...this.selectedContacts, { Id: tempId, Name: this.recipientSearchTerm, Email: this.recipientSearchTerm }];
            this.recipientSearchTerm = '';
        }
        
        this.currentStep = 2;
    }
    
    handleBack() {
        this.currentStep = 1;
    }

    // ── Form input handlers ───────────────────────────────────────────────────
    handleEmailFieldChange(event) {
        const field = event.currentTarget.dataset.field;
        this.emailData = { ...this.emailData, [field]: event.target.value || '' };
    }

    handleRichTextChange(event) {
        this.emailData = { ...this.emailData, body: event.target.value };
    }

    // ── Send ─────────────────────────────────────────────────────────────────
    async handleSendEmail() {
        this.errorMessage = '';
        
        const emails = this.selectedContacts.map(c => c.Email).join(',');
        
        if (!emails) { this.errorMessage = 'Recipient Email is required.'; return; }
        if (!this._contentDocumentId) { this.errorMessage = 'No PDF attached. Please try again.'; return; }

        try {
            this.isLoading = true;
            await sendResumeEmail({
                contactId        : this.recordId,
                toAddress        : emails,
                subject          : this.emailData.subject || `Resume – ${this.candidateName}`,
                body             : this.emailData.body   || '',
                contentDocumentId: this._contentDocumentId
            });
            this.showEmailForm = false;
            this.dispatchEvent(new ShowToastEvent({ title: 'Success!', message: 'Resume email is being sent.', variant: 'success' }));
            this.dispatchEvent(new CustomEvent('rspemailsent'));
        } catch (error) {
            this.errorMessage = (error.body && error.body.message) ? error.body.message : (error.message || 'Sending Failed.');
        } finally {
            this.isLoading = false;
        }
    }
}