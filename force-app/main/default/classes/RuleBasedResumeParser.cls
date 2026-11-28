/**
 * RuleBasedResumeParser
 *
 * Parses resume plain text WITHOUT any AI / external callout. It uses regular
 * expressions, section-heading dictionaries and keyword lists, and returns a
 * JSON structure that Resume_Parser_Mapping__mdt, buildContact() and
 * createDynamicChildRecords() map onto Salesforce records.
 *
 * Limitations: needs selectable text (DOCX or text-based PDF). Scanned PDFs and
 * images contain no text and cannot be parsed without OCR.
 */
public with sharing class RuleBasedResumeParser {

    public static final String MODEL_NAME   = 'rule-based-v1';
    public static final String NO_TEXT_MESSAGE =
        'The resume parser could not read any text from this file. ' +
        'Scanned PDFs and images have no selectable text - please upload a DOCX or a text-based PDF.';

    // ════════════════════════════════════════════════════════════════════════
    // Public API
    // ════════════════════════════════════════════════════════════════════════

    /** Returns the text to parse: text extracted in the browser, else DOCX/TXT decoded server-side. */
    public static String resolveText(String fileBase64, String mimeType, String fileName, String extractedText) {
        if (String.isNotBlank(extractedText)) return extractedText;
        if (String.isBlank(fileBase64)) return null;
        String lowerName = fileName == null ? '' : fileName.toLowerCase();
        String lowerMime = mimeType == null ? '' : mimeType.toLowerCase();
        try {
            Blob fileBlob = EncodingUtil.base64Decode(fileBase64);
            if (lowerName.endsWith('.docx') || lowerMime.contains('wordprocessingml')) {
                String t = DocxParser.extractText(fileBlob);
                return (String.isBlank(t) || t.startsWith('Error parsing DOCX')) ? null : t;
            }
            if (lowerName.endsWith('.html') || lowerName.endsWith('.htm') || lowerMime.contains('html')) {
                return fileBlob.toString()
                    .replaceAll('(?is)<(script|style)[^>]*>.*?</\\1>', ' ')
                    .replaceAll('(?i)<br\\s*/?>|</(p|div|li|h[1-6]|tr)>', '\n')
                    .replaceAll('<[^>]+>', ' ')
                    .replace('&nbsp;', ' ').replace('&amp;', '&').replace('&lt;', '<').replace('&gt;', '>');
            }
            if (lowerName.endsWith('.txt') || lowerMime.startsWith('text/')) {
                return fileBlob.toString();
            }
        } catch (Exception e) {
            System.debug('RuleBasedResumeParser.resolveText: ' + e.getMessage());
        }
        return null;
    }

    /** Parses text and returns JSON; throws a user-friendly error when there is no text. */
    public static String parseOrThrow(String text) {
        if (String.isBlank(text) || String.isBlank(text.replaceAll('[^A-Za-z]', ''))) {
            AuraHandledException ex = new AuraHandledException(NO_TEXT_MESSAGE);
            ex.setMessage(NO_TEXT_MESSAGE);
            throw ex;
        }
        return JSON.serialize(parse(text));
    }

    public static Map<String, Object> parse(String text) {
        List<Line> lines = toLines(text);
        // DD/MM/YYYY resumes: decided once per document from any date whose first number can't be a month.
        // Checked on the normalised lines (dates are only interpreted later, in normalizeDate).
        dayFirst = false;
        for (Line l : lines) {
            if (DAY_FIRST_P.matcher(l.text).find()) { dayFirst = true; break; }
        }
        Map<String, List<Line>> sections = splitSections(lines);
        moveReferenceLines(sections);

        Map<String, Object> personal = parsePersonalInfo(lines, sections);

        List<Line> expLines = sections.get('experience');
        if (expLines.isEmpty()) expLines = sections.get('header'); // resumes without headings
        List<Map<String, Object>> jobs = parseExperience(expLines);

        List<Map<String, Object>> education = parseEducation(sections.get('education'));
        Map<String, Object> skills = parseSkills(sections.get('skills'));
        List<Map<String, Object>> certs = parseCertifications(sections.get('certifications'), lines);

        String currentTitle = null;
        String currentCompany = null;
        Map<String, Object> currentJob = null;
        for (Map<String, Object> j : jobs) {
            if (j.get('isCurrent') == true) { currentJob = j; break; }
        }
        if (currentJob == null && !jobs.isEmpty()) currentJob = jobs[0];
        if (currentJob != null) {
            currentTitle = (String) currentJob.get('title');
            currentCompany = (String) currentJob.get('company');
        }
        Integer years = totalYears(jobs);
        String summary = joinLines(sections.get('summary'));

        Map<String, Object> result = new Map<String, Object>();
        result.put('personalInfo', personal);
        result.put('candidateAiSummary', buildSummary(personal, currentTitle, currentCompany, years, skills));
        result.put('summary', summary);
        result.put('currentJobTitle', currentTitle);
        result.put('currentCompany', currentCompany);
        result.put('totalExperienceYears', years);
        result.put('availabilityStatus', null);
        result.put('expectedSalary', null);
        result.put('currentSalary', null);
        result.put('noticePeriod', null);
        result.put('preferredDepartment', null);
        result.put('specialization', findSpecializations(lines));
        result.put('skills', skills);
        result.put('workExperience', jobs);
        result.put('education', education);
        result.put('certifications', certs);
        result.put('projects', parseProjects(sections.get('projects')));
        result.put('publications', lineTexts(sections.get('publications')));
        result.put('awards', lineTexts(sections.get('awards')));
        result.put('languages', parseLanguages(sections.get('languages')));
        result.put('volunteerWork', lineTexts(sections.get('volunteer')));
        result.put('references', parseReferences(sections.get('references')));
        return result;
    }

    // ════════════════════════════════════════════════════════════════════════
    // Derived keys (any provider): extra JSON keys that org mappings commonly use
    // ════════════════════════════════════════════════════════════════════════

    /**
     * Adds keys built from the standard parse result, for both AI and rule-based output, without
     * overwriting values a provider already returned:
     *   previousEmployers, previousTitles, employmentSummaryText, educationSummaryText,
     *   education[].eduEndDate / eduCity / eduState, workExperience[].empCity / empState
     */
    public static void addDerivedFields(Map<String, Object> data) {
        if (data == null) return;
        try {
            List<Object> jobs = data.get('workExperience') instanceof List<Object> ? (List<Object>) data.get('workExperience') : new List<Object>();
            List<Object> edus = data.get('education') instanceof List<Object> ? (List<Object>) data.get('education') : new List<Object>();

            List<String> employers = new List<String>(), titles = new List<String>(), jobLines = new List<String>();
            Set<String> seenEmp = new Set<String>(), seenTitle = new Set<String>();
            Boolean anyCurrent = false;
            for (Object o : jobs) {
                if (o instanceof Map<String, Object> && ((Map<String, Object>) o).get('isCurrent') == true) anyCurrent = true;
            }
            for (Object o : jobs) {
                if (!(o instanceof Map<String, Object>)) continue;
                Map<String, Object> j = (Map<String, Object>) o;
                String company = str(j.get('company')), title = str(j.get('title'));
                putIfBlank(j, 'empCity', str(j.get('city')));
                putIfBlank(j, 'empState', str(j.get('state')));
                // "Previous" = every job except the current one (all jobs when none is marked current)
                if (!(anyCurrent && j.get('isCurrent') == true)) {
                    if (company != null && seenEmp.add(company.toLowerCase())) employers.add(company);
                    if (title != null && seenTitle.add(title.toLowerCase())) titles.add(title);
                }
                String line = joinNonBlank(new List<String>{ title, company }, ' - ');
                String loc = str(j.get('location'));
                if (loc != null) line = joinNonBlank(new List<String>{ line, loc }, ', ');
                String range = joinNonBlank(new List<String>{ str(j.get('startDate')), str(j.get('endDate')) }, ' - ');
                if (range != null) line = (line == null ? '' : line + ' ') + '(' + range + ')';
                if (line != null) jobLines.add(line);
            }
            putIfBlank(data, 'previousEmployers', employers.isEmpty() ? null : String.join(employers, ', '));
            putIfBlank(data, 'previousTitles', titles.isEmpty() ? null : String.join(titles, ', '));
            putIfBlank(data, 'employmentSummaryText', jobLines.isEmpty() ? null : String.join(jobLines, '\n'));

            List<String> eduLines = new List<String>();
            for (Object o : edus) {
                if (!(o instanceof Map<String, Object>)) continue;
                Map<String, Object> e = (Map<String, Object>) o;
                putIfBlank(e, 'eduEndDate', str(e.get('endYear')));
                putIfBlank(e, 'eduCity', str(e.get('city')));
                putIfBlank(e, 'eduState', str(e.get('state')));
                String degree = str(e.get('degree')), field = str(e.get('field'));
                String head = degree;
                if (field != null && (degree == null || !degree.containsIgnoreCase(field))) {
                    head = degree == null ? field : degree + ' in ' + field;
                }
                String line = joinNonBlank(new List<String>{ head, str(e.get('institution')) }, ' - ');
                String range = joinNonBlank(new List<String>{ str(e.get('startYear')), str(e.get('endYear')) }, ' - ');
                if (range != null) line = (line == null ? '' : line + ' ') + '(' + range + ')';
                if (line != null) eduLines.add(line);
            }
            putIfBlank(data, 'educationSummaryText', eduLines.isEmpty() ? null : String.join(eduLines, '\n'));
        } catch (Exception ex) {
            System.debug('addDerivedFields skipped: ' + ex.getMessage()); // never block a parse
        }
    }

    /** Same as addDerivedFields, for a JSON string; returns the input unchanged if it is not a JSON object. */
    public static String addDerivedFields(String json) {
        if (String.isBlank(json)) return json;
        try {
            Map<String, Object> data = (Map<String, Object>) System.JSON.deserializeUntyped(json);
            addDerivedFields(data);
            return System.JSON.serialize(data);
        } catch (Exception ex) {
            return json;
        }
    }

    private static String str(Object o) {
        if (o == null) return null;
        String s = String.valueOf(o).trim();
        return String.isBlank(s) || s == 'null' ? null : s;
    }

    private static void putIfBlank(Map<String, Object> m, String key, String value) {
        if (value != null && str(m.get(key)) == null) m.put(key, value);
    }

    private static String joinNonBlank(List<String> parts, String sep) {
        List<String> kept = new List<String>();
        for (String p : parts) if (String.isNotBlank(p)) kept.add(p);
        return kept.isEmpty() ? null : String.join(kept, sep);
    }

    // ════════════════════════════════════════════════════════════════════════
    // Text → lines → sections
    // ════════════════════════════════════════════════════════════════════════

    private class Line {
        String text;
        Boolean bullet;
        Line(String text, Boolean bullet) { this.text = text; this.bullet = bullet; }
    }

    private class Heading {
        String key;
        String rest;
        Heading(String key, String rest) { this.key = key; this.rest = rest; }
    }

    private static final String BULLET_CHARS =
        '\\u2022\\u25CF\\u25AA\\u25A0\\u25E6\\u2023\\u2043\\u2219\\u27A2\\u2713\\u2714\\u00B7\\uF0B7\\uF0A7\\uF076\\uF0D8\\uF0FC';
    private static final Pattern BULLET_P = Pattern.compile(
        '^(?:[' + BULLET_CHARS + ']+\\s*|[\\-*>o+\\u2013\\u2014]\\s+)');
    private static final Pattern DIVIDER_P = Pattern.compile('^[\\-_=*~.\\s]{3,}$');
    private static final Pattern GLUED_HEADING_P = Pattern.compile('^([A-Z]{4,}(?: [A-Z&]{2,})*)([A-Z][a-z].*)$');

    private static List<Line> toLines(String text) {
        List<Line> out = new List<Line>();
        if (String.isBlank(text)) return out;
        String t = text.replaceAll('\\r\\n?', '\n')
                       .replaceAll('\\t', '   ')
                       .replaceAll('[\\u00A0\\u2007\\u202F\\u200B]', ' ');
        // "August-December 2024" → "August 2024 - December 2024"
        t = MONTH_MONTH_YEAR_P.matcher(t).replaceAll('$1 $3 - $2 $3');
        for (String raw : joinBrokenRanges(splitColumnSections(t.split('\n')))) {
            String s = raw.trim();
            if (String.isBlank(s) || DIVIDER_P.matcher(s).matches()) continue;
            // Table layouts can glue a heading to the next cell: "EDUCATIONEmory & Henry College"
            Matcher gm = GLUED_HEADING_P.matcher(s);
            if (gm.matches() && HEADINGS.containsKey(normHeading(gm.group(1)))) {
                out.add(new Line(gm.group(1), false));
                s = gm.group(2);
            }
            Boolean bullet = false;
            Matcher bm = BULLET_P.matcher(s);
            if (bm.find()) {
                bullet = true;
                s = s.substring(bm.end()).trim();
            }
            if (String.isNotBlank(s)) out.add(new Line(s, bullet));
        }
        return out;
    }

    private static final Pattern COLUMN_GAP_P = Pattern.compile('\\s{3,}');
    // "• Left item • Right item" or "Master of Social Work • Hospice Care Pathways • Palliative Plans":
    // OCR joined a left-column line and a right-column bullet list with a single space
    private static final Pattern MIDLINE_BULLET_P = Pattern.compile('^(.*?\\S)\\s+([\\u2022\\u00B7]\\s.+)$');

    /**
     * Two-column layouts read row by row (OCR, some PDFs) put two sections side by side:
     * "EDUCATION        SKILLS & LICENSE". From such a heading row until the next full-width heading,
     * the left parts are emitted first and then the right parts, so each section stays together.
     */
    private static List<String> splitColumnSections(List<String> raw) {
        List<String> out = new List<String>();
        Integer i = 0;
        while (i < raw.size()) {
            List<String> heads = COLUMN_GAP_P.split(raw[i].trim());
            if (!(heads.size() == 2 && isColumnHeading(heads[0]) && isColumnHeading(heads[1]))) {
                out.add(raw[i]);
                i++;
                continue;
            }
            List<String> left = new List<String>{ heads[0] };
            List<String> right = new List<String>{ heads[1] };
            i++;
            while (i < raw.size()) {
                String r = raw[i].trim();
                if (String.isBlank(r)) { i++; continue; }
                List<String> parts = COLUMN_GAP_P.split(r);
                if (parts.size() == 2 && isColumnHeading(parts[0]) && isColumnHeading(parts[1])) break;
                if (parts.size() == 1 && isColumnHeading(r)) break;
                if (parts.size() >= 2) {
                    left.add(parts[0]);
                    parts.remove(0);
                    right.add(String.join(parts, ' '));
                } else {
                    Matcher bm = MIDLINE_BULLET_P.matcher(r);
                    if (bm.matches()) { left.add(bm.group(1)); right.add(bm.group(2)); }
                    else left.add(r);
                }
                i++;
            }
            out.addAll(left);
            out.addAll(right);
        }
        return out;
    }

    private static Boolean isColumnHeading(String s) {
        String letters = s.replaceAll('[^A-Za-z]', '');
        return letters.length() > 3 && letters.isAllUpperCase() && wordCount(s) <= 5 && headingKey(s, true) != null;
    }

    /** "UNIVERSITY OF X | 2011 -" + "2015" → one line, so the date range stays whole. */
    private static List<String> joinBrokenRanges(List<String> raw) {
        List<String> out = new List<String>();
        for (Integer i = 0; i < raw.size(); i++) {
            String cur = raw[i];
            if (Pattern.matches('(?is).*\\b(?:19|20)\\d{2}\\s*[\\-\\u2013\\u2014]\\s*$', cur)) {
                Integer j = i + 1;
                while (j < raw.size() && String.isBlank(raw[j])) j++;
                if (j < raw.size() && Pattern.matches('(?i)^\\s*(?:(?:19|20)\\d{2}|present|current)\\b.*', raw[j])) {
                    out.add(cur.trim() + ' ' + raw[j].trim());
                    i = j;
                    continue;
                }
            }
            // "BOSTON COLLEGE | 2015 Assessment, Wound Care" + "-2017": OCR moved the end of the range to its own line
            Matcher tail = BROKEN_RANGE_END_P.matcher(cur);
            if (tail.matches() && !out.isEmpty()) {
                Integer k = out.size() - 1;
                while (k > 0 && String.isBlank(out[k])) k--;
                String prev = out[k];
                Matcher y = LAST_YEAR_P.matcher(prev);
                Integer yEnd = -1;
                while (y.find()) yEnd = y.end();
                if (yEnd > 0 && !RANGE_P.matcher(prev).find()) {
                    out[k] = prev.substring(0, yEnd) + ' - ' + tail.group(1) + prev.substring(yEnd);
                    if (String.isNotBlank(tail.group(2))) out.add(tail.group(2).trim());
                    continue;
                }
            }
            out.add(cur);
        }
        return out;
    }

    private static final Pattern BROKEN_RANGE_END_P = Pattern.compile(
        '(?i)^\\s*[\\-\\u2013\\u2014]\\s*((?:19|20)\\d{2}|present|current)\\b(.*)$');
    private static final Pattern LAST_YEAR_P = Pattern.compile('(?<![\\d/.\\-])(?:19|20)\\d{2}(?![\\d/.])');

    private static final List<String> SECTION_KEYS = new List<String>{
        'header', 'summary', 'experience', 'education', 'skills', 'certifications', 'projects',
        'awards', 'languages', 'volunteer', 'references', 'publications', 'other'
    };

    private static final Map<String, String> HEADINGS = new Map<String, String>{
        'summary' => 'summary', 'professional summary' => 'summary', 'career summary' => 'summary',
        'executive summary' => 'summary', 'profile' => 'summary', 'professional profile' => 'summary',
        'personal profile' => 'summary', 'objective' => 'summary', 'career objective' => 'summary',
        'professional objective' => 'summary', 'about me' => 'summary', 'overview' => 'summary',
        'professional overview' => 'summary', 'summary of qualifications' => 'summary',
        'qualifications summary' => 'summary', 'clinical summary' => 'summary',

        'experience' => 'experience', 'work experience' => 'experience', 'professional experience' => 'experience',
        'employment history' => 'experience', 'employment' => 'experience', 'work history' => 'experience',
        'career history' => 'experience', 'relevant experience' => 'experience', 'clinical experience' => 'experience',
        'nursing experience' => 'experience', 'professional background' => 'experience',
        'employment experience' => 'experience', 'professional history' => 'experience',
        'work experience summary' => 'experience', 'experience summary' => 'experience',
        'relevant work experience' => 'experience', 'healthcare experience' => 'experience',

        'education' => 'education', 'education and training' => 'education', 'academic background' => 'education',
        'academic qualifications' => 'education', 'educational background' => 'education',
        'educational qualifications' => 'education', 'academics' => 'education',
        'education and certifications' => 'education', 'academic history' => 'education',

        'skills' => 'skills', 'technical skills' => 'skills', 'core competencies' => 'skills', 'key skills' => 'skills',
        'competencies' => 'skills', 'areas of expertise' => 'skills', 'clinical skills' => 'skills',
        'skills summary' => 'skills', 'core skills' => 'skills', 'expertise' => 'skills',
        'professional skills' => 'skills', 'skills and abilities' => 'skills', 'computer skills' => 'skills',
        'strengths' => 'skills', 'key competencies' => 'skills', 'skill set' => 'skills', 'skillset' => 'skills',
        'technical proficiencies' => 'skills', 'emr systems' => 'skills', 'emr experience' => 'skills',
        'charting systems' => 'skills', 'additional skills' => 'skills', 'skills and qualifications' => 'skills',

        'certifications' => 'certifications', 'certification' => 'certifications', 'certificates' => 'certifications',
        'licenses' => 'certifications', 'license' => 'certifications', 'licensure' => 'certifications',
        'licenses and certifications' => 'certifications', 'certifications and licenses' => 'certifications',
        'licensure and certifications' => 'certifications', 'certifications and licensure' => 'certifications',
        'license and certifications' => 'certifications', 'credentials' => 'certifications',
        'professional certifications' => 'certifications', 'professional licenses' => 'certifications',

        'projects' => 'projects', 'key projects' => 'projects', 'academic projects' => 'projects',
        'personal projects' => 'projects', 'project experience' => 'projects',

        'awards' => 'awards', 'honors' => 'awards', 'honors and awards' => 'awards', 'awards and honors' => 'awards',
        'achievements' => 'awards', 'accomplishments' => 'awards', 'awards and recognition' => 'awards',
        'recognition' => 'awards',

        'languages' => 'languages', 'language skills' => 'languages', 'language' => 'languages',

        'volunteer' => 'volunteer', 'volunteer experience' => 'volunteer', 'volunteer work' => 'volunteer',
        'community service' => 'volunteer', 'community involvement' => 'volunteer', 'volunteering' => 'volunteer',

        'references' => 'references', 'professional references' => 'references',

        'publications' => 'publications', 'publications and presentations' => 'publications',

        'contact' => 'header', 'contact information' => 'header', 'contact info' => 'header',
        'personal information' => 'header', 'personal details' => 'header',

        'professional memberships' => 'other', 'memberships' => 'other', 'affiliations' => 'other',
        'professional affiliations' => 'other', 'interests' => 'other', 'hobbies' => 'other',
        'additional information' => 'other', 'activities' => 'other', 'extracurricular' => 'other',
        'extracurricular activities' => 'other', 'extra curricular activities' => 'other',
        'co curricular activities' => 'other', 'coursework' => 'other', 'relevant coursework' => 'other',
        'positions of responsibility' => 'other', 'leadership' => 'other', 'leadership experience' => 'other',
        'declaration' => 'other', 'hobbies and interests' => 'other', 'personal interests' => 'other',
        'trainings' => 'other', 'training' => 'other', 'internships' => 'experience', 'internship' => 'experience',
        'technical skills and tools' => 'skills', 'tools and technologies' => 'skills', 'tech stack' => 'skills',
        'healthcare software' => 'skills', 'software' => 'skills', 'proficient in' => 'skills',
        'technical skill set' => 'skills', 'technical skillset' => 'skills', 'technical skills set' => 'skills',
        'skills and license' => 'skills', 'skills and licenses' => 'skills', 'skills and certifications' => 'skills',
        'skills and certification' => 'skills', 'skills and licensure' => 'skills', 'skills and tools' => 'skills',
        'skills and languages' => 'skills', 'skills and interests' => 'skills', 'skills and expertise' => 'skills',
        'it skills' => 'skills', 'technical expertise' => 'skills', 'technology stack' => 'skills',
        'software proficiency' => 'skills', 'technical proficiency' => 'skills',
        'education and certification' => 'education', 'education and licensure' => 'education',
        'memberships and affiliations' => 'other', 'affiliations and memberships' => 'other',
        'related experience' => 'experience', 'fieldwork experience' => 'experience',
        'clinical rotations' => 'other', 'clinical affiliations' => 'other', 'personal' => 'other',
        'volunteer hours' => 'volunteer', 'volunteer activities' => 'volunteer', 'volunteer service' => 'volunteer',
        'volunteer services' => 'volunteer', 'volunteer and community service' => 'volunteer',
        'continuing education' => 'certifications', 'professional development' => 'certifications',
        'awards and accreditations' => 'awards', 'accreditations' => 'awards', 'honors and achievements' => 'awards'
    };

    /** Last word of a short heading-styled line → section, e.g. "Core Technical & Delivery Skills". */
    private static final Map<String, String> HEADING_SUFFIXES = new Map<String, String>{
        'skills' => 'skills', 'competencies' => 'skills', 'proficiencies' => 'skills', 'software' => 'skills',
        'experience' => 'experience', 'education' => 'education', 'certifications' => 'certifications',
        'certification' => 'certifications', 'licenses' => 'certifications', 'licensure' => 'certifications',
        'license' => 'certifications', 'licences' => 'certifications', 'honors' => 'awards', 'honours' => 'awards',
        'summary' => 'summary', 'profile' => 'summary', 'objective' => 'summary', 'projects' => 'projects',
        'references' => 'references', 'awards' => 'awards', 'publications' => 'publications', 'accreditations' => 'awards',
        'languages' => 'languages'
    };
    private static final Set<String> SMALL_WORDS = new Set<String>{ 'and', 'of', 'the', 'in', 'for', 'to', 'with' };

    private static String normHeading(String s) {
        return s.toLowerCase()
                .replaceAll('[&/+]', ' and ')
                .replaceAll('[^a-z ]', ' ')
                .normalizeSpace();
    }

    private static Heading detectHeading(Line l) {
        if (l.bullet) return null;
        String s = l.text;

        // Inline heading, e.g. "Skills: CPR, IV therapy"
        Integer colon = s.indexOf(':');
        if (colon > 0 && colon < 45) {
            String rest = s.substring(colon + 1).trim();
            String key = headingKey(s.substring(0, colon), String.isBlank(rest));
            if (key != null && (key != 'experience' || String.isBlank(rest))) {
                return new Heading(key, String.isBlank(rest) ? null : rest);
            }
        }
        if (s.length() > 50) return null;
        String key = headingKey(s, true);
        return key == null ? null : new Heading(key, null);
    }

    /**
     * Exact heading match; otherwise, for heading-styled lines (ALL CAPS or Title Case), a known last word
     * ("Salesforce Skills") or, for ALL CAPS, a known start of 2+ words ("CLINICAL ROTATIONS- FULL TIME").
     */
    private static String headingKey(String raw, Boolean fuzzy) {
        String n = normHeading(raw);
        if (String.isBlank(n)) return null;
        // Letter-spaced headings, e.g. "E X P E R I E N C E"
        if (Pattern.matches('^([a-z] )+[a-z]$', n)) n = n.replace(' ', '');
        List<String> words = n.split(' ');
        if (words.size() > 5) return null;
        String key = HEADINGS.get(n);
        if (key != null || !fuzzy) return key;
        if (raw.replaceAll('[^0-9]', '').length() > 0) return null;
        String letters = raw.replaceAll('[^A-Za-z]', '');
        Boolean allCaps = letters.length() > 3 && letters.isAllUpperCase();
        if (!allCaps && !isTitleCase(raw)) return null;
        key = HEADING_SUFFIXES.get(words[words.size() - 1]);
        if (key != null) return key;
        if (allCaps) {
            for (Integer k = words.size() - 1; k >= 2; k--) {
                List<String> prefix = new List<String>();
                for (Integer i = 0; i < k; i++) prefix.add(words[i]);
                key = HEADINGS.get(String.join(prefix, ' '));
                if (key != null) return key;
            }
        }
        return null;
    }

    private static Boolean isTitleCase(String raw) {
        for (String w : raw.trim().split('\\s+')) {
            String letters = w.replaceAll('[^A-Za-z]', '');
            if (letters.length() == 0 || SMALL_WORDS.contains(letters.toLowerCase())) continue;
            if (!letters.left(1).isAllUpperCase()) return false;
        }
        return true;
    }

    private static Map<String, List<Line>> splitSections(List<Line> lines) {
        Map<String, List<Line>> out = new Map<String, List<Line>>();
        for (String k : SECTION_KEYS) out.put(k, new List<Line>());
        String current = 'header';
        for (Line l : lines) {
            Heading h = detectHeading(l);
            if (h != null && h.rest != null && current == 'skills') {
                if (h.key == 'certifications' || h.key == 'other') {
                    // "License: NC PA License #123" → certifications; "Coursework: Chemistry" is not a skill
                    out.get(h.key).add(new Line(h.rest, false));
                    continue;
                }
                h = null; // "Languages: Java, C++" inside a skills section is a skill group, not a new section
            }
            if (h != null) {
                // An inline "Skills: Epic, Cerner" inside a job or school entry adds to that section
                // without ending the experience/education section.
                Boolean keepCurrent = h.rest != null && (current == 'experience' || current == 'education');
                if (h.rest != null) out.get(h.key).add(new Line(h.rest, false));
                if (!keepCurrent) current = h.key;
                continue;
            }
            out.get(current).add(l);
        }
        return out;
    }

    /** "DR. PATRICIA REES - Columbia Dental / Director | P: 212-555-8392 | E:" - another person's contact line. */
    private static final Pattern REFERENCE_LINE_P = Pattern.compile(
        '^(?:(?i:dr|mr|mrs|ms|prof)\\.?\\s+)?[A-Z][A-Za-z\'\\-]+(?:\\s+[A-Z]\\.?)?\\s+[A-Z][A-Za-z\'\\-]+' +
        '(?:,\\s*[A-Z][A-Za-z.]{1,6})?\\s*(?:-|\\u2013|\\u2014|\\|)\\s+.*' +
        '(?:\\b(?i:p|ph|phone|tel|e|email)\\s*:|\\(?\\d{3}\\)?[\\s.\\-]\\d{3}[\\s.\\-]\\d{4})');
    private static final Pattern CONTACT_ONLY_P = Pattern.compile(
        '^(?:[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}|\\+?[\\d()\\s.\\-]{10,})$');

    /**
     * Two-column and OCR layouts can drop a reference into another section (e.g. Awards).
     * Those lines move to References so they are not read as awards or as the candidate's own phone/email.
     */
    private static void moveReferenceLines(Map<String, List<Line>> sections) {
        List<Line> refs = sections.get('references');
        for (String key : new List<String>(sections.keySet())) {
            if (key == 'header' || key == 'references') continue;
            List<Line> kept = new List<Line>();
            Boolean prevRef = false;
            for (Line l : sections.get(key)) {
                Boolean isRef = REFERENCE_LINE_P.matcher(l.text).find()
                    || (prevRef && CONTACT_ONLY_P.matcher(l.text.trim()).matches());
                if (isRef) refs.add(l);
                else kept.add(l);
                prevRef = isRef;
            }
            sections.put(key, kept);
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // Personal information
    // ════════════════════════════════════════════════════════════════════════

    private static final Pattern EMAIL_P = Pattern.compile('[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}');
    private static final Pattern PHONE_P = Pattern.compile(
        '(?<![\\d])(?:\\+\\d{1,3}[\\s.\\-]?)?\\(?\\d{3,5}\\)?[\\s.\\-]?\\d{3,5}(?:[\\s.\\-]?\\d{3,5})?(?![\\d])');
    private static final Pattern LINKEDIN_P = Pattern.compile('(?i)(?:https?://)?(?:[a-z]{2,3}\\.)?linkedin\\.com/[A-Za-z0-9_\\-/%.]+');
    private static final Pattern GITHUB_P = Pattern.compile('(?i)(?:https?://)?(?:www\\.)?github\\.com/[A-Za-z0-9_\\-/.]+');
    private static final Pattern URL_P = Pattern.compile('(?i)(?:https?://|www\\.)[A-Za-z0-9.\\-]+\\.[a-z]{2,}(?:/[^\\s,;|)]*)?');

    private static final Map<String, String> US_STATES = new Map<String, String>{
        'AL' => 'Alabama', 'AK' => 'Alaska', 'AZ' => 'Arizona', 'AR' => 'Arkansas', 'CA' => 'California',
        'CO' => 'Colorado', 'CT' => 'Connecticut', 'DE' => 'Delaware', 'FL' => 'Florida', 'GA' => 'Georgia',
        'HI' => 'Hawaii', 'ID' => 'Idaho', 'IL' => 'Illinois', 'IN' => 'Indiana', 'IA' => 'Iowa',
        'KS' => 'Kansas', 'KY' => 'Kentucky', 'LA' => 'Louisiana', 'ME' => 'Maine', 'MD' => 'Maryland',
        'MA' => 'Massachusetts', 'MI' => 'Michigan', 'MN' => 'Minnesota', 'MS' => 'Mississippi', 'MO' => 'Missouri',
        'MT' => 'Montana', 'NE' => 'Nebraska', 'NV' => 'Nevada', 'NH' => 'New Hampshire', 'NJ' => 'New Jersey',
        'NM' => 'New Mexico', 'NY' => 'New York', 'NC' => 'North Carolina', 'ND' => 'North Dakota', 'OH' => 'Ohio',
        'OK' => 'Oklahoma', 'OR' => 'Oregon', 'PA' => 'Pennsylvania', 'RI' => 'Rhode Island', 'SC' => 'South Carolina',
        'SD' => 'South Dakota', 'TN' => 'Tennessee', 'TX' => 'Texas', 'UT' => 'Utah', 'VT' => 'Vermont',
        'VA' => 'Virginia', 'WA' => 'Washington', 'WV' => 'West Virginia', 'WI' => 'Wisconsin', 'WY' => 'Wyoming',
        'DC' => 'District of Columbia', 'PR' => 'Puerto Rico'
    };
    private static final Map<String, String> STATE_NAME_TO_CODE = new Map<String, String>();
    private static final Pattern LOCATION_P;
    static {
        List<String> names = new List<String>();
        for (String code : US_STATES.keySet()) {
            String name = US_STATES.get(code);
            STATE_NAME_TO_CODE.put(name.toLowerCase(), code);
            names.add(name.replace(' ', '\\s+'));
        }
        // City words are joined by single spaces only (wider gaps separate PDF columns);
        // "Tx 77901" (title-case code) only counts when a ZIP follows; "D.C." is a state.
        LOCATION_P = Pattern.compile(
            '([A-Z][A-Za-z.\'\\u2019\\-]+(?: [A-Z][A-Za-z.\'\\u2019\\-]+){0,3})\\s*,\\s*(' +
            String.join(new List<String>(US_STATES.keySet()), '|') + '|' + String.join(names, '|') +
            '|D\\.\\s?C\\.?|[A-Z][a-z](?=\\s*,?\\s*\\d{5}))(?![A-Za-z\\-])\\.?(?:\\s*,?\\s*(\\d{5}(?:-\\d{4})?))?');
    }

    private static Map<String, Object> parsePersonalInfo(List<Line> allLines, Map<String, List<Line>> sections) {
        List<Line> header = sections.get('header');
        if (header.isEmpty()) header = allLines;

        // Contact details: search everywhere except references (those belong to other people)
        String email = null, linkedIn = null, github = null, website = null;
        List<String> phones = new List<String>();
        Set<String> phoneDigits = new Set<String>();
        Set<String> referenceTexts = new Set<String>();
        for (Line l : sections.get('references')) referenceTexts.add(l.text);

        for (Line l : allLines) {
            if (referenceTexts.contains(l.text)) continue;
            String t = l.text;
            if (email == null) {
                Matcher m = EMAIL_P.matcher(t);
                if (m.find()) email = m.group().toLowerCase();
            }
            if (linkedIn == null) {
                Matcher m = LINKEDIN_P.matcher(t);
                if (m.find()) linkedIn = m.group();
            }
            if (github == null) {
                Matcher m = GITHUB_P.matcher(t);
                if (m.find()) github = m.group();
            }
            if (website == null) {
                Matcher m = URL_P.matcher(t);
                while (m.find()) {
                    String u = m.group();
                    if (!u.containsIgnoreCase('linkedin.') && !u.containsIgnoreCase('github.')) { website = u; break; }
                }
            }
            if (phones.size() < 2) {
                Matcher m = PHONE_P.matcher(t);
                while (m.find() && phones.size() < 2) {
                    String p = m.group().trim();
                    String digits = p.replaceAll('[^0-9]', '');
                    if (digits.length() < 10 || digits.length() > 13 || phoneDigits.contains(digits)) continue;
                    if (RANGE_P.matcher(p).find()) continue; // e.g. "2019-2021" style numbers
                    phoneDigits.add(digits);
                    phones.add(p);
                }
            }
        }

        // Name
        String nameLineText = null;
        List<String> nameParts = null;
        Integer checked = 0;
        for (Line l : header) {
            if (checked++ >= 12) break;
            List<String> candidate = nameFromLine(l.text);
            if (candidate != null) { nameParts = candidate; nameLineText = l.text; break; }
        }
        if (nameParts == null && email != null) {
            List<String> parts = new List<String>();
            for (String p : email.substringBefore('@').split('[._\\-]+')) {
                String letters = p.replaceAll('[^A-Za-z]', '');
                if (letters.length() > 1) parts.add(fixCase(letters));
            }
            if (parts.size() >= 2 && parts.size() <= 3) nameParts = parts;
        }

        // Location (header only - other locations belong to jobs/schools)
        String city = null, state = null, zip = null, country = null;
        for (Line l : header) {
            if (l.text == nameLineText) continue;
            Loc loc = findLocation(l.text);
            if (loc != null && loc.city != null) {
                city = loc.city;
                state = loc.state;
                zip = loc.zip;
                country = loc.country;
                break;
            }
        }
        if (city == null) {
            Loc uk = findUkLocation(header, nameLineText);
            if (uk != null) { city = uk.city; zip = uk.zip; country = uk.country; }
        }

        Map<String, Object> p = new Map<String, Object>();
        p.put('fullName', nameParts == null ? null : String.join(nameParts, ' '));
        p.put('firstName', nameParts == null || nameParts.size() < 2 ? null : nameParts[0]);
        p.put('lastName', lastNameOf(nameParts));
        p.put('email', email);
        p.put('phone', phones.isEmpty() ? null : phones[0]);
        p.put('alternatePhone', phones.size() > 1 ? phones[1] : null);
        p.put('linkedIn', linkedIn);
        p.put('website', website);
        p.put('github', github);
        p.put('currentLocation', city == null ? null : city + (state == null ? '' : ', ' + state));
        p.put('city', city);
        p.put('state', state);
        p.put('country', country);
        p.put('pincode', zip);
        return p;
    }

    private static final Set<String> NAME_STOP = new Set<String>{
        'resume', 'curriculum', 'vitae', 'cv', 'profile', 'contact', 'information', 'summary', 'objective',
        'page', 'address', 'phone', 'email', 'mobile', 'cell', 'registered', 'nurse', 'professional',
        'experience', 'education', 'skills', 'references', 'licensed', 'certified', 'personal', 'details',
        'street', 'st', 'avenue', 'ave', 'road', 'rd', 'drive', 'dr', 'lane', 'apt', 'suite'
    };
    private static final Set<String> POST_NOMINAL_WORDS = new Set<String>{
        'rn', 'lpn', 'lvn', 'cna', 'bsn', 'msn', 'adn', 'aprn', 'np', 'fnp', 'crna', 'md', 'phd', 'dnp', 'mba',
        'ccrn', 'cen', 'pmp', 'cpa', 'jr', 'sr', 'ii', 'iii', 'iv', 'rrt', 'mph', 'pharmd', 'dpt', 'otr', 'slp',
        'pa', 'pac', 'ccc', 'cst', 'emt', 'bc', 'fnpbc'
    };
    private static final Pattern NAME_TOKEN_P = Pattern.compile('^[A-Za-z][A-Za-z\'\\u2019.\\-]*$');

    private static List<String> nameFromLine(String text) {
        String seg = text.split('\\s*[|\\u2022\\u00B7]\\s*|\\s{3,}')[0].trim();
        if (seg.contains('@') || seg.containsIgnoreCase('http') || seg.containsIgnoreCase('www.')) return null;
        if (seg.replaceAll('[^0-9]', '').length() >= 3) return null;
        if (seg.contains(',')) seg = seg.substringBefore(',').trim(); // "Jane Doe, RN, BSN"
        List<String> tokens = new List<String>();
        for (String tok : seg.split('\\s+')) {
            String bare = tok.replaceAll('[^A-Za-z]', '').toLowerCase();
            if (String.isBlank(bare)) continue;
            if (POST_NOMINAL_WORDS.contains(bare) && tokens.size() >= 2) continue;
            if (NAME_STOP.contains(bare)) {
                if (tokens.size() >= 2) break; // "JANE DOE Registered Nurse"
                return null;
            }
            if (!NAME_TOKEN_P.matcher(tok).matches()) return null;
            tokens.add(tok);
        }
        // Single-word name followed by credentials only, e.g. "NANDITHA, MS-SLP"
        if (tokens.size() == 1 && text.contains(',') && isCredentialList(text.substringAfter(','))) {
            return new List<String>{ fixCase(tokens[0]) };
        }
        if (tokens.size() < 2 || tokens.size() > 4) return null;
        List<String> fixed = new List<String>();
        for (String tok : tokens) fixed.add(fixCase(tok));
        return fixed;
    }

    private static Boolean isCredentialList(String s) {
        Integer n = 0;
        for (String tok : s.split('[\\s,/\\-]+')) {
            String bare = tok.replaceAll('[^A-Za-z]', '').toLowerCase();
            if (String.isBlank(bare)) continue;
            if (!POST_NOMINAL_WORDS.contains(bare) && !DEGREE_WORDS.contains(bare)) return false;
            n++;
        }
        return n > 0;
    }
    private static final Set<String> DEGREE_WORDS = new Set<String>{
        'ms', 'ma', 'bs', 'ba', 'msc', 'bsc', 'med', 'mot', 'cfy', 'ot', 'pt', 'pta', 'cota', 'ota', 'otrl', 'atc', 'lcsw', 'lmsw'
    };

    private static String fixCase(String tok) {
        if (tok.length() <= 1) return tok.toUpperCase();
        String letters = tok.replaceAll('[^A-Za-z]', '');
        if (!letters.isAllUpperCase() && !letters.isAllLowerCase()) {
            return tok; // already mixed case, e.g. "McDonald"
        }
        List<String> parts = new List<String>();
        for (String p : tok.toLowerCase().split('-')) parts.add(p.capitalize());
        return String.join(parts, '-');
    }

    private static String stateCode(String raw) {
        if (raw == null) return null;
        String s = raw.normalizeSpace();
        String compact = s.replaceAll('[.\\s]', '');
        if (compact.length() == 2) return compact.toUpperCase();
        String code = STATE_NAME_TO_CODE.get(s.toLowerCase());
        return code != null ? code : s;
    }

    private static final List<String> INDIA_STATES = new List<String>{
        'Andhra Pradesh', 'Arunachal Pradesh', 'Assam', 'Bihar', 'Chhattisgarh', 'Goa', 'Gujarat', 'Haryana',
        'Himachal Pradesh', 'Jharkhand', 'Karnataka', 'Kerala', 'Madhya Pradesh', 'Maharashtra', 'Manipur',
        'Meghalaya', 'Mizoram', 'Nagaland', 'Odisha', 'Punjab', 'Rajasthan', 'Sikkim', 'Tamil Nadu', 'Telangana',
        'Tripura', 'Uttar Pradesh', 'Uttarakhand', 'West Bengal', 'Delhi', 'New Delhi', 'Jammu and Kashmir',
        'Ladakh', 'Puducherry', 'Chandigarh'
    };
    private static final Pattern INDIA_LOCATION_P;
    static {
        List<String> names = new List<String>();
        for (String n : INDIA_STATES) names.add(n.replace(' ', '\\s+'));
        INDIA_LOCATION_P = Pattern.compile(
            '([A-Z][A-Za-z.\'\\u2019\\-]+(?:\\s+[A-Z][A-Za-z.\'\\u2019\\-]+){0,3})\\s*,\\s*(' +
            String.join(names, '|') + '|TG|TS|KA|MH|TN|AP|DL|KL|UP|HR|WB|GJ|RJ|PB|MP|BR|JH|HP)(?![A-Za-z])\\.?(?:\\s*,?\\s*(?:India)?\\s*[\\-,]?\\s*(\\d{6}|\\d{3}\\s\\d{3}))?');
    }

    private class Loc {
        String city, state, zip, country;
        Integer startIdx, endIdx; // span to remove from the source text
    }

    /** First "City, ST [zip]" (US) or "City, State [PIN]" (India) in the text. Words cleanCity() drops stay outside the removed span. */
    private static Loc findLocation(String s) {
        Matcher m = LOCATION_P.matcher(s);
        Boolean india = false;
        Boolean found = false;
        Integer searchFrom = 0;
        while (searchFrom < s.length() && m.find(searchFrom)) {
            if (!US_STATES.containsKey(stateCode(m.group(2))) || STREET_SUFFIX_P.matcher(m.group(1)).find()) {
                searchFrom = m.start(2);
                continue;
            }
            found = true;
            break;
        }
        if (!found) {
            m = INDIA_LOCATION_P.matcher(s);
            if (!m.find()) return null;
            india = true;
        }
        Loc l = new Loc();
        String rawCity = m.group(1);
        l.city = cleanCity(rawCity);
        l.state = india ? m.group(2).normalizeSpace() : stateCode(m.group(2));
        l.zip = m.group(3);
        l.country = india ? 'India' : 'USA';
        l.startIdx = m.start();
        l.endIdx = m.end();
        if (l.city != null) {
            Integer pos = rawCity.lastIndexOf(l.city.split(' ')[0]);
            if (pos > 0) l.startIdx = m.start(1) + pos; // e.g. keep "Parkland Hospital" of "Parkland Hospital   Dallas, TX"
        }
        return l;
    }

    /** Drops leading words that are clearly job/organisation words, e.g. "Nurse Boston" → "Boston". */
    private static String cleanCity(String raw) {
        if (raw == null) return null;
        List<String> words = raw.normalizeSpace().split(' ');
        Integer startIdx = 0;
        for (Integer i = 0; i < words.size() - 1; i++) {
            if (TITLE_P.matcher(words[i]).find() || ORG_P.matcher(words[i]).find()) startIdx = i + 1;
        }
        // "OF EXCELLENCE Bethesda" → "Bethesda": ALL CAPS words before a mixed-case city belong to the organisation
        if (!isAllCapsWord(words[words.size() - 1])) {
            while (startIdx < words.size() - 1 && isAllCapsWord(words[startIdx])) startIdx++;
        }
        List<String> kept = new List<String>();
        for (Integer i = startIdx; i < words.size(); i++) kept.add(words[i]);
        String city = String.join(kept, ' ');
        return String.isBlank(city) ? null : city;
    }

    private static final Pattern STREET_SUFFIX_P = Pattern.compile(
        '(?i)\\b(?:ave|avenue|st|street|rd|road|blvd|boulevard|dr|drive|ln|lane|way|ct|court|pkwy|parkway|hwy|highway|' +
        'pl|place|ter|terrace|cir|circle|suite|ste|apt)\\.?$');

    private static Boolean isAllCapsWord(String w) {
        String letters = w.replaceAll('[^A-Za-z]', '');
        return letters.length() >= 2 && letters.isAllUpperCase();
    }

    private static final Pattern UK_CITY_P = Pattern.compile(
        '([A-Z][A-Za-z\\-]+(?: [A-Z][A-Za-z\\-]+){0,2})\\s*,\\s*(UK|U\\.K\\.|United Kingdom|England|Scotland|Wales|Northern Ireland)(?![A-Za-z])');
    private static final Pattern UK_POSTCODE_P = Pattern.compile('(?<![A-Za-z0-9])([A-Z]{1,2}\\d[A-Z\\d]?\\s?\\d[A-Z]{2})(?![A-Za-z0-9])');

    /** UK: "London, UK" or a postcode ("BN43 5HL") with the town before it or on the previous line. */
    private static Loc findUkLocation(List<Line> header, String nameLineText) {
        for (Integer i = 0; i < header.size() && i < 15; i++) {
            String t = header[i].text;
            if (t == nameLineText) continue;
            Matcher m = UK_CITY_P.matcher(t);
            if (m.find()) {
                Loc l = new Loc();
                l.city = m.group(1);
                l.country = 'United Kingdom';
                return l;
            }
            m = UK_POSTCODE_P.matcher(t);
            if (wordCount(t) <= 8 && m.find()) {
                Loc l = new Loc();
                l.zip = m.group(1);
                l.country = 'United Kingdom';
                String before = cleanPiece(t.substring(0, m.start()));
                if (String.isNotBlank(before)) {
                    List<String> parts = before.split(',');
                    l.city = cleanPiece(parts[parts.size() - 1]);
                } else if (i > 0 && Pattern.matches('^[A-Za-z][A-Za-z \\-\']{1,40}$', header[i - 1].text)
                           && header[i - 1].text != nameLineText) {
                    l.city = header[i - 1].text;
                }
                if (l.city != null) {
                    List<String> fixed = new List<String>();
                    for (String w : l.city.split(' ')) fixed.add(fixCase(w));
                    l.city = String.join(fixed, ' ');
                }
                return l;
            }
        }
        return null;
    }

    // ════════════════════════════════════════════════════════════════════════
    // Dates
    // ════════════════════════════════════════════════════════════════════════

    private static final String MONTH =
        '(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|' +
        'sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\\.?';
    private static final String SEASON = '(?:spring|summer|fall|autumn|winter)';
    private static final String DATE_PART =
        '(?:' + MONTH + '\\s+\\d{1,2},\\s*\\d{4}' +
        '|' + MONTH + '\\s*[,\'\\u2019]?\\s*(?:\\d{4}|\\d{2})' +
        '|' + SEASON + '\\s*[,\'\\u2019]?\\s*\\d{4}' +
        '|\\d{1,2}\\s*/\\s*\\d{1,2}\\s*/\\s*(?:\\d{4}|\\d{2})' +
        '|\\d{1,2}[.\\-]\\d{1,2}[.\\-]\\d{4}' +
        '|\\d{1,2}\\s*[/.\\-]\\s*\\d{4}' +
        '|(?:19|20)\\d{2})';
    private static final String PRESENT = '(?:present|current(?:ly)?|now|to\\s+date|till\\s+date|ongoing|today)';
    private static final Pattern RANGE_P = Pattern.compile(
        '(?i)(?<![\\w/.])(' + DATE_PART + ')\\s*(?:-|\\u2013|\\u2014|~|to|through|thru|until|till)\\s*(' +
        DATE_PART + '|' + PRESENT + ')(?![\\w/])');
    private static final Pattern SINGLE_DATE_P = Pattern.compile('(?i)(?<![\\w/.])(' + DATE_PART + ')(?![\\w/])');

    private static final Pattern D_MON_DAY_YEAR = Pattern.compile('(?i)^(' + MONTH + ')\\s+(\\d{1,2}),\\s*(\\d{4})$');
    private static final Pattern D_MON_YEAR = Pattern.compile('(?i)^(' + MONTH + ')\\s*[,\'\\u2019]?\\s*(\\d{4}|\\d{2})$');
    private static final Pattern D_MDY = Pattern.compile('^(\\d{1,2})\\s*[/.\\-]\\s*(\\d{1,2})\\s*[/.\\-]\\s*(\\d{4}|\\d{2})$');
    private static final Pattern D_SEASON = Pattern.compile('(?i)^(' + SEASON + ')\\s*[,\'\\u2019]?\\s*(\\d{4})$');
    private static final Pattern MONTH_MONTH_YEAR_P = Pattern.compile(
        '(?i)(?<![A-Za-z])(' + MONTH + ')\\s*[\\-\\u2013\\u2014]\\s*(' + MONTH + ')\\s*,?\\s*((?:19|20)\\d{2})(?!\\d)');
    private static final Pattern DAY_FIRST_P = Pattern.compile(
        '(?<!\\d)(?:1[3-9]|2\\d|3[01])\\s*[/.\\-]\\s*(?:0?[1-9]|1[0-2])\\s*[/.\\-]\\s*(?:19|20)\\d{2}');
    private static final Map<String, Integer> SEASON_MONTH = new Map<String, Integer>{
        'spring' => 3, 'summer' => 6, 'fall' => 9, 'autumn' => 9, 'winter' => 1
    };
    /** True when this resume writes dates as DD/MM/YYYY (set per parse() call). */
    @TestVisible private static Boolean dayFirst = false;
    private static final Pattern D_MY = Pattern.compile('^(\\d{1,2})\\s*[/.\\-]\\s*(\\d{4})$');
    private static final Pattern D_Y = Pattern.compile('^((?:19|20)\\d{2})$');
    private static final Pattern PRESENT_P = Pattern.compile('(?i)^' + PRESENT + '$');

    private static final Map<String, Integer> MONTH_NUM = new Map<String, Integer>{
        'jan' => 1, 'feb' => 2, 'mar' => 3, 'apr' => 4, 'may' => 5, 'jun' => 6,
        'jul' => 7, 'aug' => 8, 'sep' => 9, 'oct' => 10, 'nov' => 11, 'dec' => 12
    };

    /** Returns MM/DD/YYYY, 'Present', or null - the same format the AI prompt asks for. */
    @TestVisible
    private static String normalizeDate(String raw) {
        if (String.isBlank(raw)) return null;
        String s = raw.normalizeSpace();
        if (PRESENT_P.matcher(s).matches()) return 'Present';
        Matcher m = D_MON_DAY_YEAR.matcher(s);
        if (m.matches()) return fmt(MONTH_NUM.get(m.group(1).toLowerCase().left(3)), Integer.valueOf(m.group(2)), fixYear(m.group(3)));
        m = D_MON_YEAR.matcher(s);
        if (m.matches()) return fmt(MONTH_NUM.get(m.group(1).toLowerCase().left(3)), 1, fixYear(m.group(2)));
        m = D_MDY.matcher(s);
        if (m.matches()) {
            Integer a = Integer.valueOf(m.group(1)), b = Integer.valueOf(m.group(2));
            Boolean swap = (dayFirst == true || a > 12) && b <= 12;
            return swap ? fmt(b, a, fixYear(m.group(3))) : fmt(a, b, fixYear(m.group(3)));
        }
        m = D_SEASON.matcher(s);
        if (m.matches()) return fmt(SEASON_MONTH.get(m.group(1).toLowerCase()), 1, Integer.valueOf(m.group(2)));
        m = D_MY.matcher(s);
        if (m.matches()) return fmt(Integer.valueOf(m.group(1)), 1, Integer.valueOf(m.group(2)));
        m = D_Y.matcher(s);
        if (m.matches()) return fmt(1, 1, Integer.valueOf(m.group(1)));
        return null;
    }

    private static Integer fixYear(String y) {
        Integer v = Integer.valueOf(y);
        if (y.length() == 2) {
            Integer currentTwoDigit = Math.mod(Date.today().year(), 100);
            v += (v > currentTwoDigit + 1) ? 1900 : 2000;
        }
        return v;
    }

    private static String fmt(Integer mo, Integer d, Integer y) {
        if (mo == null || mo < 1 || mo > 12 || d == null || d < 1 || d > 31 || y == null || y < 1940 || y > 2100) return null;
        return String.valueOf(mo).leftPad(2, '0') + '/' + String.valueOf(d).leftPad(2, '0') + '/' + String.valueOf(y);
    }

    /** Month index (year*12 + month) for MM/DD/YYYY or 'Present'. */
    private static Integer monthIndex(String normalized) {
        if (normalized == null) return null;
        if (normalized == 'Present') return Date.today().year() * 12 + Date.today().month() - 1;
        List<String> parts = normalized.split('/');
        return Integer.valueOf(parts[2]) * 12 + Integer.valueOf(parts[0]) - 1;
    }

    // ════════════════════════════════════════════════════════════════════════
    // Work experience
    // ════════════════════════════════════════════════════════════════════════

    private static final Pattern TITLE_P = Pattern.compile(
        '(?i)\\b(nurse|rn|lpn|lvn|cna|np|aprn|crna|manager|engineer|developer|analyst|director|assistant|technician|' +
        'tech|technologist|specialist|coordinator|consultant|supervisor|lead|officer|administrator|intern|therapist|' +
        'physician|representative|executive|designer|architect|teacher|educator|charge|president|vp|accountant|' +
        'clerk|aide|pharmacist|scientist|programmer|practitioner|paramedic|emt|surgeon|instructor|advisor|owner|' +
        'founder|recruiter|trainee|preceptor|secretary|receptionist|scheduler|biller|coder|auditor|planner|' +
        'counselor|counsellor|psychologist|dietitian|phlebotomist|sonographer|radiographer|caregiver|attendant|' +
        'associate|head|staff|travel|per diem|prn|pta|cota|ota|slp|cfy|fellow|pathologist|treasurer|' +
        'dentist|hygienist|orthodontist|endodontist|periodontist|optometrist|chiropractor|veterinarian|midwife)\\b');
    private static final Pattern ORG_P = Pattern.compile(
        '(?i)\\b(hospital|hospitals|medical|center|centre|health|healthcare|clinic|clinics|inc|llc|corp|corporation|' +
        'company|co|incorporated|university|college|school|group|systems|solutions|technologies|technology|services|associates|' +
        'partners|bank|institute|foundation|care|nursing|rehab|rehabilitation|pharmacy|labs|laboratories|ltd|pvt|' +
        'limited|regional|memorial|children\'s|agency|staffing|ventures|enterprises|international|global|' +
        'consulting|county|community|baptist|methodist|presbyterian|kaiser|mercy|providence|medicine|physicians|' +
        'health system|surgical|surgery center|home|homes|living|residence|veterans|department of)\\b');
    private static final Pattern UNIT_P = Pattern.compile(
        '(?i)^(?:[A-Za-z/&\\- ]*\\s)?(department|unit|floor|icu|nicu|picu|cvicu|sicu|micu|er|ed|pacu|med[\\-\\s/]?surg|' +
        'telemetry|tele|step[\\-\\s]?down|l\\s?&\\s?d|labor and delivery|oncology|pediatrics|emergency)$');
    /** Care settings written after a title ("Graduate SLP Intern, Inpatient Care") - part of the title, not a company. */
    private static final Pattern SETTING_P = Pattern.compile(
        '(?i)^(?:(?:inpatient|outpatient|acute|sub-?acute|pediatrics?|geriatrics?|adults?|home health|skilled nursing)' +
        '(?:\\s+(?:care|rehab|rehabilitation|services|setting|unit|therapy))?' +
        '|(?:family|internal|emergency|urgent|primary|occupational|sports|critical|intensive|palliative|hospital|general)' +
        '\\s+(?:medicine|care|practice|surgery)' +
        '|cardiology|orthopedics|orthopaedics|dermatology|oncology|psychiatry|neurology|radiology|obstetrics|gynecology|' +
        'ob/?gyn|urology|gastroenterology|endocrinology|nephrology|pulmonology|rheumatology|anesthesiology|hospitalist)$');
    private static final Pattern PIECE_SPLIT_P = Pattern.compile(
        '\\s*(?:\\||\\u2022|\\u00B7|\\s{2,}|\\s[\\-\\u2013\\u2014]\\s|\\sat\\s|\\s@\\s|\\swith\\s)\\s*');
    private static final Pattern PIECE_SPLIT_NO_AT_P = Pattern.compile(
        '\\s*(?:\\||\\u2022|\\u00B7|\\s{2,}|\\s[\\-\\u2013\\u2014]\\s)\\s*');

    private class Job {
        Integer anchor;
        String title, company, location, city, state, startDate, endDate;
        Boolean isCurrent = false;
        List<String> unclassified = new List<String>();
        List<String> responsibilities = new List<String>();
    }

    private static List<Map<String, Object>> parseExperience(List<Line> lines) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        if (lines == null || lines.isEmpty()) return out;
        lines = reattachDetachedDates(lines);

        // 1. Anchor lines = short lines containing a date range ("Jan 2020 - Present")
        List<Integer> anchors = new List<Integer>();
        for (Integer i = 0; i < lines.size(); i++) {
            Matcher m = RANGE_P.matcher(lines[i].text);
            if (m.find()) {
                String rest = lines[i].text.substring(0, m.start()) + ' ' + lines[i].text.substring(m.end());
                String restTrim = rest.trim();
                Boolean wrappedSentence = String.isNotBlank(restTrim) && restTrim.left(1).isAllLowerCase()
                    && restTrim.replaceAll('[\\s()\\[\\]]+$', '').endsWith('.');
                if (wordCount(rest) <= 14 && !wrappedSentence) anchors.add(i);
            }
        }
        if (anchors.isEmpty()) return out;

        // 2. Header (title/company/location) from the anchor line and its nearest neighbours
        Set<Integer> used = new Set<Integer>(anchors);
        List<Job> jobs = new List<Job>();
        for (Integer k = 0; k < anchors.size(); k++) {
            Integer a = anchors[k];
            Integer lower = (k == 0) ? 0 : anchors[k - 1] + 1;
            Integer upper = (k == anchors.size() - 1) ? lines.size() - 1 : anchors[k + 1] - 1;

            Job j = new Job();
            j.anchor = a;
            Matcher m = RANGE_P.matcher(lines[a].text);
            m.find();
            j.startDate = normalizeDate(m.group(1));
            j.endDate = normalizeDate(m.group(2));
            j.isCurrent = (j.endDate == 'Present');
            absorb(j, lines[a].text.substring(0, m.start()) + '   ' + lines[a].text.substring(m.end()));

            List<Integer> near = new List<Integer>{ a - 1, a + 1, a - 2, a + 2 };
            // pass 0 takes only neighbours with a recognisable keyword; pass 1 takes any header-like line
            for (Integer pass = 0; pass < 2; pass++) {
                for (Integer idx : near) {
                    if (j.title != null && j.company != null) break;
                    if (idx < lower || idx > upper || used.contains(idx)) continue;
                    if (idx == a - 2 && !used.contains(a - 1)) continue;
                    if (idx == a + 2 && !used.contains(a + 1)) continue;
                    Line l = lines[idx];
                    if (!isHeaderLike(l)) continue;
                    if (pass == 0 && !hasHeaderKeyword(l.text)) continue;
                    absorb(j, l.text);
                    used.add(idx);
                }
            }
            jobs.add(j);
        }

        // 3. Body lines → responsibilities
        for (Integer k = 0; k < jobs.size(); k++) {
            Job j = jobs[k];
            Integer endIdx = (k == jobs.size() - 1) ? lines.size() : jobs[k + 1].anchor;
            String cur = null;
            for (Integer i = j.anchor + 1; i < endIdx; i++) {
                if (used.contains(i)) continue;
                Line l = lines[i];
                if (BODY_LABEL_P.matcher(l.text).matches()) continue; // "Responsibilities:" label
                if (cur != null && !l.bullet && l.text.left(1).isAllLowerCase()) {
                    cur += ' ' + l.text; // wrapped continuation line
                    continue;
                }
                if (cur != null) j.responsibilities.add(cur);
                cur = l.text;
            }
            if (cur != null) j.responsibilities.add(cur);
        }

        // 4. Fill missing title/company from unclassified pieces and build output
        for (Job j : jobs) {
            for (String piece : j.unclassified) {
                if (j.title == null) j.title = piece;
                else if (j.company == null) j.company = piece;
            }
            if (j.company != null && j.location == null && j.company.contains(', ')) {
                String tail = j.company.substringAfterLast(', ').trim();
                if (wordCount(tail) <= 3 && Pattern.matches('^[A-Z][A-Za-z.\\-]*(?: [A-Z][A-Za-z.\\-]*){0,2}$', tail)
                    && !ORG_P.matcher(tail).find() && !TITLE_P.matcher(tail).find()) {
                    j.company = j.company.substringBeforeLast(', ').trim();
                    if (!COUNTRY_NAMES.contains(tail.toLowerCase())) j.city = tail;
                    j.location = tail;
                }
            }
            if (j.company == null && j.title != null && j.title.contains(', ')) {
                String tail = j.title.substringAfterLast(', ').trim();
                String head = j.title.substringBeforeLast(', ').trim();
                if (wordCount(tail) >= 2 && !TITLE_P.matcher(tail).find() && isTitleCase(tail)
                    && TITLE_P.matcher(head).find()) {
                    j.title = head;
                    j.company = tail;
                }
            }
            Map<String, Object> jm = new Map<String, Object>();
            jm.put('company', j.company);
            jm.put('title', j.title);
            jm.put('location', j.location);
            jm.put('city', j.city);
            jm.put('state', j.state);
            jm.put('startDate', j.startDate);
            jm.put('endDate', j.endDate);
            jm.put('isCurrent', j.isCurrent);
            jm.put('responsibilities', j.responsibilities);
            jm.put('achievements', new List<String>());
            out.add(jm);
        }
        return out;
    }

    /**
     * OCR can read a right-aligned date column after all the jobs:
     *   "Senior Dentist" / "Columbia Dental - New York, NY" / bullets / "Associate Dentist" / ... /
     *   "Jan 2020 - Present" / "Jun 2017 - Jan 2020"
     * When every date range sits alone in one run after the job text, and the number of title lines matches,
     * each range is put back on its title line, in order.
     */
    private static List<Line> reattachDetachedDates(List<Line> lines) {
        List<Integer> dateOnly = new List<Integer>();
        List<String> ranges = new List<String>();
        for (Integer i = 0; i < lines.size(); i++) {
            Matcher m = RANGE_P.matcher(lines[i].text);
            if (!m.find()) continue;
            String rest = lines[i].text.substring(0, m.start()) + lines[i].text.substring(m.end());
            if (String.isNotBlank(cleanPiece(rest))) return lines; // dates already sit with their jobs
            dateOnly.add(i);
            ranges.add(m.group());
        }
        if (dateOnly.isEmpty()) return lines;
        for (Integer k = 1; k < dateOnly.size(); k++) {
            if (dateOnly[k] != dateOnly[k - 1] + 1) return lines;
        }
        List<Integer> starts = new List<Integer>();
        for (Integer i = 0; i < dateOnly[0]; i++) {
            Line l = lines[i];
            if (!isHeaderLike(l) || classify(l.text) != 'title') continue;
            if (!starts.isEmpty() && starts[starts.size() - 1] == i - 1) continue; // title + subtitle pair
            starts.add(i);
        }
        if (starts.size() != dateOnly.size()) return lines;
        // Only when body text separates the last job from the dates (a normal "Title / Dates" layout stays as is)
        Boolean bodyBetween = false;
        for (Integer i = starts[starts.size() - 1] + 1; i < dateOnly[0]; i++) {
            if (lines[i].bullet || !isHeaderLike(lines[i])) { bodyBetween = true; break; }
        }
        if (!bodyBetween) return lines;

        Map<Integer, String> rangeFor = new Map<Integer, String>();
        for (Integer k = 0; k < starts.size(); k++) rangeFor.put(starts[k], ranges[k]);
        Set<Integer> drop = new Set<Integer>(dateOnly);
        List<Line> out = new List<Line>();
        for (Integer i = 0; i < lines.size(); i++) {
            if (drop.contains(i)) continue;
            if (rangeFor.containsKey(i)) out.add(new Line(lines[i].text + '   ' + rangeFor.get(i), false));
            else out.add(lines[i]);
        }
        return out;
    }

    private static void absorb(Job j, String text) {
        String s = text;
        Loc loc = findLocation(s);
        if (loc != null) {
            if (j.location == null) {
                j.city = loc.city;
                j.state = loc.state;
                j.location = j.city == null ? j.state : j.city + ', ' + j.state;
            }
            s = s.substring(0, loc.startIdx) + '   ' + s.substring(loc.endIdx);
        } else if (Pattern.compile('(?i)\\bremote\\b').matcher(s).find() && j.location == null) {
            j.location = 'Remote';
            s = s.replaceAll('(?i)\\(?\\bremote\\b\\)?', '   ');
        }
        for (String piece : splitPieces(s, PIECE_SPLIT_P)) {
            if (SETTING_P.matcher(piece).matches() ||
                (UNIT_P.matcher(piece).matches() && !ORG_P.matcher(piece).find() && !TITLE_P.matcher(piece).find())) {
                if (j.title != null) j.title += ' - ' + piece;
                else j.unclassified.add(piece);
                continue;
            }
            String kind = classify(piece);
            if (kind == 'company' && j.company == null) j.company = piece;
            else if (kind == 'title' && j.title == null) j.title = piece;
            else if (kind == null) j.unclassified.add(piece);
        }
    }

    /** Splits on strong separators; then splits on commas only when that separates a title from a company. */
    private static List<String> splitPieces(String text, Pattern splitter) {
        List<String> out = new List<String>();
        for (String raw : splitter.split(text)) {
            String piece = cleanPiece(raw);
            if (String.isBlank(piece)) continue;
            if (piece.contains(',')) {
                List<String> parts = new List<String>();
                Set<String> kinds = new Set<String>();
                for (String p : piece.split(',')) {
                    String c = cleanPiece(p);
                    if (String.isBlank(c)) continue;
                    parts.add(c);
                    String k = classify(c);
                    kinds.add(k == null ? 'none' : k);
                }
                if (kinds.contains('title') && kinds.contains('company')) { out.addAll(parts); continue; }
            }
            out.add(piece);
        }
        return out;
    }

    private static String cleanPiece(String s) {
        if (s == null) return null;
        String c = s.replaceAll('^[\\s,;:|()\\-\\u2013\\u2014]+|[\\s,;:|()\\-\\u2013\\u2014]+$', '').normalizeSpace();
        if (c.countMatches('(') > c.countMatches(')')) c += ')'; // keep "Name (Detail)" intact
        return c;
    }

    /** 'title', 'company' or null. When both match, the last keyword wins ("Nursing Assistant" → title). */
    private static final Pattern TITLE_OF_P = Pattern.compile(
        '(?i)^(?:senior\\s+|sr\\.?\\s+|assistant\\s+|associate\\s+|deputy\\s+)?(?:head|director|vp|vice president|manager|chief|dean|president|' +
        'supervisor|coordinator|lead)\\s+of\\b');

    private static String classify(String piece) {
        if (TITLE_OF_P.matcher(piece).find()) return 'title';
        Integer t = lastMatchEnd(TITLE_P, piece);
        Integer c = lastMatchEnd(ORG_P, piece);
        if (t < 0 && c < 0) return null;
        return t >= c ? 'title' : 'company';
    }

    private static Integer lastMatchEnd(Pattern p, String s) {
        Integer last = -1;
        Matcher m = p.matcher(s);
        while (m.find()) last = m.end();
        return last;
    }

    private static Boolean hasHeaderKeyword(String s) {
        return TITLE_P.matcher(s).find() || ORG_P.matcher(s).find() || LOCATION_P.matcher(s).find();
    }

    private static Boolean isHeaderLike(Line l) {
        if (l.bullet) return false;
        String t = l.text;
        Integer wc = wordCount(t);
        Boolean separated = t.contains(' \u2014 ') || t.contains(' | ') || t.contains(' \u2013 ');
        if (wc == 0 || wc > (separated ? 22 : 12) || t.length() > 180) return false;
        // A full stop ends a sentence, but not "D.C." / "Inc." / "Co."
        String lastWord = t.contains(' ') ? t.substringAfterLast(' ') : t;
        if (t.endsWith('.') && lastWord.replaceAll('[^A-Za-z]', '').length() > 3) return false;
        // Sentences that start with a past-tense or imperative verb are responsibilities
        String first = t.split('\\s+')[0];
        if (wc > 3 && Pattern.matches('^[A-Z][a-z]+ed$', first)) return false;
        if (wc > 2 && ACTION_VERBS.contains(first.toLowerCase())) return false;
        return true;
    }

    private static final Set<String> COUNTRY_NAMES = new Set<String>{
        'india', 'usa', 'us', 'united states', 'uk', 'united kingdom', 'canada', 'australia', 'singapore', 'germany',
        'uae', 'ireland', 'new zealand', 'philippines', 'mexico'
    };

    private static final Pattern BODY_LABEL_P = Pattern.compile(
        '(?i)^(?:key\\s+|job\\s+|main\\s+|roles?\\s+(?:and|&)\\s+)?(?:responsibilities|duties|achievements|accomplishments|' +
        'highlights|role|description|job description)\\s*:?$');

    private static final Set<String> ACTION_VERBS = new Set<String>{
        'coordinate', 'communicate', 'maintain', 'evaluate', 'educate', 'supervise', 'screen', 'provide', 'provides',
        'manage', 'manages', 'develop', 'develops', 'perform', 'performs', 'assist', 'assists', 'complete', 'schedule',
        'represent', 'track', 'promote', 'conduct', 'conducts', 'collaborate', 'collaborates', 'implement', 'treat',
        'treats', 'administer', 'support', 'supports', 'ensure', 'ensures', 'document', 'documents', 'create',
        'finalize', 'monitor', 'monitors', 'deliver', 'delivers', 'facilitate', 'facilitates', 'responsible', 'works'
    };

    private static Integer totalYears(List<Map<String, Object>> jobs) {
        List<List<Integer>> ranges = new List<List<Integer>>();
        for (Map<String, Object> j : jobs) {
            Integer s = monthIndex((String) j.get('startDate'));
            Integer e = monthIndex((String) j.get('endDate'));
            if (s == null) continue;
            if (e == null || e < s) e = s;
            ranges.add(new List<Integer>{ s, e });
        }
        if (ranges.isEmpty()) return null;
        // merge overlapping ranges (simple insertion sort - lists are small)
        for (Integer i = 1; i < ranges.size(); i++) {
            List<Integer> cur = ranges[i];
            Integer k = i - 1;
            while (k >= 0 && ranges[k][0] > cur[0]) { ranges[k + 1] = ranges[k]; k--; }
            ranges[k + 1] = cur;
        }
        Integer months = 0;
        Integer curS = ranges[0][0], curE = ranges[0][1];
        for (Integer i = 1; i < ranges.size(); i++) {
            if (ranges[i][0] <= curE) { curE = Math.max(curE, ranges[i][1]); }
            else { months += curE - curS + 1; curS = ranges[i][0]; curE = ranges[i][1]; }
        }
        months += curE - curS + 1;
        // Whole years: buildContact strips non-digits for Years_of_Experience__c, so "6.5" would become 65
        return Integer.valueOf(Math.round(months / 12.0));
    }

    // ════════════════════════════════════════════════════════════════════════
    // Education
    // ════════════════════════════════════════════════════════════════════════

    private static final Pattern DEGREE_P = Pattern.compile(
        '(?i:\\b(?:bachelor|master|associate|doctor(?!ate))(?:\'s|\\u2019s|s)?(?:\\s+degree)?' +
        '(?:\\s+of\\s+(?:applied\\s+)?(?:science|arts|business\\s+administration|fine\\s+arts|engineering|technology|' +
        'nursing|education|commerce|philosophy|public\\s+health|social\\s+work|computer\\s+applications|laws|' +
        'health\\s+administration|dental\\s+medicine|dental\\s+surgery|osteopathic\\s+medicine|veterinary\\s+medicine|' +
        'medicine|pharmacy|physical\\s+therapy|occupational\\s+therapy|nursing\\s+practice|psychology|audiology|' +
        'optometry|chiropractic|jurisprudence))?' +
        '(?:\\s*\\((?-i:[A-Z][A-Z.]{1,7})\\))?' +
        '|\\bdoctorate\\b|\\bhigh\\s+school\\s+diploma\\b|\\bdiploma\\b|\\bGED\\b|\\bph\\.\\s?d\\.?' +
        // School-level qualifications (India and others): "Grade 12", "12th", "Class X", "SSLC", "PUC", "HSC"
        '|\\bgrade\\s*(?:10|12|x|xii)(?:th)?\\b|\\b(?:10|12)th(?:\\s+(?:grade|standard|std\\.?|class))?(?![a-z])' +
        '|\\bclass\\s+(?:x|xii|10|12)(?:th)?\\b|\\b(?:sslc|ssc|hsc|puc|cbse|icse)\\b|\\bpre[\\-\\s]university(?:\\s+course)?\\b' +
        '|\\bintermediate\\b|\\b(?:higher|senior)\\s+secondary(?:\\s+(?:school\\s+)?certificate)?\\b)' +
        '|(?<![A-Za-z.])(?:BSN|MSN|ADN|ASN|AAS|DNP|MBA|MPH|MHA|BCA|MCA|PhD|BSc|MSc|BTech|MTech|BCom|MCom|' +
        'B\\.S\\.N\\.?|M\\.S\\.N\\.?|B\\.Sc\\.?|M\\.Sc\\.?|B\\.Tech\\.?|M\\.Tech\\.?|B\\.S\\.?|M\\.S\\.?|B\\.A\\.?|' +
        'M\\.A\\.?|B\\.E\\.?|M\\.E\\.?|BS|BA|MS|MA)(?![A-Za-z])');
    private static final Pattern FIELD_AFTER_DEGREE_P = Pattern.compile(
        '^\\s*(?:(?i:in|of)\\s+|[,:\\-\\u2013]\\s*)?([A-Za-z][A-Za-z&\'\\- ]{1,60}?)(?=\\s*(?:,|\\||\\(|\\s{2,}|\\s[\\-\\u2013\\u2014]\\s|\\d|$))');
    private static final Pattern DEGREE_ABBR_AFTER_P = Pattern.compile('^\\s*\\(([A-Z][A-Za-z.]{1,7})\\)');
    private static final Pattern INSTITUTION_P = Pattern.compile(
        '(?i)\\b(university|college|institute|school|academy|polytechnic|seminary|conservatory)\\b');
    // "CGPA - 9.2", "GPA: 3.8/4.0", "Percentage - 98.6%", "Marks: 85 %", "Aggregate of 72%"
    private static final Pattern GPA_P = Pattern.compile(
        // (?![0-9]) so "Grade 12" (a school year) is not read as a grade of 1
        '(?i)\\b(?:(?:c?gpa|grade)\\s*[:\\-\\u2013]?\\s*([0-9](?:\\.[0-9]{1,2})?(?:\\s*/\\s*[0-9.]+)?)(?![0-9])' +
        '|(?:percentage|percent|marks|score|aggregate)\\s*(?:of\\s*)?[:\\-\\u2013]?\\s*' +
        '([0-9]{1,3}(?:\\.[0-9]{1,2})?(?:\\s*%|\\s*/\\s*[0-9.]+)?))');
    // A bare "98.6%" on an education line is the score
    private static final Pattern PERCENT_P = Pattern.compile('(?<![0-9.])([0-9]{2,3}(?:\\.[0-9]{1,2})?)\\s*%');
    private static final Map<String, String> IMPLIED_FIELD = new Map<String, String>{
        'bsn' => 'Nursing', 'msn' => 'Nursing', 'adn' => 'Nursing', 'asn' => 'Nursing', 'dnp' => 'Nursing',
        'mba' => 'Business Administration', 'mph' => 'Public Health', 'mha' => 'Health Administration'
    };

    private static List<Map<String, Object>> parseEducation(List<Line> lines) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        Map<String, Object> cur = null;
        for (Line l : lines) {
            String t = l.text;
            String startD = null, endD = null, gpa = null, city = null, state = null;

            Matcher rm = RANGE_P.matcher(t);
            if (rm.find()) {
                startD = normalizeDate(rm.group(1));
                endD = normalizeDate(rm.group(2));
                t = t.substring(0, rm.start()) + '   ' + t.substring(rm.end());
            } else {
                Matcher sm = SINGLE_DATE_P.matcher(t);
                while (sm.find()) endD = normalizeDate(sm.group(1));
                t = SINGLE_DATE_P.matcher(t).replaceAll('   ');
            }
            Matcher gm = GPA_P.matcher(t);
            if (gm.find()) {
                gpa = (gm.group(1) != null ? gm.group(1) : gm.group(2)).replaceAll('\\s+', '');
                t = t.substring(0, gm.start()) + '   ' + t.substring(gm.end());
            } else {
                Matcher pm = PERCENT_P.matcher(t);
                if (pm.find()) { gpa = pm.group(1) + '%'; t = t.substring(0, pm.start()) + '   ' + t.substring(pm.end()); }
            }
            Loc loc = findLocation(t);
            // "Gallaudet University, Washington D.C." - the "city" is the school; keep it for the institution
            if (loc != null && loc.city != null
                && (INSTITUTION_P.matcher(loc.city).find() || ORG_P.matcher(loc.city).find())) loc = null;
            if (loc != null) {
                city = loc.city;
                state = loc.state;
                t = t.substring(0, loc.startIdx) + '   ' + t.substring(loc.endIdx);
            }

            // Degree (+ field of study)
            String degree = null, field = null;
            Matcher dm = DEGREE_P.matcher(t);
            while (dm.find()) {
                String d = dm.group();
                // ", MA" / ", MS" right after a city is a state, not a degree
                String before = t.substring(0, dm.start());
                if (d.length() == 2 && before.trim().endsWith(',')) continue;
                degree = d.trim();
                String after = t.substring(dm.end());
                Matcher fm = FIELD_AFTER_DEGREE_P.matcher(after);
                Integer cutEnd = dm.end();
                if (fm.find() && !INSTITUTION_P.matcher(fm.group(1)).find()) {
                    field = cleanPiece(fm.group(1));
                    cutEnd = dm.end() + fm.end();
                    // "Master of Science in Nursing (MSN)": the abbreviation names the whole degree, so keep it all
                    Matcher am = DEGREE_ABBR_AFTER_P.matcher(after.substring(fm.end()));
                    if (am.find() && !degree.contains('(')) {
                        degree = (degree + ' ' + after.substring(0, fm.end()).trim()).normalizeSpace() + ' (' + am.group(1) + ')';
                        cutEnd += am.end();
                    }
                }
                if (field == null) field = IMPLIED_FIELD.get(degree.replace('.', '').toLowerCase());
                t = t.substring(0, dm.start()) + '   ' + t.substring(cutEnd);
                break;
            }

            // Institution
            String inst = null;
            for (String piece : splitPieces(t, PIECE_SPLIT_NO_AT_P)) {
                if (INSTITUTION_P.matcher(piece).find()) { inst = piece; break; }
            }
            Boolean guessedInst = false;
            Boolean newDegreeEntry = cur == null || cur.get('degree') != null || cur.get('institution') == null;
            if (inst == null && degree != null && newDegreeEntry) {
                for (String piece : splitPieces(t, PIECE_SPLIT_NO_AT_P)) {
                    if (t.contains('(' + piece + ')')) continue; // "(MPAS)" is the degree's abbreviation, not a school
                    if (Pattern.matches('^[A-Z][A-Za-z.&\'\\- ,]{2,80}$', piece)) { inst = piece; guessedInst = true; break; }
                }
            }
            // "Tulane University, New Orleans" → institution + city
            if (inst != null && inst.contains(',')) {
                String head = inst.substringBefore(',').trim();
                String tail = cleanPiece(inst.substringAfter(','));
                // "HUNTER COLLEGE, CUNY" - a short all-caps word is the university system, not a city
                if ((guessedInst || INSTITUTION_P.matcher(head).find()) && String.isNotBlank(tail) && !INSTITUTION_P.matcher(tail).find()
                    && wordCount(tail) <= 3 && Pattern.matches('^[A-Za-z][A-Za-z .]*$', tail)
                    && !Pattern.matches('^[A-Z]{2,4}$', tail)) {
                    inst = head;
                    if (city == null) city = tail;
                }
            }

            inst = trimSentenceStop(inst);
            city = trimSentenceStop(city);
            Boolean hasNewInfo = degree != null || inst != null;
            Boolean startNew = cur == null
                || (degree != null && cur.get('degree') != null)
                || (inst != null && cur.get('institution') != null);
            if (startNew) {
                if (!hasNewInfo) continue; // stray line before any entry
                cur = new Map<String, Object>{
                    'institution' => null, 'degree' => null, 'field' => null, 'city' => null,
                    'state' => null, 'startYear' => null, 'endYear' => null, 'grade' => null
                };
                out.add(cur);
            }
            putIfNull(cur, 'degree', degree);
            putIfNull(cur, 'field', field);
            putIfNull(cur, 'institution', inst);
            putIfNull(cur, 'city', city);
            putIfNull(cur, 'state', state);
            putIfNull(cur, 'startYear', startD);
            putIfNull(cur, 'endYear', endD);
            putIfNull(cur, 'grade', gpa);
        }
        return out;
    }

    // ════════════════════════════════════════════════════════════════════════
    // Skills, certifications, languages, projects, other lists
    // ════════════════════════════════════════════════════════════════════════

    private static final List<String> SOFT_SKILLS = new List<String>{
        'communication', 'leadership', 'teamwork', 'team player', 'problem solving', 'problem-solving',
        'time management', 'critical thinking', 'adaptability', 'attention to detail', 'collaboration',
        'interpersonal', 'customer service', 'patient advocacy', 'organizational', 'multitasking', 'multi-tasking',
        'empathy', 'compassion', 'conflict resolution', 'decision making', 'decision-making', 'flexibility',
        'work ethic', 'self-motivated', 'creativity', 'negotiation', 'mentoring', 'active listening',
        'professionalism', 'dependability', 'reliability', 'emotional intelligence', 'public speaking',
        'presentation skills', 'prioritization', 'bedside manner'
    };

    private static Map<String, Object> parseSkills(List<Line> lines) {
        List<String> technical = new List<String>();
        List<String> soft = new List<String>();
        Set<String> seen = new Set<String>();
        for (Integer li = 0; li < lines.size(); li++) {
            Line l = lines[li];
            String t = l.text;
            // A short category label on its own line ("Operating Systems") followed by its list is not a skill
            if (!l.bullet && li + 1 < lines.size() && splitList(t).size() == 1 && wordCount(t) <= 3
                && !t.contains(':') && t.replaceAll('[^0-9]', '').length() == 0 && isTitleCase(t)
                && Pattern.matches('.*[,|;\\u2022].*', lines[li + 1].text) && splitList(lines[li + 1].text).size() > 1) {
                continue;
            }
            Integer colon = t.indexOf(':');
            if (colon > 0 && colon < 40 && wordCount(t.substring(0, colon)) <= 4) t = t.substring(colon + 1);
            List<String> items = splitList(t);
            if (items.size() == 1 && wordCount(t) > 8) continue; // a sentence, not a list
            for (String item : items) {
                String s = item.replaceAll('^[\\s\\-\\u2013\\u2014*]+|[.\\s]+$', '').trim();
                if (s.length() < 2 || s.length() > 60 || wordCount(s) > 6) continue;
                String key = s.toLowerCase();
                if (seen.contains(key)) continue;
                seen.add(key);
                Boolean isSoft = false;
                for (String softSkill : SOFT_SKILLS) {
                    if (key.contains(softSkill)) { isSoft = true; break; }
                }
                if (isSoft) soft.add(s); else technical.add(s);
            }
        }
        return new Map<String, Object>{
            'technical' => technical, 'soft' => soft, 'tools' => new List<String>(), 'languages' => new List<String>()
        };
    }

    /** Splits on , ; | • · (not inside parentheses) and on runs of 2+ spaces. */
    private static List<String> splitList(String raw) {
        String t = raw.replace(' / ', ' | '); // "Customer Success / Salesforce / SaaS" (but keep "CI/CD")
        List<String> firstPass = new List<String>();
        Integer depth = 0;
        Integer startIdx = 0;
        for (Integer i = 0; i < t.length(); i++) {
            Integer c = t.charAt(i);
            if (c == 40) depth++;                       // (
            else if (c == 41 && depth > 0) depth--;     // )
            else if (depth == 0 && (c == 44 || c == 59 || c == 124 || c == 8226 || c == 183)) { // , ; | • ·
                firstPass.add(t.substring(startIdx, i));
                startIdx = i + 1;
            }
        }
        firstPass.add(t.substring(startIdx));
        List<String> out = new List<String>();
        for (String s : firstPass) {
            for (String part : s.split('\\s{2,}')) {
                if (String.isNotBlank(part)) out.add(part.trim());
            }
        }
        return out;
    }

    private static final Pattern EXPIRY_P = Pattern.compile(
        '(?i)(?:exp(?:ires|iration|iry|\\.)?(?:\\s+date)?|valid\\s+(?:thru|through|until)|renew(?:s|al)(?:\\s+date)?)' +
        '\\s*[:\\-]?\\s*(' + DATE_PART + ')');
    private static final Pattern CRED_ID_P = Pattern.compile(
        '(?i)\\b(?:license|lic\\.?|credential|certificate|cert\\.?|registration|reg\\.?|id)(?![a-z])\\s*(?:no\\.?|number|num|#)?' +
        '\\s*[:#]?\\s*([A-Z0-9][A-Z0-9\\-]{3,})|#\\s*([A-Z0-9][A-Z0-9\\-]{3,})');
    private static final Pattern ISSUER_P = Pattern.compile(
        '(?i)\\b(american heart association|aha|american red cross|red cross|emergency nurses association|ena|aacn|' +
        'ancc|awhonn|ncsbn|board of nursing|state board|comptia|microsoft|amazon|aws|google|cisco|pmi|salesforce|' +
        'oracle|association|board|council|society|commission|udemy|coursera|edx|nptel|trailhead|linkedin learning|' +
        'infosys springboard|great learning|simplilearn|ibm|meta|hackerrank)\\b');
    private static final Pattern CERT_SPLIT_P = Pattern.compile('\\s*(?:\\||\\(|\\)|,|\\s[\\-\\u2013\\u2014]\\s?|\\sby\\s|\\sfrom\\s|\\s{2,})\\s*');
    private static final List<String> QUALIFICATION_ACRONYMS = new List<String>{
        'BLS', 'ACLS', 'PALS', 'NRP', 'TNCC', 'ENPC', 'CCRN', 'PCCN', 'CEN', 'CPEN', 'NIHSS', 'CNOR', 'OCN',
        'CMSRN', 'CNRN', 'CHPN', 'IBCLC', 'RNC-OB', 'RNC-NIC', 'FNP-BC', 'AGACNP-BC', 'CPR'
    };
    private static final Map<String, Pattern> CERT_ACRONYM_P = new Map<String, Pattern>();
    static {
        for (String a : QUALIFICATION_ACRONYMS) {
            CERT_ACRONYM_P.put(a, Pattern.compile('(?<![A-Za-z\\-])' + a.replace('-', '\\-') + '(?![A-Za-z\\-])'));
        }
    }

    private static List<Map<String, Object>> parseCertifications(List<Line> lines, List<Line> allLines) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        for (Line l : lines) {
            String t = l.text;
            if (wordCount(t) > 25) continue;
            String expiry = null, credId = null, dateStr = null, issuer = null;

            Matcher em = EXPIRY_P.matcher(t);
            if (em.find()) { expiry = normalizeDate(em.group(1)); t = t.substring(0, em.start()) + '   ' + t.substring(em.end()); }

            Matcher cm = CRED_ID_P.matcher(t);
            while (cm.find()) {
                String id = cm.group(1) != null ? cm.group(1) : cm.group(2);
                if (id != null && id.replaceAll('[^0-9]', '').length() > 0) {
                    credId = id;
                    // keep "License"/"Certificate" in the name: "NC PA License #PA-034718" → "NC PA License"
                    String kw = cm.group().trim().split('[\\s#:]')[0];
                    String keep = Pattern.matches('(?i)^(licen[cs]e|certificate|certification)$', kw) ? kw : '';
                    t = (String.isBlank(keep) ? t.substring(0, cm.start()) : t.substring(0, cm.start()).trim() + ' ' + keep)
                        + '   ' + t.substring(cm.end());
                    break;
                }
            }

            Matcher rm = RANGE_P.matcher(t);
            if (rm.find()) {
                dateStr = normalizeDate(rm.group(1));
                String endD = normalizeDate(rm.group(2));
                if (expiry == null && endD != 'Present') expiry = endD;
                t = t.substring(0, rm.start()) + '   ' + t.substring(rm.end());
            } else {
                Matcher sm = SINGLE_DATE_P.matcher(t);
                if (sm.find()) { dateStr = normalizeDate(sm.group(1)); t = SINGLE_DATE_P.matcher(t).replaceAll('   '); }
            }
            t = t.replaceAll('(?i)\\b(?:issued|obtained|earned|expires?|expiration|exp\\.?|valid|date)\\b\\s*:?', '   ');

            List<String> pieces = new List<String>();
            for (String p : CERT_SPLIT_P.split(t)) {
                String c = cleanPiece(p);
                if (String.isNotBlank(c)) pieces.add(c);
            }
            if (pieces.isEmpty()) continue;
            String name = pieces[0];
            // A bare acronym followed by its spelled-out name: "VCP – VMware Certified Professional"
            if (pieces.size() > 1 && Pattern.matches('^[A-Z][A-Z0-9\\-]{1,7}$', name) && !ISSUER_P.matcher(pieces[1]).find()) {
                name = name + ' - ' + pieces[1];
            }
            name = trimSentenceStop(name);
            for (Integer i = 1; i < pieces.size(); i++) {
                String p = pieces[i];
                if (issuer == null && (ISSUER_P.matcher(p).find() || US_STATES.containsKey(p.toUpperCase()) ||
                                       STATE_NAME_TO_CODE.containsKey(p.toLowerCase()))) {
                    issuer = p;
                }
            }
            out.add(new Map<String, Object>{
                'name' => name, 'issuer' => issuer, 'date' => dateStr, 'expiryDate' => expiry, 'credentialId' => credId
            });
        }

        // Common clinical certifications mentioned anywhere (e.g. in a summary) but not listed
        for (String acr : QUALIFICATION_ACRONYMS) {
            Boolean listed = false;
            for (Map<String, Object> c : out) {
                if (CERT_ACRONYM_P.get(acr).matcher(String.valueOf(c.get('name'))).find()) { listed = true; break; }
            }
            if (listed) continue;
            for (Line l : allLines) {
                if (CERT_ACRONYM_P.get(acr).matcher(l.text).find()) {
                    out.add(new Map<String, Object>{
                        'name' => acr, 'issuer' => null, 'date' => null, 'expiryDate' => null, 'credentialId' => null
                    });
                    break;
                }
            }
        }
        return out;
    }

    private static final Pattern LANGUAGE_P = Pattern.compile(
        '^([A-Za-z]+(?:\\s[A-Za-z]+){0,2})\\s*(?:[(\\-:\\u2013]\\s*([A-Za-z0-9][A-Za-z0-9 /\\-]*?)\\s*\\)?)?$');

    private static List<Map<String, Object>> parseLanguages(List<Line> lines) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        for (Line l : lines) {
            for (String item : splitList(l.text)) {
                Matcher m = LANGUAGE_P.matcher(item.trim());
                if (m.matches()) {
                    out.add(new Map<String, Object>{ 'language' => m.group(1), 'proficiency' => m.group(2) });
                }
            }
        }
        return out;
    }

    private static List<Map<String, Object>> parseProjects(List<Line> lines) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        Map<String, Object> cur = null;
        for (Line l : lines) {
            String t = l.text;
            Integer colon = t.indexOf(':');
            if (cur != null && colon > 0 && colon < 25 && Pattern.matches('(?i)^(technologies|tech stack|tools|stack)\\s*:.*', t)) {
                List<String> techs = new List<String>();
                for (String s : splitList(t.substring(colon + 1))) techs.add(s);
                cur.put('technologies', techs);
                continue;
            }
            if (cur == null || (!l.bullet && isHeaderLike(l))) {
                String startD = null, endD = null;
                Matcher rm = RANGE_P.matcher(t);
                if (rm.find()) {
                    startD = normalizeDate(rm.group(1));
                    endD = normalizeDate(rm.group(2));
                    t = t.substring(0, rm.start()) + '   ' + t.substring(rm.end());
                }
                String url = null;
                Matcher um = URL_P.matcher(t);
                if (um.find()) { url = um.group(); t = t.replace(url, '   '); }
                // "Project Name | React, Node.js" → name + technologies
                List<String> techs = new List<String>();
                Integer bar = t.indexOf('|');
                if (bar > 0) {
                    for (String s : splitList(t.substring(bar + 1))) {
                        String c = cleanPiece(s);
                        if (String.isNotBlank(c)) techs.add(c);
                    }
                    t = t.substring(0, bar);
                }
                cur = new Map<String, Object>{
                    'name' => cleanPiece(t), 'description' => null, 'technologies' => techs,
                    'url' => url, 'startDate' => startD, 'endDate' => endD
                };
                out.add(cur);
                continue;
            }
            String description = (String) cur.get('description');
            cur.put('description', description == null ? t : description + '\n' + t);
        }
        return out;
    }

    private static List<String> parseReferences(List<Line> lines) {
        List<String> out = new List<String>();
        for (Line l : lines) {
            if (Pattern.matches('(?i).*(upon request|on request|available if requested).*', l.text)) continue;
            out.add(l.text);
        }
        return out;
    }

    private static final Map<String, Pattern> SPECIALTIES = new Map<String, Pattern>{
        'ICU' => Pattern.compile('\\bICU\\b|(?i:\\bintensive care\\b)'),
        'NICU' => Pattern.compile('\\bNICU\\b|(?i:\\bneonatal intensive\\b)'),
        'PICU' => Pattern.compile('\\bPICU\\b|(?i:\\bpediatric intensive\\b)'),
        'CVICU' => Pattern.compile('\\bCVICU\\b'),
        'Emergency Department' => Pattern.compile('\\b(?:ER|ED)\\b|(?i:\\bemergency (?:room|department)\\b)'),
        'Med-Surg' => Pattern.compile('(?i:\\bmed[\\s\\-/]*surg(?:ical)?\\b|\\bmedical[\\s\\-/]+surgical\\b)'),
        'Telemetry' => Pattern.compile('(?i:\\btelemetry\\b)|\\bTele\\b'),
        'Step-Down' => Pattern.compile('(?i:\\bstep[\\s\\-]?down\\b|\\bprogressive care\\b)|\\bPCU\\b'),
        'Labor & Delivery' => Pattern.compile('\\bL\\s?&\\s?D\\b|(?i:\\blabor (?:and|&) delivery\\b)'),
        'Operating Room' => Pattern.compile('(?i:\\boperating room\\b|\\bperi-?operative\\b)'),
        'PACU' => Pattern.compile('\\bPACU\\b|(?i:\\bpost[\\s\\-]?anesthesia\\b)'),
        'Oncology' => Pattern.compile('(?i:\\boncology\\b)'),
        'Pediatrics' => Pattern.compile('(?i:\\bpediatrics?\\b)|\\bPeds\\b'),
        'Behavioral Health' => Pattern.compile('(?i:\\bpsychiatric\\b|\\bbehavioral health\\b|\\bmental health\\b)'),
        'Home Health' => Pattern.compile('(?i:\\bhome health\\b)'),
        'Dialysis' => Pattern.compile('(?i:\\bdialysis\\b)'),
        'Cath Lab' => Pattern.compile('(?i:\\bcath(?:eterization)? lab\\b)'),
        'Hospice' => Pattern.compile('(?i:\\bhospice\\b|\\bpalliative\\b)'),
        'Long-Term Care' => Pattern.compile('(?i:\\blong[\\s\\-]term care\\b|\\bskilled nursing\\b)|\\b(?:LTC|SNF)\\b'),
        'Rehabilitation' => Pattern.compile('(?i:\\brehabilitation\\b)'),
        'Cardiology' => Pattern.compile('(?i:\\bcardiac\\b|\\bcardiology\\b|\\bcardiovascular\\b)')
    };

    private static List<String> findSpecializations(List<Line> lines) {
        List<String> out = new List<String>();
        for (String label : SPECIALTIES.keySet()) {
            Pattern p = SPECIALTIES.get(label);
            for (Line l : lines) {
                if (p.matcher(l.text).find()) { out.add(label); break; }
            }
        }
        return out;
    }

    /**
     * Last word of the name, plus any initials right before it when the name ends in an initial:
     * "Shashank C N" → "C N" (initials are the family name). "John A Smith" stays "Smith".
     */
    private static String lastNameOf(List<String> nameParts) {
        if (nameParts == null || nameParts.isEmpty()) return null;
        Integer k = nameParts.size() - 1;
        if (isInitial(nameParts[k])) {
            while (k > 1 && isInitial(nameParts[k - 1])) k--;
        }
        List<String> tail = new List<String>();
        for (Integer i = k; i < nameParts.size(); i++) tail.add(nameParts[i]);
        return String.join(tail, ' ');
    }

    private static Boolean isInitial(String word) {
        return word != null && Pattern.matches('^[A-Za-z]\\.?$', word);
    }

    private static String buildSummary(Map<String, Object> personal, String title, String company,
                                       Integer years, Map<String, Object> skills) {
        List<String> sentences = new List<String>();
        String name = (String) personal.get('fullName');
        if (title != null) {
            String s = (name != null ? name : 'Candidate') + ' - ' + title + (company != null ? ' at ' + company : '');
            sentences.add(s + '.');
        }
        if (years != null && years > 0) sentences.add(String.valueOf(years) + (years == 1 ? ' year' : ' years') + ' of experience.');
        List<String> tech = (List<String>) skills.get('technical');
        if (tech != null && !tech.isEmpty()) {
            List<String> top = new List<String>();
            for (Integer i = 0; i < Math.min(5, tech.size()); i++) top.add(tech[i]);
            sentences.add('Key skills: ' + String.join(top, ', ') + '.');
        }
        return sentences.isEmpty() ? null : String.join(sentences, ' ');
    }

    // ════════════════════════════════════════════════════════════════════════
    // Small helpers
    // ════════════════════════════════════════════════════════════════════════

    /** Removes a final full stop unless the last word is an abbreviation ("D.C.", "Inc.", "Jr."). */
    private static String trimSentenceStop(String s) {
        if (s == null || !s.endsWith('.')) return s;
        String last = s.trim().substringAfterLast(' ');
        if (String.isBlank(last)) last = s.trim();
        if (last.replaceAll('[^A-Za-z]', '').length() <= 3 || last.countMatches('.') > 1) return s;
        return s.removeEnd('.').trim();
    }

    private static Integer wordCount(String s) {
        return String.isBlank(s) ? 0 : s.trim().split('\\s+').size();
    }

    private static String joinLines(List<Line> lines) {
        if (lines == null || lines.isEmpty()) return null;
        List<String> parts = new List<String>();
        for (Line l : lines) parts.add(l.text);
        return String.join(parts, ' ');
    }

    private static List<String> lineTexts(List<Line> lines) {
        List<String> out = new List<String>();
        for (Line l : lines) out.add(l.text);
        return out;
    }

    private static void putIfNull(Map<String, Object> m, String key, Object value) {
        if (value != null && m.get(key) == null) m.put(key, value);
    }
}
