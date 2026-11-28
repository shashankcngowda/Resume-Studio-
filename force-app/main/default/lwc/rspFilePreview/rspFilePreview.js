/**
 * Inline preview URLs for documents shown in Resume Studio's preview panels.
 *
 *   00P (classic Attachment)  -> /servlet/servlet.FileDownload
 *   068 (File version)        -> PDF rendition of that version, which displays inline
 *   anything else (069 ...)   -> standard File download
 *
 * @param {string} id        document id
 * @param {string} fragment  optional viewer fragment, e.g. '#view=FitH'
 * @returns {string} relative URL, or '' when no id is given
 */
export function inlinePreviewUrl(id, fragment = '') {
    if (!id) return '';
    const docId = String(id);
    const prefix = docId.substring(0, 3);
    if (prefix === '00P') {
        return `/servlet/servlet.FileDownload?file=${docId}${fragment}`;
    }
    if (prefix === '068') {
        return `/sfc/servlet.shepherd/version/renditionDownload?rendition=ORIGINAL_Pdf&versionId=${docId}${fragment}`;
    }
    return `/sfc/servlet.shepherd/document/download/${docId}${fragment}`;
}
