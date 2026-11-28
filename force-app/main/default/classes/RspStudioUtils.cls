/**
 * RspStudioUtils
 * ─────────────────────────────────────────────────────────────────────────────
 * Shared utility methods for the Resume Studio Pro (RSP) component suite.
 * Centralizes common operations:
 *   · Absolute logo URL resolution (needed for server-side VF PDF rendering)
 *   · PDF Blob → ContentVersion + ContentDocumentLink insertion
 *   · Safe file-name sanitization
 *
 * All other RSP controllers (RspLayoutController, RspDownloadController,
 * RspEmailController, RspAttachController) delegate shared logic here.
 * ─────────────────────────────────────────────────────────────────────────────
 */
public with sharing class RspStudioUtils {

    // ── Constants ────────────────────────────────────────────────────────────
    /** Fully-qualified API name of Candidate_Submission__c (namespaced in subscriber orgs). */
    private static final String SUBMISSION_TYPE = Schema.SObjectType.Candidate_Submission__c.getName();

    // ─────────────────────────────────────────────────────────────────────────
    // Field-level security helpers
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * readableFields
     * Keeps only the entries of a logical-name -> actual-field map whose actual field exists on objName
     * and is readable by the running user. Callers use it so USER_MODE queries on org-configured objects
     * skip fields the user cannot read (shown as blank) instead of failing the whole page.
     */
    public static Map<String, String> readableFields(String objName, Map<String, String> fieldMap) {
        Map<String, String> out = new Map<String, String>();
        if (String.isBlank(objName) || fieldMap == null) return out;
        Schema.SObjectType t = ResumeStudioConfig.getGlobalDescribeCached().get(objName);
        if (t == null) return out;
        Map<String, Schema.SObjectField> fields = t.getDescribe().fields.getMap();
        for (String key : fieldMap.keySet()) {
            String actual = fieldMap.get(key);
            if (String.isBlank(actual)) continue;
            String lower = actual.toLowerCase();
            Schema.SObjectField f = fields.get(lower);
            if (f == null && !lower.startsWith('rspb__')) f = fields.get('rspb__' + lower);
            if (f != null && f.getDescribe().isAccessible()) out.put(key, f.getDescribe().getLocalName());
        }
        return out;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Logo URL Resolution
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * buildAbsoluteLogoUrl
     * Resolves a potentially relative logo URL into a fully-qualified absolute
     * URL so it can be rendered inside Visualforce PDF context (which cannot
     * resolve relative URLs).
     *
     * Priority:
     *   1. If logoUrl is already absolute (starts with http), return as-is.
     *   2. If logoUrl is relative, prepend org domain.
     *   3. If logoUrl is blank, return empty string (template renders without a logo).
     *
     * @param  logoUrl   Raw URL string from the LWC (may be relative or blank)
     * @return           Fully-qualified absolute URL, or empty string on failure
     */
    public static String buildAbsoluteLogoUrl(String logoUrl) {
        String orgBase = System.URL.getOrgDomainUrl().toExternalForm();

        if (String.isNotBlank(logoUrl)) {
            if (logoUrl.startsWith('http')) {
                return logoUrl;
            }
            return orgBase + logoUrl;
        }

        // No built-in default logo: templates render without a logo unless one is configured
        return '';
    }

    // ─────────────────────────────────────────────────────────────────────────
    // PDF File Persistence
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * savePdfBlobToRecord
     * Inserts a ContentVersion from the given PDF Blob, links it to a Contact
     * via ContentDocumentLink, and returns the resulting document metadata.
     *
     * @param  pdfBlob       Raw PDF blob (from VF getContentAsPDF or Base64 decode)
     * @param  candidateName Candidate's display name used to build the file name
     * @param  contactId     Salesforce Id of the Contact to link the file to
     * @return               Map with keys: 'contentDocumentId', 'fileName'
     */
    public static Map<String, String> savePdfBlobToRecord(
        Blob   pdfBlob,
        String candidateName,
        Id     contactId
    ) {
        // --- CLEANUP ORPHANED DRAFT RESUMES ---
        // Find all ContentDocuments on this Contact that start with "Resume_"
        List<ContentDocumentLink> contactLinks = [
            SELECT Id, ContentDocumentId 
            FROM ContentDocumentLink 
            WHERE LinkedEntityId = :contactId
            WITH USER_MODE
        ];
        
        Set<Id> docIds = new Set<Id>();
        for (ContentDocumentLink cdl : contactLinks) {
            docIds.add(cdl.ContentDocumentId);
        }

        if (!docIds.isEmpty()) {
            List<ContentDocument> oldResumes = [
                SELECT Id, Title 
                FROM ContentDocument 
                WHERE Id IN :docIds AND (Title LIKE 'Resume_%' OR Title LIKE 'RSPB_Resume_%')
                WITH USER_MODE
            ];
            
            if (!oldResumes.isEmpty()) {
                Set<Id> oldResumeIds = new Set<Id>();
                for(ContentDocument cd : oldResumes) {
                    oldResumeIds.add(cd.Id);
                }
                
                // Find all places these resumes are linked to
                List<ContentDocumentLink> allLinks = [
                    SELECT Id, ContentDocumentId, LinkedEntity.Type 
                    FROM ContentDocumentLink 
                    WHERE ContentDocumentId IN :oldResumeIds
                    WITH USER_MODE
                ];
                
                // Filter out any resumes that are linked to a Candidate_Submission__c
                Set<Id> safeToKeep = new Set<Id>();
                for(ContentDocumentLink cdl : allLinks) {
                    if (cdl.LinkedEntity != null && (cdl.LinkedEntity.Type == SUBMISSION_TYPE || cdl.LinkedEntity.Type == 'Candidate_Submission__c')) {
                        safeToKeep.add(cdl.ContentDocumentId);
                    }
                }
                
                List<ContentDocument> docsToDelete = new List<ContentDocument>();
                List<ContentDocumentLink> linksToRemove = new List<ContentDocumentLink>();
                for(ContentDocument cd : oldResumes) {
                    if (!safeToKeep.contains(cd.Id)) {
                        docsToDelete.add(cd);
                        for (ContentDocumentLink cdl : contactLinks) {
                            if (cdl.ContentDocumentId == cd.Id) {
                                linksToRemove.add(cdl);
                            }
                        }
                    }
                }
                
                // Files the user cannot delete (sharing) are skipped: log and continue
                if (!linksToRemove.isEmpty()) {
                    try {
                        delete as user linksToRemove;
                    } catch (Exception e) {
                        System.debug('Failed to delete old resume links: ' + e.getMessage());
                    }
                }
                if (!docsToDelete.isEmpty()) {
                    try {
                        delete as user docsToDelete;
                    } catch (Exception e) {
                        System.debug('Failed to delete old resumes: ' + e.getMessage());
                    }
                }
            }
        }
        // ---------------------------------------

        String fileName = buildFileName(candidateName);

        ContentVersion cv = new ContentVersion();
        cv.Title          = fileName;
        cv.PathOnClient   = fileName + '.pdf';
        cv.VersionData    = pdfBlob;
        cv.IsMajorVersion = true;
        insert as user cv;

        ContentVersion insertedCv = [
            SELECT ContentDocumentId 
            FROM ContentVersion 
            WHERE Id = :cv.Id
            WITH USER_MODE
            LIMIT 1
        ];

        ContentDocumentLink cdl = new ContentDocumentLink();
        cdl.ContentDocumentId   = insertedCv.ContentDocumentId;
        cdl.LinkedEntityId      = contactId;
        cdl.ShareType           = 'V';
        cdl.Visibility          = 'AllUsers';
        insert as user cdl;

        Map<String, String> result = new Map<String, String>();
        result.put('contentDocumentId', insertedCv.ContentDocumentId);
        result.put('fileName', fileName + '.pdf');
        return result;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // File Name Helpers
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * buildFileName
     * Generates a timestamped, filesystem-safe PDF file name.
     *
     * @param  candidateName  Raw candidate name (may contain special chars)
     * @return                e.g. "Resume_John_Smith_20260421_112233.pdf"
     */
    public static String buildFileName(String candidateName) {
        String safeName = sanitizeName(candidateName);
        return 'RSPB_Resume_' + safeName + '_' + DateTime.now().format('yyyyMMdd_HHmmss') + '.pdf';
    }

    /**
     * sanitizeName
     * Strips characters that are unsafe for file names and replaces spaces
     * with underscores.
     *
     * @param  rawName   Input string
     * @return           Sanitized string, defaults to 'Candidate' if blank
     */
    public static String sanitizeName(String rawName) {
        if (String.isBlank(rawName)) return 'Candidate';
        return rawName.replaceAll('[^a-zA-Z0-9 _-]', '').replaceAll(' ', '_');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Error Helpers
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * toAuraException
     * Wraps any Exception as an AuraHandledException with a consistent prefix,
     * so LWC catch blocks receive structured error messages.
     *
     * @param  prefix   Short context label, e.g. 'PDF error', 'Email error'
     * @param  e        The caught exception
     * @return          AuraHandledException ready to throw
     */
    public static AuraHandledException toAuraException(String prefix, Exception e) {
        System.debug('[RspStudioUtils] ' + prefix + ': ' + e.getMessage());
        return new AuraHandledException(prefix + ': ' + e.getMessage());
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Template to VF Page Routing
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * getVfPageForTemplate
     * Maps the LWC templateId to the specific Visualforce page name.
     * Ensures downloaded/attached PDFs use the correct structural variant.
     */
    public static String getVfPageForTemplate(String templateId) {
        // First check custom metadata so clients can configure entirely new templates dynamically
        if (String.isNotBlank(templateId)) {
            try {
                List<RSP_Template__mdt> tmpls = [
                    SELECT VF_Page_Name__c 
                    FROM RSP_Template__mdt 
                    WHERE Template_ID__c = :templateId
                    WITH USER_MODE
                    LIMIT 1
                ];
                if (!tmpls.isEmpty() && String.isNotBlank(tmpls[0].VF_Page_Name__c)) {
                    return tmpls[0].VF_Page_Name__c;
                }
            } catch (Exception e) {
                System.debug('[RspStudioUtils] Error fetching template VF page dynamically: ' + e.getMessage());
            }
        }

        // Fallback when no template record is configured: all packaged layouts live on Resumepdfgenerator
        return 'Resumepdfgenerator';
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Output encoding / input validation (XSS protection)
    // ─────────────────────────────────────────────────────────────────────────

    /** Formatting tags allowed through sanitizeHtml (always emitted WITHOUT attributes). */
    private static final Set<String> SAFE_TAGS = new Set<String>{
        'b', 'strong', 'i', 'em', 'u', 'br', 'p', 'ul', 'ol', 'li', 'div', 'span'
    };
    private static final Pattern ESCAPED_TAG = Pattern.compile(
        '(?is)&lt;(/?)([a-z][a-z0-9]*)(\\s(?:(?!&gt;).)*?)?(/?)&gt;');

    // ── Rich text as structured, plain-text blocks ─────────────────────────────
    // Lets Visualforce show bold / italic / underline and lists while every piece
    // of text is still rendered with normal escaping (no escape="false").

    /** One run of text and the CSS class for its formatting (rt-n, or rt-b / rt-i / rt-u combined). */
    public with sharing class RichTextSegment {
        public String text { get; private set; }
        public String cls  { get; private set; }
        public RichTextSegment(String text, String cls) {
            this.text = text;
            this.cls  = cls;
        }
    }

    /** A paragraph (rt-p) or list item (rt-li) made of formatted text segments. */
    public with sharing class RichTextBlock {
        public String cls { get; private set; }
        public List<RichTextSegment> segments { get; private set; }
        public RichTextBlock(String cls) {
            this.cls      = cls;
            this.segments = new List<RichTextSegment>();
        }
    }

    private static final Pattern RICH_TOKEN = Pattern.compile('(?s)<!--.*?-->|<\\s*(/?)\\s*([a-zA-Z][a-zA-Z0-9]*)[^>]*>');
    private static final Set<String> RICH_BLOCK_TAGS = new Set<String>{
        'p', 'div', 'br', 'ul', 'ol', 'li', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'tr', 'table'
    };
    private static final Set<String> RICH_SKIP_TAGS = new Set<String>{ 'script', 'style', 'iframe', 'object', 'svg' };

    /**
     * Converts rich text into paragraphs / list items of plain-text segments.
     * Tags only switch formatting state or start a new block; no markup is ever
     * passed through, and the content of script/style/iframe/object/svg is dropped.
     */
    public static List<RichTextBlock> richTextBlocks(String html) {
        RichTextParser parser = new RichTextParser();
        if (String.isBlank(html)) {
            return parser.blocks;
        }
        Matcher m = RICH_TOKEN.matcher(html);
        Integer last = 0;
        while (m.find()) {
            parser.addText(html.substring(last, m.start()));
            last = m.end();
            if (m.group(2) != null) {
                parser.addTag(m.group(1) == '/', m.group(2).toLowerCase());
            }
        }
        parser.addText(html.substring(last));
        parser.flush('rt-p');
        return parser.blocks;
    }

    private with sharing class RichTextParser {
        List<RichTextBlock> blocks = new List<RichTextBlock>();
        RichTextBlock current = new RichTextBlock('rt-p');
        Integer bold = 0;
        Integer italic = 0;
        Integer underline = 0;
        Integer skip = 0;
        List<Boolean> listOrdered = new List<Boolean>();
        List<Integer> listCounters = new List<Integer>();

        void addText(String raw) {
            if (skip > 0 || String.isEmpty(raw)) {
                return;
            }
            String text = raw.unescapeHtml4().replaceAll('\\s+', ' ');
            if (current.segments.isEmpty()) {
                text = text.replaceFirst('^\\s+', '');
            }
            if (String.isEmpty(text)) {
                return;
            }
            List<String> classes = new List<String>();
            if (bold > 0) classes.add('rt-b');
            if (italic > 0) classes.add('rt-i');
            if (underline > 0) classes.add('rt-u');
            current.segments.add(new RichTextSegment(text, classes.isEmpty() ? 'rt-n' : String.join(classes, ' ')));
        }

        void addTag(Boolean closing, String tag) {
            Integer delta = closing ? -1 : 1;
            if (RICH_SKIP_TAGS.contains(tag)) {
                skip = Math.max(0, skip + delta);
            } else if (tag == 'b' || tag == 'strong') {
                bold = Math.max(0, bold + delta);
            } else if (tag == 'i' || tag == 'em') {
                italic = Math.max(0, italic + delta);
            } else if (tag == 'u') {
                underline = Math.max(0, underline + delta);
            } else if (RICH_BLOCK_TAGS.contains(tag)) {
                blockTag(closing, tag);
            }
        }

        void blockTag(Boolean closing, String tag) {
            flush('rt-p');
            if (tag == 'ul' || tag == 'ol') {
                if (!closing) {
                    listOrdered.add(tag == 'ol');
                    listCounters.add(0);
                } else if (!listOrdered.isEmpty()) {
                    listOrdered.remove(listOrdered.size() - 1);
                    listCounters.remove(listCounters.size() - 1);
                }
            } else if (tag == 'li' && !closing) {
                current = new RichTextBlock('rt-li');
                String marker = '• ';
                if (!listOrdered.isEmpty() && listOrdered[listOrdered.size() - 1]) {
                    Integer n = listCounters[listCounters.size() - 1] + 1;
                    listCounters[listCounters.size() - 1] = n;
                    marker = n + '. ';
                }
                current.segments.add(new RichTextSegment(marker, 'rt-n'));
            }
        }

        void flush(String nextCls) {
            Boolean onlyMarker = current.cls == 'rt-li' && current.segments.size() == 1;
            if (!current.segments.isEmpty() && !onlyMarker) {
                blocks.add(current);
            }
            current = new RichTextBlock(nextCls);
        }
    }

    /**
     * Makes rich text safe to render with escape="false".
     * Everything is HTML-escaped first; then only the SAFE_TAGS are turned back into real tags,
     * with every attribute dropped. Scripts, event handlers, styles, links and images can never
     * survive - they stay visible as escaped text.
     */
    public static String sanitizeHtml(String html) {
        if (String.isBlank(html)) return '';
        String escaped = html.unescapeHtml4().escapeHtml4();
        Matcher m = ESCAPED_TAG.matcher(escaped);
        List<String> out = new List<String>();
        Integer last = 0;
        while (m.find()) {
            String tag = m.group(2).toLowerCase();
            if (!SAFE_TAGS.contains(tag)) continue;
            out.add(escaped.substring(last, m.start()));
            out.add(tag == 'br' ? '<br/>' : '<' + m.group(1) + tag + '>');
            last = m.end();
        }
        out.add(escaped.substring(last));
        return String.join(out, '');
    }

    /** Returns the value as a Salesforce Id, or null when it is not a valid Id (never throws). */
    public static Id toIdOrNull(String value) {
        if (String.isBlank(value)) return null;
        try {
            return Id.valueOf(value.trim());
        } catch (Exception e) {
            return null;
        }
    }

    /** Valid Ids from a comma-separated parameter; anything else is dropped. */
    public static List<Id> toIdList(String csv) {
        List<Id> ids = new List<Id>();
        if (String.isBlank(csv)) return ids;
        for (String part : csv.split(',')) {
            Id i = toIdOrNull(part);
            if (i != null) ids.add(i);
        }
        return ids;
    }

    /** Allows only https:// URLs and same-org relative paths ("/..."); anything else becomes ''. */
    public static String safeUrl(String url) {
        if (String.isBlank(url)) return '';
        String u = url.trim();
        if (u.startsWith('/') && !u.startsWith('//')) return u;
        if (u.toLowerCase().startsWith('https://')) return u;
        return '';
    }

    /** Template ids are short tokens such as "tmpl8"; anything else falls back to the default. */
    public static String safeToken(String value, String fallback) {
        if (String.isNotBlank(value) && Pattern.matches('[A-Za-z0-9_-]{1,40}', value)) return value;
        return fallback;
    }

    private static final String EMAIL_REGEX = '[A-Za-z0-9._%+\'\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}';

    /**
     * Splits a comma/semicolon separated recipient string and returns only well-formed addresses.
     * Throws when any entry is not a valid email address, so user input never reaches
     * Messaging.sendEmail or EmailMessage unchecked.
     */
    public static List<String> parseEmailList(String raw) {
        List<String> out = new List<String>();
        if (String.isBlank(raw)) return out;
        for (String part : raw.split('[,;]')) {
            String e = part.trim();
            if (String.isBlank(e)) continue;
            if (e.length() > 254 || !Pattern.matches(EMAIL_REGEX, e)) {
                throw new AuraHandledException('Invalid email address: ' + e.escapeHtml4());
            }
            out.add(e);
        }
        return out;
    }

    /** Re-joins validated addresses for storage on EmailMessage address fields. */
    public static String joinEmailList(List<String> emails) {
        return (emails == null || emails.isEmpty()) ? null : String.join(emails, '; ');
    }

    /**
     * Validates a comma/semicolon separated recipient string (throws on any invalid
     * entry, like parseEmailList) and returns it in the canonical "a@x.com; b@y.com"
     * form used on EmailMessage address fields, or null when it has no addresses.
     */
    public static String normalizeEmailList(String raw) {
        if (parseEmailList(raw).isEmpty()) {
            return null;
        }
        return raw.trim()
            .replaceAll('[\\s,;]*[,;][\\s,;]*', '; ')
            .replaceAll('^;\\s*|;\\s*$', '')
            .trim();
    }
}
