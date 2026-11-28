public with sharing class FilePreviewController {
    public String base64Data  { get; set; }
    public String mimeType    { get; set; }
    public Boolean hasContent { get; set; }

    public FilePreviewController() {
        String vid = ApexPages.currentPage().getParameters().get('vid');
        hasContent = false;

        if (String.isNotBlank(vid)) {
            try {
                ContentVersion cv = [
                    SELECT VersionData, FileExtension, Title
                    FROM ContentVersion
                    WHERE Id = :vid
                    WITH USER_MODE
                    LIMIT 1
                ];

                base64Data = EncodingUtil.base64Encode(cv.VersionData);
                hasContent = true;

                String ext = cv.FileExtension != null ? cv.FileExtension.toLowerCase() : '';
                if (ext == 'pdf')                          mimeType = 'application/pdf';
                else if (ext == 'png')                     mimeType = 'image/png';
                else if (ext == 'jpg' || ext == 'jpeg')    mimeType = 'image/jpeg';
                else if (ext == 'gif')                     mimeType = 'image/gif';
                else if (ext == 'svg')                     mimeType = 'image/svg+xml';
                else if (ext == 'txt')                     mimeType = 'text/plain';
                else                                       mimeType = 'application/octet-stream';
            } catch (Exception e) {
                base64Data = '';
                mimeType   = 'text/html';
            }
        } else {
            base64Data = '';
            mimeType   = 'text/html';
        }
    }
}