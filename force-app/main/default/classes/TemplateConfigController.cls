/**
 * TemplateConfigController
 * ─────────────────────────────────────────────────────────────────────────────
 * Serves template categories and template records dynamically from Custom
 * Metadata Types:
 *   · Resume_Template_Category__mdt  (sidebar categories)
 *   · RSP_Template__mdt              (individual templates)
 *
 * This replaces all hardcoded ALL_TEMPLATES / CATEGORY_DEFS arrays in:
 *   · rspPreview.js  (Resume Studio sidebar + preview)
 *   · rspLayout.js   (active template name lookup)
 *   · JobTemplateController.getTemplates() (job template picker)
 * ─────────────────────────────────────────────────────────────────────────────
 */
public with sharing class TemplateConfigController {

    /**
     * Returns the full Resume Studio configuration in a single callout:
     *   { categories: [...], templates: [...] }
     *
     * categories — sorted by Sort_Order__c, only active records:
     *   { value, label, icon, sub, accent }
     *
     * templates  — sorted by Sort_Order__c, only active records
     *   with Context__c IN ('ResumeStudio','Both'):
     *   { id, name, category, vfPage }
     */
    @AuraEnabled(cacheable=true)
    public static Map<String, Object> getResumeStudioConfig() {
        List<Map<String, Object>> categories = new List<Map<String, Object>>();
        List<Map<String, Object>> templates  = new List<Map<String, Object>>();

        // ── Categories ────────────────────────────────────────────────────────
        for (Resume_Template_Category__mdt cat : [
            SELECT Label, DeveloperName, Icon__c, Subtitle__c,
                   Accent_Color__c, Sort_Order__c
            FROM   Resume_Template_Category__mdt
            WHERE  Is_Active__c = true
            WITH   USER_MODE
            ORDER BY Sort_Order__c ASC NULLS LAST
        ]) {
            Map<String, Object> row = new Map<String, Object>();
            row.put('value',  cat.DeveloperName);
            row.put('label',  cat.Label);
            row.put('icon',   cat.Icon__c        != null ? cat.Icon__c        : '');
            row.put('sub',    cat.Subtitle__c    != null ? cat.Subtitle__c    : '');
            row.put('accent', cat.Accent_Color__c != null ? cat.Accent_Color__c : 'blue');
            categories.add(row);
        }

        // ── Templates ─────────────────────────────────────────────────────────
        for (RSP_Template__mdt tmpl : [
            SELECT Label, DeveloperName, Template_ID__c, Category_Name__c,
                   VF_Page_Name__c, Sort_Order__c, Is_Default__c
            FROM   RSP_Template__mdt
            WHERE  Is_Active__c = true
            AND    Context__c IN ('ResumeStudio', 'Both')
            WITH   USER_MODE
            ORDER BY Sort_Order__c ASC NULLS LAST
        ]) {
            Map<String, Object> row = new Map<String, Object>();
            row.put('id',       tmpl.Template_ID__c);
            row.put('name',     tmpl.Label);
            row.put('category', tmpl.Category_Name__c != null ? tmpl.Category_Name__c : '');
            row.put('vfPage',   tmpl.VF_Page_Name__c  != null ? tmpl.VF_Page_Name__c  : 'Resumepdfgenerator');
            row.put('isDefault', tmpl.Is_Default__c == true);
            templates.add(row);
        }

        Boolean showGenerateTemplateButton = false;
        for (Resume_Studio_Action__mdt action : [
            SELECT Is_Active__c FROM Resume_Studio_Action__mdt WHERE DeveloperName = 'Generate_Template' WITH USER_MODE LIMIT 1
        ]) {
            showGenerateTemplateButton = action.Is_Active__c;
        }

        Map<String, Object> config = new Map<String, Object>();
        config.put('categories', categories);
        config.put('templates',  templates);
        config.put('showGenerateTemplateButton', showGenerateTemplateButton);
        return config;
    }

    /**
     * Returns a flat list of templates for the Job Template Selector.
     * Context__c must be 'JobTemplates' or 'Both'.
     * Shape matches the existing JobTemplateController.getTemplates() contract:
     *   { id, name, category, color }
     */
    @AuraEnabled(cacheable=true)
    public static List<Map<String, String>> getJobTemplates() {
        List<Map<String, String>> templates = new List<Map<String, String>>();

        for (RSP_Template__mdt tmpl : [
            SELECT Label, Template_ID__c, Category_Name__c, Color_Hex__c
            FROM   RSP_Template__mdt
            WHERE  Is_Active__c = true
            AND    Context__c IN ('JobTemplates', 'Both')
            WITH   USER_MODE
            ORDER BY Sort_Order__c ASC NULLS LAST
        ]) {
            Map<String, String> row = new Map<String, String>();
            row.put('id',       tmpl.Template_ID__c);
            row.put('name',     tmpl.Label);
            row.put('category', tmpl.Category_Name__c != null ? tmpl.Category_Name__c : '');
            row.put('color',    tmpl.Color_Hex__c     != null ? tmpl.Color_Hex__c     : '#2c3e50');
            templates.add(row);
        }

        return templates;
    }
}