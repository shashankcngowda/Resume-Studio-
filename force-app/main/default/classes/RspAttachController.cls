/**
 * RspAttachController
 * ─────────────────────────────────────────────────────────────────────────────
 * Apex controller for the rspAttach LWC.
 * Handles client-rendered PDF attachment:
 *   · The LWC captures the live preview as a Base64 string via html2pdf.js
 *   · This controller decodes that Base64, creates a ContentVersion, and
 *     links it to the Contact record.
 *
 * File persistence is delegated to RspStudioUtils.savePdfBlobToRecord to keep
 * this controller focused and avoid duplicating insert / link logic.
 * ─────────────────────────────────────────────────────────────────────────────
 */
public with sharing class RspAttachController {

    /**
     * attachPDFBase64
     * Decodes a client-rendered Base64 PDF string and saves it as a
     * ContentVersion attached to the specified Contact record.
     *
     * Use case:
     *   The rspAttach LWC uses html2pdf.js to capture the live preview canvas
     *   as a high-fidelity PDF Base64 string, then calls this method to persist
     *   the result — producing a pixel-perfect attachment without server-side
     *   Visualforce rendering.
     *
     * @param  contactId     Id of the Contact to attach the PDF to
     * @param  candidateName Candidate's display name (used for file name)
     * @param  base64Data    Raw Base64-encoded PDF string from html2pdf.js
     * @return               Map<String,String> with 'contentDocumentId' + 'fileName'
     */
    @AuraEnabled
    public static Map<String, String> attachPDFBase64(
        Id     contactId,
        String candidateName,
        String base64Data
    ) {
        try {
            if (String.isBlank(base64Data)) {
                throw new AuraHandledException('No PDF data received. Please try again.');
            }

            Blob pdfBlob = EncodingUtil.base64Decode(base64Data);

            // Delegate file name building + ContentVersion/CDL insertion
            return RspStudioUtils.savePdfBlobToRecord(pdfBlob, candidateName, contactId);

        } catch (Exception e) {
            throw RspStudioUtils.toAuraException('PDF Attach error', e);
        }
    }
}