import { LightningElement, api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import saveResumeAsPDF from '@salesforce/apex/RspDownloadController.saveResumeAsPDF';

export default class RspDownload extends LightningElement {

    @api recordId;
    @api selectedTemplateId = 'tmpl1';
    @api selectedVfPage     = 'Resumepdfgenerator';
    @api logoUrl      = '';
    @api candidateName = 'Candidate';
    @api resumeData   = {};
    @api hiddenFields = '';

    _isLoading = false;

    @api
    async triggerDownload() {
        if (!this.recordId) {
            this._showToast('No Record', 'Please open Resume Studio from a Contact record.', 'error');
            return;
        }
        try {
            this._isLoading = true;

            const origin    = window.location.origin;
            const logoParam = this.logoUrl
                ? (this.logoUrl.startsWith('http') ? this.logoUrl : origin + this.logoUrl)
                : '';

            const previewUrl = `/apex/${this.selectedVfPage || 'Resumepdfgenerator'}`
                + '?contactId='   + encodeURIComponent(this.recordId)
                + '&templateId='  + encodeURIComponent(this.selectedTemplateId || 'tmpl1')
                + '&logoUrl='     + encodeURIComponent(logoParam)
                + '&hiddenFields='+ encodeURIComponent(this.hiddenFields || '')
                + '&renderAs=pdf'
                + '&ts='          + Date.now();

            window.open(previewUrl, '_blank');
            this._showToast('Success', 'PDF preview opened in new tab.', 'success');

            this.dispatchEvent(new CustomEvent('rspdownloadcomplete', {
                detail: {}
            }));
        } catch (e) {
            this._showToast('Download Failed', this._getErrorMessage(e), 'error');
        } finally {
            this._isLoading = false;
        }
    }

    @api
    async savePdf() {
        if (!this.recordId) throw new Error('No Contact record ID.');

        const origin    = window.location.origin;
        const logoParam = this.logoUrl
            ? (this.logoUrl.startsWith('http') ? this.logoUrl : origin + this.logoUrl)
            : '';

        const res = await saveResumeAsPDF({
            contactId    : this.recordId,
            candidateName: this.candidateName || 'Candidate',
            templateId   : this.selectedTemplateId || 'tmpl1',
            logoUrl      : logoParam,
            hiddenFields : this.hiddenFields || ''
        });

        if (!res?.contentDocumentId) throw new Error('saveResumeAsPDF returned no document ID.');

        this.dispatchEvent(new CustomEvent('rspdownloadcomplete', {
            detail: { contentDocumentId: res.contentDocumentId, fileName: res.fileName }
        }));
        return res;
    }
    _showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    _getErrorMessage(err) {
        if (!err)              return 'Unknown error.';
        if (err.body?.message) return err.body.message;
        if (err.message)       return err.message;
        return JSON.stringify(err);
    }
}