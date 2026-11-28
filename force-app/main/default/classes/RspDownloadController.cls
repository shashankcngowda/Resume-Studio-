/**
 * RspDownloadController
 * ─────────────────────────────────────────────────────────────────────────────
 * Apex controller for the rspDownload LWC.
 * Handles server-side PDF generation via the Resumepdfgenerator Visualforce page.
 *
 * Shared utilities (logo URL resolution, file persistence) are delegated to
 * RspStudioUtils to avoid duplication across RSP controllers.
 *
 * The original ResumeGeneratorController.saveResumeAsPDF is preserved untouched
 * for backward compatibility with existing Visualforce pages and quick actions.
 * ─────────────────────────────────────────────────────────────────────────────
 */
public with sharing class RspDownloadController {

    /**
     * saveResumeAsPDF
     * Generates a PDF from the Resumepdfgenerator Visualforce page for the
     * specified contact and template, saves it as a ContentVersion linked to the
     * Contact, and returns the resulting document metadata.
     *
     * Steps:
     *   1. Resolve an absolute logo URL (relative URLs fail in VF PDF context).
     *   2. Call pdfPage.getContentAsPDF() to render the Visualforce template.
     *   3. Persist the Blob via RspStudioUtils.savePdfBlobToRecord.
     *   4. Return { contentDocumentId, fileName }.
     *
     * @param  contactId     Id of the Contact record
     * @param  candidateName Candidate's display name (used for file name)
     * @param  templateId    Template identifier, e.g. 'tmpl1' … 'tmpl18'
     * @param  logoUrl       Raw logo URL from the LWC (may be relative or blank)
     * @return               Map<String,String> with 'contentDocumentId' + 'fileName'
     */
    @AuraEnabled
    public static Map<String, String> saveResumeAsPDF(
        Id     contactId,
        String candidateName,
        String templateId,
        String logoUrl,
        String hiddenFields
    ) {
        try {
            // Step 1 — Resolve absolute logo URL via shared utility
            String resolvedLogoUrl = RspStudioUtils.buildAbsoluteLogoUrl(logoUrl);

            // Step 2 — Construct visualforce page URL based on standard mappings
            String vfPageName = 'Resumepdfgenerator'; 
            if (String.isNotBlank(templateId)) {
                vfPageName = RspStudioUtils.getVfPageForTemplate(templateId);
            }

            PageReference pdfPage = new PageReference('/apex/' + vfPageName);
            pdfPage.getParameters().put('contactId', String.valueOf(contactId));
            pdfPage.getParameters().put('templateId', templateId);
            pdfPage.getParameters().put('logoUrl', resolvedLogoUrl);
            if (String.isNotBlank(hiddenFields)) {
                pdfPage.getParameters().put('hiddenFields', hiddenFields);
            }

            Blob pdfBlob;
            if (Test.isRunningTest()) {
                pdfBlob = Blob.valueOf('Mock PDF Content');
            } else {
                pdfBlob = pdfPage.getContentAsPDF();
            }

            // Step 3 — Save Blob to record via shared utility
            Map<String, String> result = RspStudioUtils.savePdfBlobToRecord(pdfBlob, candidateName, contactId);

            // Step 4 — Save the selected template ID to the Contact record so Candidate Submission can default to it
            try {
                if (String.isNotBlank(templateId)) {
                    String safeTemplateField = ResumeStudioConfig.getSafeField('Contact', 'Last_Resume_Template__c');
                    if (String.isNotBlank(safeTemplateField)) {
                        SObject c = Schema.getGlobalDescribe().get('Contact').newSObject(contactId);
                        c.put(safeTemplateField, templateId);
                        update as user c;
                    }
                }
            } catch (Exception ex) {
                System.debug('Failed to save Last_Resume_Template__c: ' + ex.getMessage());
            }

            return result;

        } catch (Exception e) {
            throw RspStudioUtils.toAuraException('PDF generation failed', e);
        }
    }
}