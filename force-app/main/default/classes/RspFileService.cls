/**
 * RspFileService
 * ─────────────────────────────────────────────────────────────────────────────
 * The single place where Resume Studio saves generated or uploaded files on a
 * record. Files are stored as Salesforce Files (ContentVersion linked to the
 * record with a ContentDocumentLink); classic Attachments are no longer written.
 *
 * Every write runs in user mode, so object, field and sharing access of the
 * running user are enforced by the platform.
 * ─────────────────────────────────────────────────────────────────────────────
 */
public with sharing class RspFileService {

    private static final String NO_ACCESS = 'You do not have permission to add files to this record.';

    /**
     * Saves a file on a record and returns its ContentDocumentId. Files (and older
     * classic attachments) with the same name on that record are replaced.
     */
    public static Id saveOnRecord(Id recordId, String fileName, Blob body) {
        return saveOnRecord(recordId, fileName, body, null);
    }

    /**
     * Same as saveOnRecord(recordId, fileName, body), but never removes keepDocId
     * (used when the new file is a copy of a file already linked to the record).
     */
    public static Id saveOnRecord(Id recordId, String fileName, Blob body, Id keepDocId) {
        if (recordId == null || String.isBlank(fileName) || body == null) {
            throw new AuraHandledException('A record, a file name and the file content are required.');
        }
        if (!Schema.sObjectType.ContentVersion.isCreateable()
            || !Schema.sObjectType.ContentDocumentLink.isCreateable()) {
            throw new AuraHandledException(NO_ACCESS);
        }
        removeByName(recordId, fileName, keepDocId);

        ContentVersion cv = new ContentVersion();
        cv.Title          = fileName;
        cv.PathOnClient   = fileName;
        cv.VersionData    = body;
        cv.IsMajorVersion = true;
        insert as user cv;

        ContentVersion inserted = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id WITH USER_MODE LIMIT 1];

        ContentDocumentLink cdl = new ContentDocumentLink();
        cdl.ContentDocumentId = inserted.ContentDocumentId;
        cdl.LinkedEntityId    = recordId;
        cdl.ShareType         = 'V';
        cdl.Visibility        = 'AllUsers';
        insert as user cdl;

        return inserted.ContentDocumentId;
    }

    /**
     * Removes the files called fileName from a record: older classic attachments are
     * deleted; Files are deleted, or only unlinked from the record when the user
     * cannot delete the file itself (for example a file owned by someone else).
     */
    public static void removeByName(Id recordId, String fileName, Id keepDocId) {
        if (recordId == null || String.isBlank(fileName)) {
            return;
        }
        List<Attachment> legacy = [SELECT Id FROM Attachment WHERE ParentId = :recordId AND Name = :fileName WITH USER_MODE];
        if (!legacy.isEmpty()) {
            delete as user legacy;
        }

        Map<Id, ContentDocumentLink> linkByDoc = new Map<Id, ContentDocumentLink>();
        for (ContentDocumentLink link : [
            SELECT Id, ContentDocumentId FROM ContentDocumentLink
            WHERE LinkedEntityId = :recordId AND ContentDocument.Title = :fileName
            WITH USER_MODE
        ]) {
            if (link.ContentDocumentId != keepDocId) {
                linkByDoc.put(link.ContentDocumentId, link);
            }
        }
        if (linkByDoc.isEmpty()) {
            return;
        }
        List<ContentDocument> docs = [SELECT Id FROM ContentDocument WHERE Id IN :linkByDoc.keySet() WITH USER_MODE];
        List<ContentDocumentLink> toUnlink = new List<ContentDocumentLink>();
        List<Database.DeleteResult> results = Database.delete(docs, false, AccessLevel.USER_MODE);
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) {
                toUnlink.add(linkByDoc.get(docs[i].Id));
            }
        }
        if (!toUnlink.isEmpty()) {
            delete as user toUnlink;
        }
    }

    /** File title used for a Contact's Resume Studio photo (prefix 'rsp'). */
    public static String photoTitle(String prefix, Id contactId, String ext) {
        return prefix + '_' + contactId + '_photo.' + ext;
    }

    /**
     * Latest Resume Studio photo of a Contact as a data URL ('' when there is none).
     * Photos are Files; older photos saved as classic attachments are still read.
     */
    public static String latestPhotoDataUrl(Id contactId) {
        if (contactId == null) {
            return '';
        }
        Set<Id> docIds = new Set<Id>();
        String titlePattern = 'rsp_' + contactId + '_photo%';
        for (ContentDocumentLink link : [
            SELECT ContentDocumentId FROM ContentDocumentLink
            WHERE LinkedEntityId = :contactId AND ContentDocument.Title LIKE :titlePattern
            WITH USER_MODE
        ]) {
            docIds.add(link.ContentDocumentId);
        }
        if (!docIds.isEmpty()) {
            List<ContentVersion> photos = [
                SELECT VersionData, FileExtension FROM ContentVersion
                WHERE ContentDocumentId IN :docIds AND IsLatest = true
                WITH USER_MODE ORDER BY CreatedDate DESC LIMIT 1
            ];
            if (!photos.isEmpty()) {
                String ext = String.isBlank(photos[0].FileExtension) ? 'jpeg' : photos[0].FileExtension.toLowerCase();
                String contentType = ext == 'png' ? 'image/png' : 'image/jpeg';
                return 'data:' + contentType + ';base64,' + EncodingUtil.base64Encode(photos[0].VersionData);
            }
        }
        List<Attachment> legacy = [
            SELECT Body, ContentType FROM Attachment
            WHERE ParentId = :contactId AND Name LIKE 'rsp%'
            WITH USER_MODE ORDER BY CreatedDate DESC LIMIT 1
        ];
        if (!legacy.isEmpty()) {
            String contentType = String.isBlank(legacy[0].ContentType) ? 'image/jpeg' : legacy[0].ContentType;
            return 'data:' + contentType + ';base64,' + EncodingUtil.base64Encode(legacy[0].Body);
        }
        return '';
    }
}
