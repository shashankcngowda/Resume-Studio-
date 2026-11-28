import { LightningElement, api, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import getNamespacePrefix from '@salesforce/apex/HomeResumeParserController.getNamespacePrefix';

export default class ResumeParserBtn extends NavigationMixin(LightningElement) {
    @api recordId;
    namespace = '';

    @wire(getNamespacePrefix)
    wiredNamespace({ error, data }) {
        if (data !== undefined) {
            this.namespace = data;
        }
    }

    handleEvaluateClick() {
        const apiName = this.namespace + 'Resume_Parser';
        this[NavigationMixin.GenerateUrl]({
            type: 'standard__navItemPage',
            attributes: {
                apiName: apiName
            }
        }).then(url => {
            // Append the recordId as a query param so the parser knows the account context
            const fullUrl = this.recordId ? `${url}?c__recordId=${this.recordId}` : url;
            window.open(fullUrl, '_blank');
        }).catch(() => {
            // Fallback: open the app page directly
            const fallback = this.recordId
                ? `/lightning/n/${apiName}?c__recordId=${this.recordId}`
                : `/lightning/n/${apiName}`;
            window.open(fallback, '_blank');
        });
    }
}