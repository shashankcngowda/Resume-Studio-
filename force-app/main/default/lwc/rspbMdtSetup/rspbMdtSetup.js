import { LightningElement } from 'lwc';
import setupDefaultMDT from '@salesforce/apex/RspbMdtInitializationController.setupDefaultMDT';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

export default class RspbMdtSetup extends LightningElement {
    isLoading = false;

    handleSetupMdt() {
        this.isLoading = true;
        setupDefaultMDT()
            .then(result => {
                this.dispatchEvent(
                    new ShowToastEvent({
                        title: 'Success',
                        message: 'MDT Deployment queued successfully. Job ID: ' + result,
                        variant: 'success'
                    })
                );
            })
            .catch(error => {
                let errorMessage = 'Unknown error';
                if (error && error.body && error.body.message) {
                    errorMessage = error.body.message;
                }
                this.dispatchEvent(
                    new ShowToastEvent({
                        title: 'Error',
                        message: errorMessage,
                        variant: 'error'
                    })
                );
            })
            .finally(() => {
                this.isLoading = false;
            });
    }
}