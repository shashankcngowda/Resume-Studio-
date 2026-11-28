import { LightningElement, api } from 'lwc';

/**
 * rspToolbar
 * ─────────────────────────────────────────────────────────────────────────────
 * Top action bar for Resume Studio Pro.
 * Pure presentation component — renders buttons and fires named events upward.
 * Does NOT handle any data, PDF generation, or API calls.
 *
 * Events dispatched on this component; the shell (rspLayout) listens on <c-rsp-toolbar>:
 *   rspuploadresume   — Upload Resume button clicked
 *   rsptoggleedit     — Edit / Back to Preview clicked
 *   rspdownload       — Download PDF clicked
 *   rspemail          — Email clicked
 *   rspattach         — Attach clicked
 *   rspsubmit         — Submit Candidate clicked
 *   rspclose          — Exit clicked
 * ─────────────────────────────────────────────────────────────────────────────
 */
export default class RspToolbar extends LightningElement {

    /** Active template display name shown in the badge */
    @api templateName = 'Classic Executive';

    /** List of button config maps from metadata */
    @api buttonConfigs = [];

    /** When true the Edit button shows "Back to Preview" variant and some buttons may be hidden */
    @api isEditing = false;

    // ── Compute dynamic buttons list ──────────────────────────────────────────
    get buttons() {
        if (!this.buttonConfigs) return [];
        return this.buttonConfigs
            .filter(b => {
                // Hide specific buttons when in edit mode
                if (this.isEditing && ['rspdownload', 'rspemail', 'rspattach', 'rspsubmit'].includes(b.event)) {
                    return false;
                }
                return true;
            })
            .map(b => {
                // Option A: Stateful Edit Button Logic
                if (b.event === 'rsptoggleedit' && this.isEditing) {
                    return {
                        ...b,
                        label: 'Back to Preview',
                        icon: 'utility:preview',
                        cssClass: 'rg-btn rg-btn--primary-solid'
                    };
                }
                return b;
            });
    }

    // ── Unified Event Dispatcher ──────────────────────────────────────────────
    handleDynamicClick(event) {
        const eventName = event.currentTarget.dataset.event;
        if (eventName) {
            this.dispatchEvent(new CustomEvent(eventName));
        }
    }
}