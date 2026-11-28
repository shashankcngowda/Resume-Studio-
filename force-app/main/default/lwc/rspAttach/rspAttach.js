import { LightningElement, api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

/**
 * rspAttach
 * ─────────────────────────────────────────────────────────────────────────────
 * Deprecated since 1.10.0. The Attach toolbar action saves the resume PDF on
 * the server through rspDownload.savePdf() (rspLayout.handleAttach), so the
 * former client-side html2pdf capture is no longer used or shipped.
 *
 * The component is kept only because components cannot be removed from a
 * released second-generation managed package. It renders nothing.
 * ─────────────────────────────────────────────────────────────────────────────
 */
export default class RspAttach extends LightningElement {

    @api recordId;
    @api candidateName = 'Candidate';

    /**
     * Kept for compatibility; client-side capture has been removed.
     * Use the Attach toolbar action, which generates the PDF on the server.
     */
    @api
    async triggerCapture() {
        this.dispatchEvent(new ShowToastEvent({
            title: 'Use Attach',
            message: 'Use the Attach button to save the resume PDF to the record.',
            variant: 'info'
        }));
    }
}
