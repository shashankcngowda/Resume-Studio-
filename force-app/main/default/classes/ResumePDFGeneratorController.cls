public with sharing class ResumePDFGeneratorController {

    public Contact          contact        { get; set; }
    public String           templateId     { get; set; }
    public String           fullName       { get; set; }
    public String           initials       { get; set; }
    public String           photoUrl       { get; set; }
    public String           employmentHistory { get; set; }
    public String           educationHistory  { get; set; }
    public String           skills         { get; set; }
    public String           boardCertifications { get; set; }
    public String           languagesSpoken { get; set; }
    public String           summary        { get; set; }
    public String           title          { get; set; }
    public String           email          { get; set; }
    public String           phone          { get; set; }
    public String           mobile         { get; set; }
    public String           currentLocation { get; set; }
    public String           linkedInUrl    { get; set; }
    public String           professionalDiscipline { get; set; }
    public String           mostProudAccomplishment { get; set; }
    public String           recommendation { get; set; }
    public String           licenseNumber  { get; set; }
    public String           licenseIssuingState { get; set; }
    public String           desiredPay     { get; set; }
    public String           employmentType { get; set; }
    public String           availabilityStatus { get; set; }
    public String           availableToStart { get; set; }
    public String           yearsOfExperience { get; set; }
    public String           photoId        { get; set; }
    public List<HistoryItem> employmentList { get; set; }
    public List<HistoryItem> educationList  { get; set; }
    public List<String>      skillsList     { get; set; }
    public List<String>      certsList      { get; set; }
    public List<String>      langsList      { get; set; }
    public Boolean           showPhoto      { get; set; }
    public String            resumeDataJSON { get; set; }

    public ResumePDFGeneratorController() {
        employmentList = new List<HistoryItem>();
        educationList  = new List<HistoryItem>();
        skillsList     = new List<String>();
        certsList      = new List<String>();
        langsList      = new List<String>();
        showPhoto      = false;
        try {
            // URL parameters are validated before use (XSS / injection protection)
            Map<String, String> params = ApexPages.currentPage().getParameters();
            Id contactId      = RspStudioUtils.toIdOrNull(params.get('contactId'));
            this.templateId   = RspStudioUtils.safeToken(params.get('templateId'), 'tmpl1');

            if (contactId == null) return;

            Map<String, Object> data = RspLayoutController.getCandidateData(contactId);
            if (data == null || data.isEmpty()) return;

            String fn = data.get('firstName') != null ? String.valueOf(data.get('firstName')).trim() : '';
            String mn = data.get('middleName') != null ? String.valueOf(data.get('middleName')).trim() : '';
            String ln = data.get('lastName') != null ? String.valueOf(data.get('lastName')).trim() : '';
            String middleStr = String.isNotBlank(mn) ? ' ' + mn + ' ' : ' ';
            this.fullName = (fn + middleStr + ln).trim();
            if (String.isBlank(this.fullName)) this.fullName = 'Candidate';
            this.initials = (fn.length()>0 ? fn.substring(0,1).toUpperCase() : '')
                          + (ln.length()>0 ? ln.substring(0,1).toUpperCase() : '');

            this.employmentHistory = data.get('employmentHistory') != null ? String.valueOf(data.get('employmentHistory')) : '';
            if (String.isNotBlank(this.employmentHistory))
                this.employmentList = parseItems(this.employmentHistory);

            this.educationHistory = data.get('educationHistory') != null ? String.valueOf(data.get('educationHistory')) : '';
            if (String.isNotBlank(this.educationHistory))
                this.educationList = parseEducation(this.educationHistory);
            
            this.skills = data.get('skills') != null ? String.valueOf(data.get('skills')) : '';
            if (String.isNotBlank(this.skills))
                for (String s : this.skills.split('[;\\n,·•\\|]')) {
                    String t = s.trim(); if (String.isNotBlank(t)) skillsList.add(t);
                }

            this.boardCertifications = data.get('boardCertifications') != null ? String.valueOf(data.get('boardCertifications')) : '';
            if (String.isNotBlank(this.boardCertifications))
                for (String s : this.boardCertifications.split('[;\\n,]')) {
                    String t = s.trim(); if (String.isNotBlank(t)) certsList.add(t);
                }

            this.languagesSpoken = data.get('languagesSpoken') != null ? String.valueOf(data.get('languagesSpoken')) : '';
            if (String.isNotBlank(this.languagesSpoken))
                for (String s : this.languagesSpoken.split('[;\\n,]')) {
                    String t = s.trim(); if (String.isNotBlank(t)) langsList.add(t);
                }
            
            // Populate individual properties for LWC components
            this.summary = data.get('summary') != null ? String.valueOf(data.get('summary')) : '';
            this.title = data.get('title') != null ? String.valueOf(data.get('title')) : '';
            this.email = data.get('email') != null ? String.valueOf(data.get('email')) : '';
            this.phone = data.get('phone') != null ? String.valueOf(data.get('phone')) : '';
            this.mobile = data.get('mobile') != null ? String.valueOf(data.get('mobile')) : '';
            this.currentLocation = data.get('currentLocation') != null ? String.valueOf(data.get('currentLocation')) : '';
            this.linkedInUrl = data.get('linkedInUrl') != null ? String.valueOf(data.get('linkedInUrl')) : '';
            this.professionalDiscipline = data.get('professionalDiscipline') != null ? String.valueOf(data.get('professionalDiscipline')) : '';
            this.mostProudAccomplishment = data.get('mostProudAccomplishment') != null ? String.valueOf(data.get('mostProudAccomplishment')) : '';
            this.recommendation = data.get('recommendation') != null ? String.valueOf(data.get('recommendation')) : '';
            this.licenseNumber = data.get('licenseNumber') != null ? String.valueOf(data.get('licenseNumber')) : '';
            this.licenseIssuingState = data.get('licenseIssuingState') != null ? String.valueOf(data.get('licenseIssuingState')) : '';
            this.desiredPay = data.get('desiredPay') != null ? String.valueOf(data.get('desiredPay')) : '';
            this.employmentType = data.get('employmentType') != null ? String.valueOf(data.get('employmentType')) : '';
            this.availabilityStatus = data.get('availabilityStatus') != null ? String.valueOf(data.get('availabilityStatus')) : '';
            this.availableToStart = data.get('availableToStart') != null ? String.valueOf(data.get('availableToStart')) : '';
            this.yearsOfExperience = data.get('yearsOfExperience') != null ? String.valueOf(data.get('yearsOfExperience')) : '';

            // Handle hidden fields passed from LWC Preview/Download
            String hiddenFieldsParam = ApexPages.currentPage().getParameters().get('hiddenFields');
            if (String.isNotBlank(hiddenFieldsParam)) {
                Set<String> hiddenSet = new Set<String>(hiddenFieldsParam.split(','));
                if (hiddenSet.contains('email')) this.email = '';
                if (hiddenSet.contains('phone')) this.phone = '';
                if (hiddenSet.contains('mobile')) this.mobile = '';
                if (hiddenSet.contains('title')) this.title = '';
                if (hiddenSet.contains('summary')) this.summary = '';
                if (hiddenSet.contains('skills')) this.skills = '';
                if (hiddenSet.contains('boardCertifications')) this.boardCertifications = '';
                if (hiddenSet.contains('languagesSpoken')) this.languagesSpoken = '';
                if (hiddenSet.contains('linkedInUrl')) this.linkedInUrl = '';
                if (hiddenSet.contains('currentLocation')) this.currentLocation = '';
                if (hiddenSet.contains('yearsOfExperience')) this.yearsOfExperience = '';
                if (hiddenSet.contains('licenseNumber')) this.licenseNumber = '';
                if (hiddenSet.contains('licenseIssuingState')) this.licenseIssuingState = '';
                if (hiddenSet.contains('employmentHistory') || hiddenSet.contains('employmentEntries')) {
                    this.employmentHistory = '';
                    this.employmentList.clear();
                }
                if (hiddenSet.contains('educationHistory') || hiddenSet.contains('educationEntries')) {
                    this.educationHistory = '';
                    this.educationList.clear();
                }
            }

            // Fetch photo if available
            List<ContentDocumentLink> cdls = [SELECT ContentDocument.LatestPublishedVersionId FROM ContentDocumentLink WHERE LinkedEntityId = :contactId AND ContentDocument.FileType IN ('JPEG','PNG','JPG') WITH USER_MODE ORDER BY SystemModstamp DESC LIMIT 1];
            if (!cdls.isEmpty()) {
                this.photoId = cdls[0].ContentDocument.LatestPublishedVersionId;
                this.showPhoto = true;
            } else {
                this.showPhoto = false;
                this.photoId = null;
            }
            
            // Create resumeData object for LWC components
            Map<String, Object> resumeData = new Map<String, Object>();
            resumeData.put('employmentHistory', this.employmentHistory);
            resumeData.put('educationHistory', this.educationHistory);
            resumeData.put('skills', this.skills);
            resumeData.put('boardCertifications', this.boardCertifications);
            resumeData.put('languagesSpoken', this.languagesSpoken);
            resumeData.put('summary', this.summary);
            resumeData.put('title', this.title);
            resumeData.put('email', this.email);
            resumeData.put('phone', this.phone);
            resumeData.put('mobile', this.mobile);
            resumeData.put('currentLocation', this.currentLocation);
            resumeData.put('linkedInUrl', this.linkedInUrl);
            resumeData.put('professionalDiscipline', this.professionalDiscipline);
            resumeData.put('mostProudAccomplishment', this.mostProudAccomplishment);
            resumeData.put('recommendation', this.recommendation);
            resumeData.put('licenseNumber', this.licenseNumber);
            resumeData.put('licenseIssuingState', this.licenseIssuingState);
            resumeData.put('desiredPay', this.desiredPay);
            resumeData.put('employmentType', this.employmentType);
            resumeData.put('availabilityStatus', this.availabilityStatus);
            resumeData.put('availableToStart', this.availableToStart);
            resumeData.put('yearsOfExperience', this.yearsOfExperience);
            this.resumeDataJSON = JSON.serialize(resumeData);
        } catch (Exception e) {
            System.debug('PDF Controller Error: ' + e.getMessage());
        }
    }

    private List<HistoryItem> parseItems(String raw) {
        List<HistoryItem> items = new List<HistoryItem>();
        if (String.isBlank(raw)) return items;
        // Split by double newline or triple newline
        for (String block : raw.split('\\n\\s*\\n+')) {
            List<String> lines = block.split('\\n');
            if (lines.isEmpty()) continue;
            
            HistoryItem item = new HistoryItem();
            String titleLine = lines[0].trim();
            
            // Smarter title / company split like LWC
            if (titleLine.contains(' / ')) {
                List<String> parts = titleLine.split(' / ');
                item.title = parts[0].trim();
                item.subtitle = parts.size() > 1 ? parts[1].trim() : '';
                // further split dash from subtitle if present
                if (item.subtitle.contains(' - ')) item.subtitle = item.subtitle.split(' - ')[0].trim();
                else if (item.subtitle.contains(' – ')) item.subtitle = item.subtitle.split(' – ')[0].trim();
            } else if (titleLine.contains(' - ')) {
                List<String> parts = titleLine.split(' - ');
                item.title = parts[0].trim();
                item.subtitle = parts.size() > 1 ? parts[1].trim() : '';
            } else {
                item.title = titleLine;
            }
            
            if (lines.size() > 1) {
                item.dates = lines[1].trim();
                item.years = item.dates;
                
                // Collect bullets/paragraphs starting from index 2
                for (Integer i = 2; i < lines.size(); i++) {
                    String cl = lines[i].trim();
                    if (String.isNotBlank(cl)) {
                        // strip bullet chars
                        if (cl.startsWith('•') || cl.startsWith('-') || cl.startsWith('*'))
                            item.bullets.add(cl.replaceFirst('^[-*•]\\s*', ''));
                        else
                            item.bullets.add(cl);
                    }
                }
            }
            items.add(item);
        }
        return items;
    }

    private List<HistoryItem> parseEducation(String raw) {
        List<HistoryItem> items = new List<HistoryItem>();
        if (String.isBlank(raw)) return items;
        for (String block : raw.split('\\n\\s*\\n+')) {
            List<String> lines = block.split('\\n');
            if (lines.isEmpty()) continue;
            HistoryItem item = new HistoryItem();
            item.title = lines[0].trim(); // Degree
            if (lines.size() > 1) {
                String l1 = lines[1].trim(); // School
                item.subtitle = l1.split('[-–]')[0].trim();
                if (l1.contains('-') || l1.contains('–')) {
                    item.dates = l1.contains('-') ? l1.split('-').get(l1.split('-').size()-1).trim() : l1.split('–').get(l1.split('–').size()-1).trim();
                } else if (lines.size() > 2) {
                    item.dates = lines[2].trim();
                }
            }
            items.add(item);
        }
        return items;
    }

    public class HistoryItem {
        public String       title    { get; set; }
        public String       subtitle { get; set; }
        public String       dates    { get; set; }
        public String       years    { get; set; }
        public List<String> bullets  { get; set; }
        public HistoryItem() { bullets = new List<String>(); }
    }
}