/**
 * RspAttachmentService
 * ─────────────────────────────────────────────────────────────────────────────
 * Deprecated since 1.8.0. Resume Studio no longer writes classic Attachments:
 * files are saved as Salesforce Files by RspFileService.
 *
 * The class is kept only because components cannot be removed from a released
 * second-generation managed package. It performs no data access.
 * ─────────────────────────────────────────────────────────────────────────────
 */
public with sharing class RspAttachmentService {

    /** Always true: use RspFileService instead. */
    public static Boolean isDeprecated() {
        return true;
    }
}
