/**
 * ResumeParserController
 * ─────────────────────────────────────────────────────────────────────────────
 * Handles all resume parsing operations for Resume Studio Pro.
 *
 * Parsing uses the standard rule-based parser (RuleBasedResumeParser) entirely
 * inside Salesforce: no AI provider, no API keys, no external callouts.
 */
public with sharing class ResumeParserController {

    // ─── 1. Get files linked to a Contact ─────────────────────────────────────

    @AuraEnabled(cacheable=true)
    public static List<Map<String, Object>> getContactFiles(Id contactId) {
        List<Map<String, Object>> fileList = new List<Map<String, Object>>();

        List<ContentDocumentLink> links = [
            SELECT ContentDocumentId
            FROM ContentDocumentLink
            WHERE LinkedEntityId = :contactId
            WITH USER_MODE
            ORDER BY SystemModstamp DESC
            LIMIT 50
        ];

        if (links.isEmpty()) return fileList;

        Set<Id> docIds = new Set<Id>();
        for (ContentDocumentLink cdl : links) docIds.add(cdl.ContentDocumentId);

        List<ContentVersion> versions = [
            SELECT ContentDocumentId, Title, FileType, ContentSize, FileExtension
            FROM ContentVersion
            WHERE ContentDocumentId IN :docIds
              AND IsLatest = true
            WITH USER_MODE
            ORDER BY SystemModstamp DESC
        ];

        Set<String> allowed = new Set<String>{ 'pdf', 'doc', 'docx', 'txt', 'rtf', 'html', 'htm' };

        for (ContentVersion cv : versions) {
            if (allowed.contains(cv.FileExtension?.toLowerCase())) {
                Map<String, Object> m = new Map<String, Object>();
                m.put('Id',          cv.ContentDocumentId);
                m.put('VersionId',   cv.Id);
                m.put('Title',       cv.Title);
                m.put('FileType',    cv.FileExtension?.toUpperCase());
                m.put('ContentSize', cv.ContentSize);
                fileList.add(m);
            }
        }
        return fileList;
    }

    // ─── 2. Get file content as base64 ────────────────────────────────────────

    @AuraEnabled
    public static Map<String, String> getFileContent(Id contentDocumentId) {
        ContentVersion cv = [
            SELECT VersionData, Title, FileExtension
            FROM ContentVersion
            WHERE ContentDocumentId = :contentDocumentId
              AND IsLatest = true
            WITH USER_MODE
            LIMIT 1
        ];

        Map<String, String> result = new Map<String, String>();
        result.put('base64',   EncodingUtil.base64Encode(cv.VersionData));
        result.put('mimeType', getMimeType(cv.FileExtension?.toLowerCase()));
        
        String fileName = cv.Title;
        if (String.isNotBlank(cv.FileExtension) && !fileName.toLowerCase().endsWith('.' + cv.FileExtension.toLowerCase())) {
            fileName += '.' + cv.FileExtension;
        }
        result.put('fileName', fileName);
        return result;
    }

    // ─── 3. Save a newly uploaded file to the EXISTING Contact ────────────────

    @AuraEnabled
    public static String saveUploadedFile(
        Id     contactId,
        String fileBase64,
        String mimeType,
        String fileName,
        String parsedFirstName,
        String parsedLastName
    ) {
        try {
            if (contactId == null) {
                throw new AuraHandledException('Contact ID is required to save the uploaded file.');
            }
            if (String.isBlank(fileBase64)) {
                throw new AuraHandledException('No file content provided.');
            }

            if (String.valueOf(contactId).startsWith('003')) {
                List<Contact> contacts = [SELECT FirstName, LastName FROM Contact WHERE Id = :contactId WITH USER_MODE LIMIT 1];
                if (!contacts.isEmpty()) {
                    Contact c = contacts[0];
                    String fName = String.isNotBlank(parsedFirstName) ? parsedFirstName : (String.isNotBlank(c.FirstName) ? c.FirstName : '');
                    String lName = String.isNotBlank(parsedLastName) ? parsedLastName : (String.isNotBlank(c.LastName) ? c.LastName : 'Unknown');
                    
                    String ext = '';
                    if (String.isNotBlank(fileName) && fileName.contains('.')) {
                        ext = '.' + fileName.substringAfterLast('.');
                    }
                    
                    String baseName = 'RSPB_' + fName + (String.isNotBlank(fName) ? '_' : '') + lName + '_Resume';
                    baseName = baseName.replaceAll('\\s+', '_').replaceAll('[^a-zA-Z0-9_-]', '');
                    fileName = baseName + ext;
                }
            }

            String safeName = String.isNotBlank(fileName)
                ? fileName.replaceAll('[^a-zA-Z0-9 ._-]', '_')
                : 'Resume_Upload.pdf';

            ContentVersion cv = new ContentVersion();
            cv.Title          = safeName;
            cv.PathOnClient   = safeName;
            cv.VersionData    = EncodingUtil.base64Decode(fileBase64);
            cv.IsMajorVersion = true;
            insert as user cv;

            ContentVersion inserted = [
                SELECT ContentDocumentId
                FROM ContentVersion
                WHERE Id = :cv.Id
                WITH USER_MODE
                LIMIT 1
            ];

            ContentDocumentLink cdl = new ContentDocumentLink();
            cdl.ContentDocumentId = inserted.ContentDocumentId;
            cdl.LinkedEntityId    = contactId;
            cdl.ShareType         = 'V';
            cdl.Visibility        = 'AllUsers';
            insert as user cdl;

            return inserted.ContentDocumentId;

        } catch (AuraHandledException ahe) {
            throw ahe;
        } catch (Exception e) {
            throw new AuraHandledException('Error saving uploaded file: ' + e.getMessage());
        }
    }

    // ─── 4. Parse Resume — standard rule-based parser (no AI, no callouts) ────

    /**
     * Main parsing entrypoint called by LWC.
     *
     * @param fileBase64    Base64 file content (DOCX / TXT / HTML are decoded server-side)
     * @param mimeType      MIME type of the file
     * @param fileName      Original file name
     * @param extractedText Pre-extracted plain text (extracted in the browser for PDF / DOCX / images)
     *
     * @return JSON string: { "parsedJson": "...", "providerName": "Standard Parser" }
     */
    @AuraEnabled
    public static String parseResume(
        String fileBase64,
        String mimeType,
        String fileName,
        String extractedText
    ) {
        String text = RuleBasedResumeParser.resolveText(fileBase64, mimeType, fileName, extractedText);
        return JSON.serialize(new Map<String, Object>{
            'parsedJson'   => RuleBasedResumeParser.addDerivedFields(RuleBasedResumeParser.parseOrThrow(text)),
            'providerName' => 'Standard Parser'
        });
    }

    /** Returns only the parsed resume JSON (used by the submission resume stage). */
    @AuraEnabled
    public static String parseResumeText(
        String fileBase64, String mimeType, String fileName, String extractedText
    ) {
        Map<String, Object> wrapped = (Map<String, Object>) JSON.deserializeUntyped(
            parseResume(fileBase64, mimeType, fileName, extractedText));
        return (String) wrapped.get('parsedJson');
    }

    // ─── Private: MIME helper ────────────────────────────────────────────────

    private static String getMimeType(String ext) {
        Map<String, String> mimeMap = new Map<String, String>{
            'pdf'  => 'application/pdf',
            'doc'  => 'application/msword',
            'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            'txt'  => 'text/plain',
            'rtf'  => 'application/rtf',
            'html' => 'text/html',
            'htm'  => 'text/html',
            'png'  => 'image/png',
            'jpg'  => 'image/jpeg',
            'jpeg' => 'image/jpeg'
        };
        return mimeMap.containsKey(ext) ? mimeMap.get(ext) : 'application/octet-stream';
    }

    private static final Set<String> MATCH_EXPRESSION_WORDS = new Set<String>{ 'FIRSTNAME', 'LASTNAME', 'EMAIL', 'PHONE', 'AND', 'OR', 'NOT' };

    /** True when the expression holds only the supported field names, AND / OR / NOT, parentheses and spaces. */
    private static Boolean isSupportedMatchExpression(String expression) {
        if (!Pattern.matches('[A-Za-z\\s()]+', expression)) return false;
        Matcher m = Pattern.compile('[A-Za-z]+').matcher(expression);
        while (m.find()) {
            if (!MATCH_EXPRESSION_WORDS.contains(m.group().toUpperCase())) return false;
        }
        return true;
    }

    @AuraEnabled(cacheable=true)
    public static Contact findDuplicateCandidate(String firstName, String lastName, String email, String phone) {
        
        // 1. Fetch Custom Setting
        Resume_Parser_Settings__c settings = Resume_Parser_Settings__c.getInstance();
        
        // 2. Check if deduplication is enabled
        // If settings exist and it's explicitly disabled, return null immediately
        if (settings != null && settings.Enable_Deduplication__c != null && !settings.Enable_Deduplication__c) {
            return null;
        }
        
        String matchFields = settings != null ? settings.Duplicate_Match_Fields__c : null;
        
        // Values are always passed as bind variables
        Map<String, Object> binds = new Map<String, Object>{
            'firstName' => firstName, 'lastName' => lastName, 'email' => email, 'phone' => phone
        };

        // 3. Fallback to hardcoded logic if no setting expression exists
        if (String.isBlank(matchFields)) {
            String query = 'SELECT Id, Name, Email, Phone, MobilePhone FROM Contact WHERE ';
            List<String> conditions = new List<String>();

            if (String.isNotBlank(email)) {
                conditions.add('Email = :email');
            }
            if (String.isNotBlank(phone)) {
                conditions.add('(Phone = :phone OR MobilePhone = :phone)');
            }
            if (String.isNotBlank(firstName) && String.isNotBlank(lastName)) {
                conditions.add('(FirstName = :firstName AND LastName = :lastName)');
            }

            if (conditions.isEmpty()) {
                return null;
            }

            query += String.join(conditions, ' OR ');
            query += ' LIMIT 1';

            List<Contact> duplicates = Database.queryWithBinds(query, binds, AccessLevel.USER_MODE);
            return duplicates.isEmpty() ? null : duplicates[0];
        }
        
        // 4. Dynamic string replacement using regex word boundaries.
        //    The setting may only combine FirstName / LastName / Email / Phone with AND / OR / NOT and
        //    parentheses; anything else is rejected (it could not form a valid query anyway).
        if (!isSupportedMatchExpression(matchFields)) {
            System.debug('Duplicate_Match_Fields__c contains unsupported tokens; duplicate check skipped.');
            return null;
        }
        String queryCondition = matchFields;
        
        // FirstName
        if (String.isNotBlank(firstName)) {
            queryCondition = queryCondition.replaceAll('(?i)\\bFirstName\\b', '(FirstName = :firstName)');
        } else {
            queryCondition = queryCondition.replaceAll('(?i)\\bFirstName\\b', '(1=0)');
        }
        
        // LastName
        if (String.isNotBlank(lastName)) {
            queryCondition = queryCondition.replaceAll('(?i)\\bLastName\\b', '(LastName = :lastName)');
        } else {
            queryCondition = queryCondition.replaceAll('(?i)\\bLastName\\b', '(1=0)');
        }
        
        // Email
        if (String.isNotBlank(email)) {
            queryCondition = queryCondition.replaceAll('(?i)\\bEmail\\b', '(Email = :email)');
        } else {
            queryCondition = queryCondition.replaceAll('(?i)\\bEmail\\b', '(1=0)');
        }
        
        // Phone
        if (String.isNotBlank(phone)) {
            queryCondition = queryCondition.replaceAll('(?i)\\bPhone\\b', '(Phone = :phone OR MobilePhone = :phone)');
        } else {
            queryCondition = queryCondition.replaceAll('(?i)\\bPhone\\b', '(1=0)');
        }
        
        // 5. Build and execute query
        String query = 'SELECT Id, Name, Email, Phone, MobilePhone FROM Contact WHERE ' + queryCondition + ' LIMIT 1';
        
        try {
            List<Contact> duplicates = Database.queryWithBinds(query, binds, AccessLevel.USER_MODE);
            return duplicates.isEmpty() ? null : duplicates[0];
        } catch (Exception e) {
            // Log error if dynamic query is malformed, then return null
            System.debug('Error executing dynamic duplicate query: ' + e.getMessage());
            return null;
        }
    }

}