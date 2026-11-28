public inherited sharing class DocxParser {
    public static String extractText(Blob docxBlob) {
        if (docxBlob == null) return '';
        
        try {
            Zippex zip = new Zippex(docxBlob);
            Blob documentXmlBlob = zip.getFile('word/document.xml');
            
            if (documentXmlBlob == null) {
                return '';
            }
            
            String xmlString = documentXmlBlob.toString();
            return stripXmlTags(xmlString);
        } catch (Exception e) {
            System.debug('Error parsing DOCX: ' + e.getMessage());
            return 'Error parsing DOCX: ' + e.getMessage();
        }
    }
    
    private static String stripXmlTags(String xml) {
        if (String.isBlank(xml)) return '';
        // Replace paragraph starts with newline
        String withNewlines = xml.replaceAll('<w:p(\\s+[^>]*|)>', '\n');
        // Replace <w:br/> with newline
        withNewlines = withNewlines.replaceAll('<w:br\\s*/>', '\n');
        // Strip all other tags
        String stripped = withNewlines.replaceAll('<[^>]+>', '');
        // Unescape standard XML entities
        stripped = stripped.replace('&lt;', '<').replace('&gt;', '>').replace('&amp;', '&').replace('&quot;', '"').replace('&apos;', '\'');
        return stripped.trim();
    }
}