import { LightningElement, api, track, wire } from 'lwc';
import getResumeStudioConfig from '@salesforce/apex/TemplateConfigController.getResumeStudioConfig';

/**
 * rspPreview
 * ─────────────────────────────────────────────────────────────────────────────
 * Template sidebar + live preview canvas for Resume Studio Pro.
 * Receives all data via @api props from the shell (rspLayout) and fires
 * events back up when the user selects a template or creates a custom one.
 *
 * Categories and templates are now driven by Custom Metadata Types
 * (Resume_Template_Category__mdt / Resume_Template__mdt) via
 * TemplateConfigController.getResumeStudioConfig().
 *
 * Responsibilities:
 *   · Renders the collapsible template sidebar (categories → template cards)
 *   · Renders the full-size live preview using the selected template component
 *   · Handles category navigation and sidebar expand/collapse
 *
 * Events dispatched:
 *   rsptemplateselect    — { templateId }  — user clicked a template card
 *   rspcreatecustom      — (no detail)     — user clicked "Create Custom"
 * ─────────────────────────────────────────────────────────────────────────────
 */

export default class RspPreview extends LightningElement {

    // ── Shell-provided data ───────────────────────────────────────────────────
    @api recordId          = '';
    @api selectedTemplateId = 'tmpl1';
    @api photoUrl          = '';
    @api logoUrl           = '';
    @api hiddenFields      = '';
    @api eduOrder          = '';
    @api empOrder          = '';

    // resumeData as a setter so we can bust the preview iframe cache whenever
    // the user saves field changes (e.g. clearing email or phone).
    _resumeData = {};
    @track _previewTs = Date.now();

    @api
    get resumeData() {
        return this._resumeData;
    }
    set resumeData(value) {
        this._resumeData = value || {};
        // Bump the timestamp → forces pdfUrl to recalculate → iframe reloads
        this._previewTs = Date.now();
    }

    @api
    refresh() {
        // Bump timestamp so pdfUrl getter returns a new URL
        this._previewTs = Date.now();
        // Also force the iframe to truly reload by clearing src momentarily
        setTimeout(() => {
            const iframe = this.template.querySelector('.rg-preview-iframe');
            if (iframe) {
                const currentSrc = iframe.src;
                iframe.src = 'about:blank';
                // Restore after a short paint cycle
                setTimeout(() => { iframe.src = currentSrc; }, 50);
            }
        }, 100);
    }

    // ── Dynamic config from Custom Metadata ──────────────────────────────────
    @track _categories = [];
    @track _templates  = [];
    @track showGenerateTemplateButton = false;

    @wire(getResumeStudioConfig)
    wiredConfig({ data, error }) {
        if (data) {
            this._categories = data.categories || [];
            this._templates  = data.templates  || [];
            this.showGenerateTemplateButton = data.showGenerateTemplateButton || false;
        } else if (error) {
            console.error('[rspPreview] Failed to load template config:', error);
        }
    }

    // ── Internal sidebar state ────────────────────────────────────────────────
    @track sidebarExpanded  = true;
    @track selectedCategory = null;

    // ── Sidebar expand / collapse ─────────────────────────────────────────────
    get sidebarClass()       { return this.sidebarExpanded ? 'rg-sidebar rg-sidebar--expanded' : 'rg-sidebar rg-sidebar--collapsed'; }
    get sidebarToggleIcon()  { return this.sidebarExpanded ? 'utility:chevronleft' : 'utility:chevronright'; }
    get sidebarToggleTitle() { return this.sidebarExpanded ? 'Collapse Templates' : 'Expand Templates'; }
    toggleSidebar()          { this.sidebarExpanded = !this.sidebarExpanded; }

    // ── Category grid ────────────────────────────────────────────────────────
    // ── Helper: detect the "All Templates" catch-all category ──────────────────
    // Salesforce auto-generates DeveloperNames from labels, so "All Templates"
    // may become 'All', 'All_Templates', 'AllTemplates', etc.
    _isAllCategory(catValue) {
        if (!catValue) return false;
        const v = catValue.toLowerCase().replace(/_/g, '');
        return v === 'all' || v === 'alltemplates';
    }

    get categoryCards() {
        const totalCount = this._templates.length;
        return this._categories.map(cat => {
            const count = this._isAllCategory(cat.value)
                ? totalCount
                : this._templates.filter(t => t.category === cat.value).length;
            return {
                ...cat,
                count,
                cardClass: [
                    'rg-catcard',
                    `rg-catcard--${cat.accent || 'blue'}`,
                    this.selectedCategory === cat.value ? 'rg-catcard--active' : ''
                ].filter(Boolean).join(' ')
            };
        });
    }

    get hasSelectedCategory()  { return this.selectedCategory !== null; }
    get catGridClass()         { return this.hasSelectedCategory ? 'rg-cat-grid rg-hidden' : 'rg-cat-grid'; }
    get selectedCategoryIcon() {
        if (!this.selectedCategory) return '';
        const def = this._categories.find(d => d.value === this.selectedCategory);
        return def ? def.icon : '';
    }
    get selectedCategoryLabel() {
        if (!this.selectedCategory) return '';
        const def = this._categories.find(d => d.value === this.selectedCategory);
        return def ? def.label : '';
    }

    handleCategorySelect(event) { this.selectedCategory = event.currentTarget.dataset.value; }
    clearCategory()             { this.selectedCategory = null; }

    // ── Template grid (filtered by category) ─────────────────────────────────
    get templateList() {
        if (!this.selectedCategory) return [];
        const filtered = this._isAllCategory(this.selectedCategory)
            ? this._templates
            : this._templates.filter(t => t.category === this.selectedCategory);
        const origin = window.location.origin;
        const logoParam = this.logoUrl ? (this.logoUrl.startsWith('http') ? this.logoUrl : origin + this.logoUrl) : '';
        const ts = Date.now();

        return filtered.map(t => ({
            ...t,
            wrapClass : 'rg-tmpl-card' + (t.id === this.selectedTemplateId ? ' rg-tmpl-active' : ''),
            previewUrl: `/apex/${t.vfPage || 'Resumepdfgenerator'}?contactId=${encodeURIComponent(this.recordId || '')}&templateId=${t.id}&logoUrl=${encodeURIComponent(logoParam)}&ts=${ts}`
        }));
    }

    // ── Preview pane ─────────────────────────────────────────────────────────
    get fullName()    { return `${this.resumeData?.firstName||''} ${this.resumeData?.lastName||''}`.trim(); }
    get initials()    {
        const f = (this.resumeData?.firstName||'').charAt(0).toUpperCase();
        const l = (this.resumeData?.lastName||'').charAt(0).toUpperCase();
        return (f+l)||'CN';
    }
    get previewName() { return this.fullName || 'Candidate Name'; }

    // ── Preview pane iframe url ──────────────────────────────────────────────
    get pdfUrl() {
        const origin = window.location.origin;
        const logoParam = this.logoUrl
            ? (this.logoUrl.startsWith('http') ? this.logoUrl : origin + this.logoUrl)
            : '';

        const t = this._templates.find(temp => temp.id === this.selectedTemplateId)
               || this._templates[0]
               || { id: 'tmpl1', vfPage: 'Resumepdfgenerator' };
        const vfPage = t.vfPage || 'Resumepdfgenerator';

        return `/apex/${vfPage}?contactId=${encodeURIComponent(this.recordId || '')}&templateId=${encodeURIComponent(this.selectedTemplateId || 'tmpl1')}&logoUrl=${encodeURIComponent(logoParam)}&hiddenFields=${encodeURIComponent(this.hiddenFields || '')}&eduOrder=${encodeURIComponent(this.eduOrder || '')}&empOrder=${encodeURIComponent(this.empOrder || '')}&ts=${this._previewTs}`;
    }

    // ── Expose the paper element for html2pdf capture by rspAttach ────────────
    @api
    getPaperElement() {
        return this.template.querySelector('.rg-paper');
    }

    // ── Event handlers ────────────────────────────────────────────────────────
    selectTemplate(event) {
        const templateId = event.currentTarget.dataset.id;
        const t = this._templates.find(temp => temp.id === templateId);
        this.dispatchEvent(new CustomEvent('rsptemplateselect', {
            detail: { templateId, vfPage: t ? t.vfPage : null }
        }));
    }


}