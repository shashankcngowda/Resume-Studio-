global with sharing class ResumePDFController {
    global Contact contact { get; set; }
    global String templateId { get; set; }
    global String firstName { get; set; }
    global String middleName { get; set; }
    global String lastName { get; set; }
    global String fullName { get; set; }
    global String initials { get; set; }
    global String photoUrl { get; set; }
    global Boolean showPhoto { get; set; }
    global String title { get; set; }
    global String email { get; set; }
    global String phone { get; set; }
    global String mobile { get; set; }
    global String currentLocation { get; set; }
    global String linkedInUrl { get; set; }
    global String summary { get; set; }
    /** Summary rendered with escape="false": sanitized to allowlisted formatting tags only. */
    public String safeSummary { get { return RspStudioUtils.sanitizeHtml(summary); } }
    global String skills { get; set; }
    global String professionalDiscipline { get; set; }
    global String yearsOfExperience { get; set; }
    global String boardCertifications { get; set; }
    global String languagesSpoken { get; set; }
    global String licenseNumber { get; set; }
    global String licenseIssuingState { get; set; }
    global String employmentType { get; set; }
    global String primarySpecialty { get; set; }
    global String availabilityStatus { get; set; }
    global String availableToStart { get; set; }
    global String statesWillWork { get; set; }
    global String desiredPay { get; set; }
    global String recommendation { get; set; }
    global String mostProudAccomplishment { get; set; }
    global String logoUrlStr { get; set; }
    global List<EmploymentItem> employmentList { get; set; }
    global List<EducationItem> educationList { get; set; }
    global List<String> skillsList { get; set; }
    global List<String> certsList { get; set; }
    global List<String> langsList { get; set; }
    global List<AdditionalField> extraFieldsList { get; set; }

    global String logoUrl {
        get {
            // Logo comes only from the template configuration (logoUrl parameter); no built-in default logo
            return String.isNotBlank(logoUrlStr) ? logoUrlStr : '';
        }
    }

    global List<List<String>> skillRows {
        get {
            List<List<String>> rows = new List<List<String>>();
            if (skillsList == null || skillsList.isEmpty()) return rows;
            List<String> row = new List<String>();
            for (Integer i = 0; i < skillsList.size(); i++) {
                row.add(skillsList[i]);
                if (Math.mod(i + 1, 4) == 0) { rows.add(row); row = new List<String>(); }
            }
            if (!row.isEmpty()) { while (row.size() < 4) row.add(''); rows.add(row); }
            return rows;
        }
    }

    global ResumePDFController(String a, String b) {}
    global ResumePDFController() {
        employmentList = new List<EmploymentItem>();
        educationList  = new List<EducationItem>();
        skillsList     = new List<String>();
        certsList      = new List<String>();
        langsList      = new List<String>();
        showPhoto      = false;
        try {
            // URL parameters are validated before use (XSS / injection protection)
            Map<String, String> params = ApexPages.currentPage().getParameters();
            Id contactId     = RspStudioUtils.toIdOrNull(params.get('contactId'));
            this.templateId  = RspStudioUtils.safeToken(params.get('templateId'), 'tmpl1');
            // Resumepdfgenerator renders tmpl1 / tmpl2 / tmpl3; ids of retired templates fall back to tmpl1
            if (!new Set<String>{ 'tmpl1', 'tmpl2', 'tmpl3' }.contains(this.templateId)) this.templateId = 'tmpl1';
            this.photoUrl    = RspStudioUtils.safeUrl(params.get('photoUrl'));
            this.showPhoto   = (params.get('showPhoto') == 'true');
            this.logoUrlStr  = RspStudioUtils.safeUrl(params.get('logoUrl'));
            if (this.logoUrlStr.startsWith('/'))
                this.logoUrlStr = System.URL.getOrgDomainUrl().toExternalForm() + this.logoUrlStr;
            if (contactId == null) return;
            // Read explicit sort orders passed from the LWC (comma-separated Salesforce IDs)
            String eduOrderParam = ApexPages.currentPage().getParameters().get('eduOrder');
            String empOrderParam = ApexPages.currentPage().getParameters().get('empOrder');
            List<String> eduIdOrder = new List<String>();
            List<String> empIdOrder = new List<String>();
            // Sort keys are only compared with record Ids (never queried or rendered); keep alphanumeric tokens only
            for (String t : (String.isBlank(eduOrderParam) ? '' : eduOrderParam).split(',')) {
                if (Pattern.matches('[A-Za-z0-9]{1,18}', t.trim())) eduIdOrder.add(t.trim());
            }
            for (String t : (String.isBlank(empOrderParam) ? '' : empOrderParam).split(',')) {
                if (Pattern.matches('[A-Za-z0-9]{1,18}', t.trim())) empIdOrder.add(t.trim());
            }

            Map<String, Object> data = RspLayoutController.getCandidateData(contactId);
            if (data == null || data.isEmpty()) return;

            this.firstName = data.get('firstName') != null ? String.valueOf(data.get('firstName')).trim() : '';
            this.middleName = data.get('middleName') != null ? String.valueOf(data.get('middleName')).trim() : '';
            this.lastName  = data.get('lastName')  != null ? String.valueOf(data.get('lastName')).trim()  : '';
            this.fullName  = (this.firstName + (String.isNotBlank(this.middleName) ? ' ' + this.middleName : '') + ' ' + this.lastName).trim();
            if (String.isBlank(this.fullName)) this.fullName = 'Candidate';
            this.initials = (this.firstName.length() > 0 ? this.firstName.substring(0,1).toUpperCase() : '') + (this.lastName.length() > 0 ? this.lastName.substring(0,1).toUpperCase() : '');

            this.title                   = data.get('title')                   != null ? String.valueOf(data.get('title'))                   : '';
            this.email                   = data.get('email')                   != null ? String.valueOf(data.get('email'))                   : '';
            this.phone                   = data.get('phone')                   != null ? String.valueOf(data.get('phone'))                   : '';
            this.mobile                  = data.get('mobile')                  != null ? String.valueOf(data.get('mobile'))                  : '';
            this.currentLocation         = data.get('currentLocation')         != null ? String.valueOf(data.get('currentLocation'))         : '';
            this.linkedInUrl             = data.get('linkedInUrl')             != null ? String.valueOf(data.get('linkedInUrl'))             : '';
            this.summary                 = data.get('summary')                 != null ? String.valueOf(data.get('summary')).unescapeHtml4()                 : '';
            
            this.extraFieldsList = new List<AdditionalField>();
            if (this.summary.contains('<!--CF_JSON_START-->')) {
                Integer startIdx = this.summary.indexOf('<!--CF_JSON_START-->');
                Integer endIdx = this.summary.indexOf('<!--CF_JSON_END-->');
                if (endIdx > startIdx) {
                    String extractedCustomFields = this.summary.substring(startIdx + 20, endIdx);
                    this.summary = this.summary.substring(0, startIdx).trim();
                    try {
                        List<Object> cfList = (List<Object>) JSON.deserializeUntyped(extractedCustomFields);
                        for (Object obj : cfList) {
                            Map<String, Object> cfMap = (Map<String, Object>) obj;
                            if (cfMap.containsKey('label') && cfMap.containsKey('value')) {
                                this.extraFieldsList.add(new AdditionalField(
                                    String.valueOf(cfMap.get('label')),
                                    String.valueOf(cfMap.get('value'))
                                ));
                            }
                        }
                    } catch (Exception ex) {
                        System.debug('Error parsing Custom Fields JSON: ' + ex.getMessage());
                    }
                }
            }
            this.skills                  = data.get('skills')                  != null ? String.valueOf(data.get('skills'))                  : '';
            this.professionalDiscipline  = data.get('professionalDiscipline')  != null ? String.valueOf(data.get('professionalDiscipline'))  : '';
            this.yearsOfExperience       = data.get('yearsOfExperience')       != null ? String.valueOf(data.get('yearsOfExperience'))       : '';
            this.boardCertifications     = data.get('boardCertifications')     != null ? String.valueOf(data.get('boardCertifications'))     : '';
            this.languagesSpoken         = data.get('languagesSpoken')         != null ? String.valueOf(data.get('languagesSpoken'))         : '';
            this.licenseNumber           = data.get('licenseNumber')           != null ? String.valueOf(data.get('licenseNumber'))           : '';
            this.licenseIssuingState     = data.get('licenseIssuingState')     != null ? String.valueOf(data.get('licenseIssuingState'))     : '';
            this.employmentType          = data.get('employmentType')          != null ? String.valueOf(data.get('employmentType'))          : '';
            this.primarySpecialty        = data.get('primarySpecialty')        != null ? String.valueOf(data.get('primarySpecialty'))        : '';
            this.availabilityStatus      = data.get('availabilityStatus')      != null ? String.valueOf(data.get('availabilityStatus'))      : '';
            this.availableToStart        = data.get('availableToStart')        != null ? String.valueOf(data.get('availableToStart'))        : '';
            this.statesWillWork          = data.get('statesWillWork')          != null ? String.valueOf(data.get('statesWillWork'))          : '';
            this.desiredPay              = data.get('desiredPay')              != null ? String.valueOf(data.get('desiredPay'))              : '';
            this.recommendation          = data.get('recommendation')          != null ? String.valueOf(data.get('recommendation'))          : '';
            this.mostProudAccomplishment = data.get('mostProudAccomplishment') != null ? String.valueOf(data.get('mostProudAccomplishment')) : '';

            // ── PRIORITIZE RELATED OBJECTS ──
            // Always try to load structured data from related objects first.
            // This ensures we get the latest Rich Text edits from the UI.
            Map<String, Object> histories = null;
            try {
                histories = RspLayoutController.getRelatedHistories(contactId);
            } catch (Exception ex) {
                System.debug('[ResumePDFController] getRelatedHistories error: ' + ex.getMessage());
            }

            Boolean empLoaded = false;
            if (histories != null && histories.containsKey('employmentEntries')) {
                List<Object> empEntries = (List<Object>) histories.get('employmentEntries');
                if (!empEntries.isEmpty()) {
                    this.employmentList = new List<EmploymentItem>();
                    for (Object entryObj : empEntries) {
                        Map<String, Object> entry = (Map<String, Object>) entryObj;
                        EmploymentItem item = new EmploymentItem();
                        item.jobTitle  = entry.containsKey('positionTitle')    && entry.get('positionTitle')    != null ? String.valueOf(entry.get('positionTitle')).unescapeHtml4()    : '';
                        item.company   = entry.containsKey('organizationName') && entry.get('organizationName') != null ? String.valueOf(entry.get('organizationName')).unescapeHtml4() : '';
                        item.city      = entry.containsKey('city')             && entry.get('city')             != null ? String.valueOf(entry.get('city')).unescapeHtml4()             : '';
                        item.state     = entry.containsKey('state')            && entry.get('state')            != null ? String.valueOf(entry.get('state')).unescapeHtml4()            : '';
                        String empSd   = entry.containsKey('startDate') && entry.get('startDate') != null ? String.valueOf(entry.get('startDate')).unescapeHtml4() : '';
                        String empEd   = entry.containsKey('endDate')   && entry.get('endDate')   != null ? String.valueOf(entry.get('endDate')).unescapeHtml4()   : '';
                        String fEmpSd = formatDateUSA(empSd);
                        String fEmpEd = formatDateUSA(empEd);
                        item.dateRange = String.isNotBlank(fEmpSd) || String.isNotBlank(fEmpEd)
                            ? (fEmpSd + (String.isNotBlank(fEmpEd) ? ' – ' + fEmpEd : ''))
                            : '';
                        String empDesc   = entry.containsKey('description') && entry.get('description') != null ? String.valueOf(entry.get('description')).unescapeHtml4() : '';
                        String empDuties = entry.containsKey('jobDuties')   && entry.get('jobDuties')   != null ? String.valueOf(entry.get('jobDuties')).unescapeHtml4()   : '';
                        item.description = String.isNotBlank(empDesc) ? empDesc : empDuties;
                        processDescriptionToBullets(item.description, item.bullets);
                        item.sortIndex = 999999;
                        this.employmentList.add(item);
                    }
                    // Sort employment entries: prefer explicit ID order from URL; fallback to text matching
                    if (!empIdOrder.isEmpty()) {
                        Map<String, Integer> idToPos = new Map<String, Integer>();
                        for (Integer i = 0; i < empIdOrder.size(); i++) idToPos.put(empIdOrder.get(i), i);
                        // We need the IDs — rebuild list in order from histories
                        List<Object> rawEmpList = (List<Object>) histories.get('employmentEntries');
                        // Build id->item map first, then sort by URL order
                        Map<String, EmploymentItem> idToEmpItem = new Map<String, EmploymentItem>();
                        List<EmploymentItem> noIdItems = new List<EmploymentItem>();
                        for (Integer i = 0; i < this.employmentList.size(); i++) {
                            Object rawObj = i < rawEmpList.size() ? rawEmpList.get(i) : null;
                            String itemId = rawObj != null ? String.valueOf(((Map<String, Object>)rawObj).get('id')) : null;
                            if (String.isNotBlank(itemId) && idToPos.containsKey(itemId)) {
                                this.employmentList.get(i).sortIndex = idToPos.get(itemId);
                            } else {
                                this.employmentList.get(i).sortIndex = 999999;
                            }
                        }
                        this.employmentList.sort();
                    } else {
                        String empHistText = data.get('employmentHistory') != null ? String.valueOf(data.get('employmentHistory')) : '';
                        if (String.isNotBlank(empHistText)) {
                            for (EmploymentItem item : this.employmentList) {
                                String key = item.jobTitle;
                                if (String.isNotBlank(item.company)) key += ' / ' + item.company;
                                Integer idx = String.isNotBlank(key) ? empHistText.indexOf(key) : -1;
                                item.sortIndex = idx >= 0 ? idx : 999999;
                            }
                            this.employmentList.sort();
                        }
                    }
                    empLoaded = true;
                }
            }

            Boolean eduLoaded = false;
            if (histories != null && histories.containsKey('educationEntries')) {
                List<Object> eduEntries = (List<Object>) histories.get('educationEntries');
                if (!eduEntries.isEmpty()) {
                    this.educationList = new List<EducationItem>();
                    for (Object entryObj : eduEntries) {
                        Map<String, Object> entry = (Map<String, Object>) entryObj;
                        EducationItem item = new EducationItem();
                        item.degree = entry.containsKey('degree') && entry.get('degree') != null ? String.valueOf(entry.get('degree')).unescapeHtml4() : '';
                        item.major  = entry.containsKey('major')  && entry.get('major')  != null ? String.valueOf(entry.get('major')).unescapeHtml4()  : '';
                        item.school = entry.containsKey('school') && entry.get('school') != null ? String.valueOf(entry.get('school')).unescapeHtml4() : '';
                        item.city   = entry.containsKey('city')   && entry.get('city')   != null ? String.valueOf(entry.get('city')).unescapeHtml4()   : '';
                        item.state  = entry.containsKey('state')  && entry.get('state')  != null ? String.valueOf(entry.get('state')).unescapeHtml4()  : '';
                        String eduSd = entry.containsKey('startDate') && entry.get('startDate') != null ? String.valueOf(entry.get('startDate')) : '';
                        String eduEd = entry.containsKey('endDate')   && entry.get('endDate')   != null ? String.valueOf(entry.get('endDate'))   : '';
                        String fEduSd = formatDateUSA(eduSd);
                        String fEduEd = formatDateUSA(eduEd);
                        item.dateRange = String.isNotBlank(fEduSd) || String.isNotBlank(fEduEd)
                            ? (fEduSd + (String.isNotBlank(fEduEd) ? ' – ' + fEduEd : ''))
                            : '';
                        String gpa = entry.containsKey('gpa') && entry.get('gpa') != null ? String.valueOf(entry.get('gpa')) : '';
                        item.description = String.isNotBlank(gpa) ? 'GPA: ' + gpa : '';
                        item.sortIndex = 999999;
                        this.educationList.add(item);
                    }
                    // Sort education entries: prefer explicit ID order from URL; fallback to text matching
                    if (!eduIdOrder.isEmpty()) {
                        List<Object> rawEduList = (List<Object>) histories.get('educationEntries');
                        for (Integer i = 0; i < this.educationList.size(); i++) {
                            Object rawObj = i < rawEduList.size() ? rawEduList.get(i) : null;
                            String itemId = rawObj != null ? String.valueOf(((Map<String, Object>)rawObj).get('id')) : null;
                            if (String.isNotBlank(itemId) && eduIdOrder.indexOf(itemId) >= 0) {
                                this.educationList.get(i).sortIndex = eduIdOrder.indexOf(itemId);
                            } else {
                                this.educationList.get(i).sortIndex = 999999;
                            }
                        }
                        this.educationList.sort();
                    } else {
                        // Fallback: sort by position in saved educationHistory text
                        // Key must match _buildEducationHistoryText: degree [+ ' in ' + major] + '\n' + school
                        String eduHistText = data.get('educationHistory') != null ? String.valueOf(data.get('educationHistory')) : '';
                        if (String.isNotBlank(eduHistText)) {
                            for (EducationItem item : this.educationList) {
                                String key = item.degree;
                                if (String.isNotBlank(item.major)) key += ' in ' + item.major;
                                if (String.isNotBlank(item.school)) key += '\n' + item.school;
                                Integer idx = String.isNotBlank(key) ? eduHistText.indexOf(key) : -1;
                                if (idx < 0 && String.isNotBlank(item.school)) idx = eduHistText.indexOf(item.school);
                                item.sortIndex = idx >= 0 ? idx : 999999;
                            }
                            this.educationList.sort();
                        }
                    }
                    eduLoaded = true;
                }
            }

            // ── FALLBACK TO OLD TEXT FIELDS ──
            // If no related objects exist, fall back to parsing the old Contact fields
            if (!empLoaded) {
                String rawEmp = data.get('employmentHistory') != null ? String.valueOf(data.get('employmentHistory')) : '';
                if (String.isNotBlank(rawEmp)) this.employmentList = parseEmployment(rawEmp);
            }
            if (!eduLoaded) {
                String rawEdu = data.get('educationHistory')  != null ? String.valueOf(data.get('educationHistory'))  : '';
                if (String.isNotBlank(rawEdu)) this.educationList  = parseEducation(rawEdu);
            }
            if (String.isNotBlank(this.skills)) {
                String clean = stripHtmlAndFormatList(this.skills);
                for (String s : clean.split('[;,|]')) { String t = s.trim(); if (String.isNotBlank(t)) skillsList.add(t); }
            }
            if (String.isNotBlank(this.boardCertifications)) {
                String clean = stripHtmlAndFormatList(this.boardCertifications);
                for (String s : clean.split('[;,]')) { String t = s.trim(); if (String.isNotBlank(t)) certsList.add(t); }
            }
            if (String.isNotBlank(this.languagesSpoken)) {
                String clean = stripHtmlAndFormatList(this.languagesSpoken);
                for (String s : clean.split('[;,]')) { String t = s.trim(); if (String.isNotBlank(t)) langsList.add(t); }
            }

            String resumeDataParam = ApexPages.currentPage().getParameters().get('resumeData');
            if (String.isNotBlank(resumeDataParam)) {
                try {
                    Map<String, Object> pd = (Map<String, Object>) JSON.deserializeUntyped(resumeDataParam);
                    if (pd.containsKey('firstName') && pd.get('firstName') != null) this.firstName = String.valueOf(pd.get('firstName')).trim();
                    if (pd.containsKey('middleName') && pd.get('middleName') != null) this.middleName = String.valueOf(pd.get('middleName')).trim();
                    if (pd.containsKey('lastName')  && pd.get('lastName')  != null) this.lastName  = String.valueOf(pd.get('lastName')).trim();
                    this.fullName = (this.firstName + (String.isNotBlank(this.middleName) ? ' ' + this.middleName : '') + ' ' + this.lastName).trim();
                    if (String.isBlank(this.fullName)) this.fullName = 'Candidate';
                    this.initials = (this.firstName.length() > 0 ? this.firstName.substring(0,1).toUpperCase() : '') + (this.lastName.length() > 0 ? this.lastName.substring(0,1).toUpperCase() : '');
                    if (pd.containsKey('title')  && pd.get('title')  != null) this.title  = String.valueOf(pd.get('title'));
                    if (pd.containsKey('email')  && pd.get('email')  != null) this.email  = String.valueOf(pd.get('email'));
                    if (pd.containsKey('phone')  && pd.get('phone')  != null) this.phone  = String.valueOf(pd.get('phone'));
                    if (pd.containsKey('mobile') && pd.get('mobile') != null) this.mobile = String.valueOf(pd.get('mobile'));
                    if (pd.containsKey('currentLocation') && pd.get('currentLocation') != null) this.currentLocation = String.valueOf(pd.get('currentLocation'));
                    if (pd.containsKey('linkedInUrl')     && pd.get('linkedInUrl')     != null) this.linkedInUrl     = String.valueOf(pd.get('linkedInUrl'));
                    if (pd.containsKey('summary')         && pd.get('summary')         != null) this.summary         = String.valueOf(pd.get('summary')).unescapeHtml4();
                    if (pd.containsKey('skills') && pd.get('skills') != null) {
                        this.skills = String.valueOf(pd.get('skills'));
                        this.skillsList = new List<String>();
                        String clean = stripHtmlAndFormatList(this.skills);
                        for (String s : clean.split('[;,|]')) { String t = s.trim(); if (String.isNotBlank(t)) this.skillsList.add(t); }
                    }
                    if (pd.containsKey('professionalDiscipline') && pd.get('professionalDiscipline') != null) this.professionalDiscipline = String.valueOf(pd.get('professionalDiscipline'));
                    if (pd.containsKey('yearsOfExperience')      && pd.get('yearsOfExperience')      != null) this.yearsOfExperience      = String.valueOf(pd.get('yearsOfExperience'));
                    if (pd.containsKey('boardCertifications') && pd.get('boardCertifications') != null) {
                        this.boardCertifications = String.valueOf(pd.get('boardCertifications'));
                        this.certsList = new List<String>();
                        String clean = stripHtmlAndFormatList(this.boardCertifications);
                        for (String s : clean.split('[;,]')) { String t = s.trim(); if (String.isNotBlank(t)) this.certsList.add(t); }
                    }
                    if (pd.containsKey('languagesSpoken') && pd.get('languagesSpoken') != null) {
                        this.languagesSpoken = String.valueOf(pd.get('languagesSpoken'));
                        this.langsList = new List<String>();
                        String clean = stripHtmlAndFormatList(this.languagesSpoken);
                        for (String s : clean.split('[;,]')) { String t = s.trim(); if (String.isNotBlank(t)) this.langsList.add(t); }
                    }
                    if (pd.containsKey('licenseNumber')           && pd.get('licenseNumber')           != null) this.licenseNumber           = String.valueOf(pd.get('licenseNumber'));
                    if (pd.containsKey('licenseIssuingState')     && pd.get('licenseIssuingState')     != null) this.licenseIssuingState     = String.valueOf(pd.get('licenseIssuingState'));
                    if (pd.containsKey('employmentType')          && pd.get('employmentType')          != null) this.employmentType          = String.valueOf(pd.get('employmentType'));
                    if (pd.containsKey('primarySpecialty')        && pd.get('primarySpecialty')        != null) this.primarySpecialty        = String.valueOf(pd.get('primarySpecialty'));
                    if (pd.containsKey('availabilityStatus')      && pd.get('availabilityStatus')      != null) this.availabilityStatus      = String.valueOf(pd.get('availabilityStatus'));
                    if (pd.containsKey('availableToStart')        && pd.get('availableToStart')        != null) this.availableToStart        = String.valueOf(pd.get('availableToStart'));
                    if (pd.containsKey('statesWillWork')          && pd.get('statesWillWork')          != null) this.statesWillWork          = String.valueOf(pd.get('statesWillWork'));
                    if (pd.containsKey('desiredPay')              && pd.get('desiredPay')              != null) this.desiredPay              = String.valueOf(pd.get('desiredPay'));
                    if (pd.containsKey('recommendation')          && pd.get('recommendation')          != null) this.recommendation          = String.valueOf(pd.get('recommendation'));
                    if (pd.containsKey('mostProudAccomplishment') && pd.get('mostProudAccomplishment') != null) this.mostProudAccomplishment = String.valueOf(pd.get('mostProudAccomplishment'));
                    if (pd.containsKey('employmentHistory') && pd.get('employmentHistory') != null) this.employmentList = parseEmployment(String.valueOf(pd.get('employmentHistory')));
                    if (pd.containsKey('educationHistory')  && pd.get('educationHistory')  != null) this.educationList  = parseEducation(String.valueOf(pd.get('educationHistory')));
                } catch (Exception pdEx) { System.debug('resumeData parse error: ' + pdEx.getMessage()); }
            }

            String hiddenFieldsParam = ApexPages.currentPage().getParameters().get('hiddenFields');
            if (String.isNotBlank(hiddenFieldsParam)) {
                Set<String> h = new Set<String>(hiddenFieldsParam.split(','));
                if (h.contains('email')) this.email = '';
                if (h.contains('phone')) this.phone = '';
                if (h.contains('mobile')) this.mobile = '';
                if (h.contains('title')) this.title = '';
                if (h.contains('summary')) this.summary = '';
                if (h.contains('skills')) { this.skills = ''; this.skillsList.clear(); }
                if (h.contains('boardCertifications')) { this.boardCertifications = ''; this.certsList.clear(); }
                if (h.contains('languagesSpoken')) { this.languagesSpoken = ''; this.langsList.clear(); }
                if (h.contains('linkedInUrl')) this.linkedInUrl = '';
                if (h.contains('currentLocation')) this.currentLocation = '';
                if (h.contains('yearsOfExperience')) this.yearsOfExperience = '';
                if (h.contains('licenseNumber')) this.licenseNumber = '';
                if (h.contains('licenseIssuingState')) this.licenseIssuingState = '';
                if (h.contains('employmentHistory') || h.contains('employmentEntries')) { if (this.employmentList != null) this.employmentList.clear(); }
                if (h.contains('educationHistory')  || h.contains('educationEntries'))  { if (this.educationList  != null) this.educationList.clear();  }
            }

            if (String.isBlank(this.photoUrl)) {
                // Latest Resume Studio photo (File, or an older classic attachment) embedded as a data URL
                this.photoUrl = RspFileService.latestPhotoDataUrl(contactId);
                this.showPhoto = String.isNotBlank(this.photoUrl);
            }
        } catch (Exception e) {
            System.debug('PDF Controller Error: ' + e.getMessage() + ' ' + e.getStackTraceString());
        }
    }

    private void processDescriptionToBullets(String description, List<String> bulletsOut) {
        if (String.isBlank(description)) return;
        String trimmed = description.trim();
        
        // If it contains HTML list tags or paragraphs, treat it as a single Rich Text block.
        // We add inline styles to ensure the PDF engine (Flying Saucer) indents it despite the VF CSS reset.
        if (trimmed.startsWith('<') || trimmed.contains('<ul') || trimmed.contains('<ol') || trimmed.contains('<p')) {
            // Sanitize first (allowlisted tags only, no attributes), then add our own fixed inline styles
            String styledHtml = RspStudioUtils.sanitizeHtml(trimmed).replaceAll('<ul', '<ul style="padding-left: 20px; margin-bottom: 5px;"')
                                       .replaceAll('<ol', '<ol style="padding-left: 20px; margin-bottom: 5px;"')
                                       .replaceAll('<li', '<li style="margin-bottom: 3px;"');
            bulletsOut.add(styledHtml);
            return;
        }

        // Otherwise, process as plain text line-by-line and convert dashed lists to HTML
        Boolean inList = false;
        String htmlStr = '';
        for (String ln : description.split('\n')) {
            String l = ln.trim();
            if (String.isNotBlank(l)) {
                if (l.startsWith('-') || l.startsWith('*')) {
                    if (!inList) {
                        htmlStr += '<ul style="padding-left: 20px; margin-bottom: 5px; list-style-type: disc;">';
                        inList = true;
                    }
                    htmlStr += '<li style="margin-bottom: 3px;">' + l.replaceFirst('^[-*]\\\\s*', '').unescapeHtml4().escapeHtml4() + '</li>';
                } else {
                    if (inList) {
                        htmlStr += '</ul>';
                        inList = false;
                    }
                    htmlStr += '<div style="margin-bottom: 4px;">' + l.unescapeHtml4().escapeHtml4() + '</div>';
                }
            }
        }
        if (inList) {
            htmlStr += '</ul>';
        }
        
        if (String.isNotBlank(htmlStr)) {
            bulletsOut.add(htmlStr);
        }
    }

    private List<EmploymentItem> parseEmployment(String raw) {
        List<EmploymentItem> items = new List<EmploymentItem>();
        if (String.isBlank(raw)) return items;
        for (String block : raw.split('\\n\\s*\\n+')) {
            List<String> lines = block.split('\\n');
            if (lines.isEmpty()) continue;
            EmploymentItem item = new EmploymentItem();
            String titleLine = lines[0].trim();
            if (titleLine.contains(' / ')) {
                List<String> parts = titleLine.split(' / ');
                item.jobTitle = parts[0].trim().unescapeHtml4();
                item.company  = parts.size() > 1 ? parts[1].trim().unescapeHtml4() : '';
                if (item.company.contains(' - ')) item.company = item.company.split(' - ')[0].trim();
            } else if (titleLine.contains(' - ')) {
                List<String> parts = titleLine.split(' - ');
                item.jobTitle = parts[0].trim().unescapeHtml4();
                item.company  = parts.size() > 1 ? parts[1].trim().unescapeHtml4() : '';
            } else { item.jobTitle = titleLine.unescapeHtml4(); }
            if (lines.size() > 1) {
                // Format each date segment in the range (e.g. "2022-03-01 - Present" -> "03/01/2022 - Present")
                String rawRange = lines[1].trim();
                if (rawRange.contains(' - ')) {
                    List<String> rParts = rawRange.split(' - ');
                    item.dateRange = formatDateUSA(rParts[0].trim()) + ' - ' + formatDateUSA(rParts[rParts.size()-1].trim());
                } else {
                    item.dateRange = formatDateUSA(rawRange);
                }
                List<String> rawDescLines = new List<String>();
                for (Integer i = 2; i < lines.size(); i++) {
                    rawDescLines.add(lines[i]);
                }
                processDescriptionToBullets(String.join(rawDescLines, '\n'), item.bullets);
                if (!item.bullets.isEmpty()) item.description = item.bullets[0];
            }
            items.add(item);
        }
        return items;
    }

    private List<EducationItem> parseEducation(String raw) {
        List<EducationItem> items = new List<EducationItem>();
        if (String.isBlank(raw)) return items;
        for (String block : raw.split('\\n\\s*\\n+')) {
            List<String> lines = block.split('\\n');
            if (lines.isEmpty()) continue;
            EducationItem item = new EducationItem();
            item.degree = lines[0].trim().unescapeHtml4();
            if (lines.size() > 1) {
                String l1 = lines[1].trim();
                if (lines.size() > 2) {
                    item.school = l1.unescapeHtml4();
                    String dateLine = lines[2].trim();
                    if (dateLine.contains('|')) {
                        item.dateRange = dateLine.split('\\|')[0].trim();
                    } else {
                        item.dateRange = dateLine;
                    }
                    if (item.dateRange.contains(' - ')) {
                        List<String> dParts = item.dateRange.split(' - ');
                        item.dateRange = formatDateUSA(dParts[0].trim()) + ' - ' + formatDateUSA(dParts[dParts.size()-1].trim());
                    } else {
                        item.dateRange = formatDateUSA(item.dateRange);
                    }
                } else {
                    if (l1.contains(' - ')) {
                        List<String> parts = l1.split(' - ');
                        item.school = parts[0].trim().unescapeHtml4();
                        if (parts.size() >= 3) {
                            item.dateRange = formatDateUSA(parts[1].trim()) + ' - ' + formatDateUSA(parts[parts.size()-1].trim());
                        } else {
                            item.dateRange = formatDateUSA(parts[1].trim());
                        }
                    } else if (l1.contains('-') && !l1.startsWith('-')) {
                        Integer lastHyphen = l1.lastIndexOf('-');
                        item.school = l1.substring(0, lastHyphen).trim().unescapeHtml4();
                        item.dateRange = formatDateUSA(l1.substring(lastHyphen + 1).trim());
                    } else {
                        item.school = l1.unescapeHtml4();
                    }
                }
            }
            items.add(item);
        }
        return items;
    }

    // Returns true if 'day' is the last day of 'month'/'year'
    private static Boolean isLastDayOfMonth(Integer day, Integer month, Integer year) {
        Integer lastDay;
        if (month == 2) {
            Boolean isLeap = (Math.mod(year, 4) == 0 && (Math.mod(year, 100) != 0 || Math.mod(year, 400) == 0));
            lastDay = isLeap ? 29 : 28;
        } else if (month == 4 || month == 6 || month == 9 || month == 11) {
            lastDay = 30;
        } else {
            lastDay = 31;
        }
        return day == lastDay;
    }

    // Converts YYYY-MM-DD or YYYY-MM to MM/YYYY or MM/DD/YYYY
    // Hides day when it is '01' (start-date default) OR last day of month (end-date default)
    private static String formatDateUSA(String raw) {
        if (String.isBlank(raw)) return '';
        String t = raw.trim();
        if (t.equalsIgnoreCase('Present') || t.equalsIgnoreCase('Current')) return t;
        // YYYY-MM-DD -> MM/YYYY (if day=01 or last day) or MM/DD/YYYY
        if (t.length() == 10 && t.substring(4,5) == '-' && t.substring(7,8) == '-') {
            Integer year  = Integer.valueOf(t.substring(0,4));
            Integer month = Integer.valueOf(t.substring(5,7));
            Integer day   = Integer.valueOf(t.substring(8,10));
            if (day == 1 || isLastDayOfMonth(day, month, year)) {
                return t.substring(5,7) + '/' + t.substring(0,4);
            }
            return t.substring(5,7) + '/' + t.substring(8,10) + '/' + t.substring(0,4);
        }
        // YYYY-MM -> MM/YYYY
        if (t.length() == 7 && t.substring(4,5) == '-') {
            return t.substring(5,7) + '/' + t.substring(0,4);
        }
        // Already stored as MM/DD/YYYY -> strip day if 01 or last day
        if (t.length() == 10 && t.substring(2,3) == '/' && t.substring(5,6) == '/') {
            Integer month2 = Integer.valueOf(t.substring(0,2));
            Integer day2   = Integer.valueOf(t.substring(3,5));
            Integer year2  = Integer.valueOf(t.substring(6,10));
            if (day2 == 1 || isLastDayOfMonth(day2, month2, year2)) {
                return t.substring(0,2) + '/' + t.substring(6,10);
            }
        }
        return t;
    }

    private static String stripHtmlAndFormatList(String input) {
        if (String.isBlank(input)) return '';
        // Replace closing block tags and line breaks with commas to preserve separation
        String s = input.replaceAll('(?i)</p>|</li>|<br\\s*/?>', ',');
        // Strip all remaining HTML tags
        s = s.replaceAll('<[^>]+>', ' ');
        return s.unescapeHtml4();
    }

    global with sharing class EmploymentItem implements Comparable {
        global String jobTitle    { get; set; }
        global String company     { get; set; }
        global String dateRange   { get; set; }
        global String city        { get; set; }
        global String state       { get; set; }
        global String description { get; set; }
        global List<String> bullets { get; set; }
        global Integer sortIndex  { get; set; }
        global EmploymentItem() { bullets = new List<String>(); sortIndex = 999999; }
        global Integer compareTo(Object other) {
            EmploymentItem o = (EmploymentItem) other;
            return this.sortIndex - o.sortIndex;
        }
    }

    global with sharing class EducationItem implements Comparable {
        global String degree      { get; set; }
        global String major       { get; set; }
        global String school      { get; set; }
        global String dateRange   { get; set; }
        global String city        { get; set; }
        global String state       { get; set; }
        global String description { get; set; }
        /** Description rendered with escape="false": sanitized to allowlisted formatting tags only. */
        public String safeDescription { get { return RspStudioUtils.sanitizeHtml(description); } }
        global Integer sortIndex  { get; set; }
        global EducationItem() { description = ''; sortIndex = 999999; major = ''; }
        global Integer compareTo(Object other) {
            EducationItem o = (EducationItem) other;
            return this.sortIndex - o.sortIndex;
        }
    }

    global with sharing class AdditionalField {
        global String label { get; set; }
        global String value { get; set; }
        global AdditionalField(String l, String v) {
            this.label = l;
            this.value = v;
        }
    }
}