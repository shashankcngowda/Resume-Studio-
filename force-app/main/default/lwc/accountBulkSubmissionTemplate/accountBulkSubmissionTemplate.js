import { LightningElement, api, track } from 'lwc';
import { ShowToastEvent }         from 'lightning/platformShowToastEvent';
import { FlowNavigationFinishEvent } from 'lightning/flowSupport';

import getAllStageConfigs             from '@salesforce/apex/AccountSubmissionTemplateController.getAllStageConfigs';
import getBulkAccountTemplateDetails  from '@salesforce/apex/AccountSubmissionTemplateController.getBulkAccountTemplateDetails';
import saveBulkAccountTemplate        from '@salesforce/apex/AccountSubmissionTemplateController.saveBulkAccountTemplate';
import getBulkLinkedJobCounts         from '@salesforce/apex/AccountSubmissionTemplateController.getBulkLinkedJobCounts';
import getAccountNames                from '@salesforce/apex/AccountSubmissionTemplateController.getAccountNames';

export default class AccountBulkSubmissionTemplate extends LightningElement {

    @api accountNames; // no-op — kept for Flow compatibility

    // ── accountIds: passed by the Flow (Account_Bulk_Submission_Template) ────
    @api
    get accountIds() {
        return this._accountIds;
    }
    set accountIds(value) {
        const parsed = this._parseIds(value);
        if (parsed.length > 0) {
            this._accountIds = parsed;
            this.loadData();
        }
    }

    _parseIds(value) {
        let candidates = [];
        if (Array.isArray(value)) {
            candidates = value;
        } else if (typeof value === 'string' && value.trim()) {
            candidates = value.split(',');
        }
        return candidates
            .map(s => (s || '').trim())
            .filter(s => /^[a-zA-Z0-9]{15,18}$/.test(s));
    }

    @track canvasData           = [];
    @track paletteData          = [];
    @track isModalOpen          = false;
    @track isLoading            = false;
    @track isSaving             = false;
    @track isDirty              = false;
    @track templateName         = '';
    @track defaultAttachmentMode= '';
    @track notificationMessage  = '';
    @track notificationType     = ''; // 'error' | 'success' | 'warning'
    @track activeTab            = 'Permanent'; // 'Permanent' | 'Temporary'

    // ── Two independent canvas state objects ──
    @track permanentCanvas = { canvasData: [], templateName: '', templateRecordId: null, defaultAttachmentMode: '', originalCanvasData: '[]', originalTemplateName: '', originalDefaultAttachmentMode: '' };
    @track temporaryCanvas = { canvasData: [], templateName: '', templateRecordId: null, defaultAttachmentMode: '', originalCanvasData: '[]', originalTemplateName: '', originalDefaultAttachmentMode: '' };

    get attachmentModeOptions() {
        return [
            { label: 'Separate (Default)', value: 'Separate' },
            { label: 'Merge', value: 'Merge' }
        ];
    }

    _accountIds         = [];
    _accountJobCounts   = {};
    _accountHasTemplate = {};
    _accountNamesMap    = {};
    _originalCanvasData = '[]';
    _allConfigsMap      = {};
    _draggedKey         = null;

    async loadData() {
        if (!this._accountIds.length) return;
        this.isLoading = true;
        try {
            const [configs, bulkDetails, jobCounts, names] = await Promise.all([
                getAllStageConfigs(),
                getBulkAccountTemplateDetails({ accountIds: this._accountIds }),
                getBulkLinkedJobCounts({ accountIds: this._accountIds }),
                getAccountNames({ accountIds: this._accountIds })
            ]);

            this._accountNamesMap = names || {};

            this._allConfigsMap = {};
            (configs || []).forEach(c => {
                this._allConfigsMap[c.stageKey] = c;
            });

            this._accountJobCounts = jobCounts || {};

            this._accountHasTemplate = {};
            this._accountIds.forEach(id => {
                const detail = (bulkDetails || {})[id];
                this._accountHasTemplate[id] = !!(detail &&
                    ((detail.permanentStages && detail.permanentStages.length > 0) ||
                     (detail.temporaryStages && detail.temporaryStages.length > 0)));
            });

            // Build each tab's canvas independently
            this.permanentCanvas = this._buildTabCanvas(bulkDetails, 'permanent');
            this.temporaryCanvas = this._buildTabCanvas(bulkDetails, 'temporary');

            // Keep legacy canvasData pointing to active tab
            this.canvasData            = this.currentCanvas.canvasData;
            this.templateName          = this.currentCanvas.templateName;
            this.defaultAttachmentMode = this.currentCanvas.defaultAttachmentMode;
            this._originalCanvasData   = this.currentCanvas.originalCanvasData;
            this.isDirty = false;

        } catch (error) {
            this.showToast('Error', this.getErrorMessage(error), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    _buildTabCanvas(bulkDetails, type) {
        // type: 'permanent' | 'temporary'
        const stagesKey  = type + 'Stages';
        const nameKey    = type + 'TemplateName';
        const idKey      = type + 'TemplateRecordId';
        const modeKey    = type + 'DefaultAttachmentMode';

        const allTemplates = this._accountIds.map(id => {
            const detail = (bulkDetails || {})[id];
            return JSON.stringify((detail && detail[stagesKey]) || []);
        });
        const allIdentical = allTemplates.every(t => t === allTemplates[0]);

        let loadedCanvas = [];

        if (allIdentical && ((bulkDetails || {})[this._accountIds[0]]?.[stagesKey] || []).length > 0) {
            const firstDetail = (bulkDetails || {})[this._accountIds[0]];
            const savedStages = firstDetail[stagesKey];
            let savedKeys = new Set();
            (savedStages || []).forEach(saved => {
                const config = this._allConfigsMap[saved.stageKey];
                if (config && saved.isActive) {
                    savedKeys.add(saved.stageKey);
                    loadedCanvas.push({
                        key:        saved.stageKey,
                        label:      config.label,
                        iconName:   config.iconName,
                        index:      saved.stageIndex,
                        isRequired: config.isDefaultRequired ? true : saved.isRequired,
                        isLocked:   config.isDefaultRequired,
                        documentCount: saved.documentCount || 0,
                        showCountControl: config.showCountControl
                    });
                }
            });
            Object.values(this._allConfigsMap).forEach(config => {
                if (config.isDefaultRequired && !savedKeys.has(config.stageKey)) {
                    loadedCanvas.push({
                        key:        config.stageKey,
                        label:      config.label,
                        iconName:   config.iconName,
                        index:      config.stageKey === 'Resume' ? 0 : 999,
                        isRequired: true,
                        isLocked:   true,
                        documentCount: 0,
                        showCountControl: config.showCountControl
                    });
                }
            });

            const allNames = this._accountIds.map(id => ((bulkDetails || {})[id]?.[nameKey] || ''));
            const allNamesIdentical = allNames.every(n => n === allNames[0]);
            const tmplName = (allNamesIdentical && allNames[0]) ? allNames[0] : '';
            
            const allModes = this._accountIds.map(id => ((bulkDetails || {})[id]?.[modeKey] || ''));
            const allModesIdentical = allModes.every(m => m === allModes[0]);
            const defaultMode = (allModesIdentical && allModes[0]) ? allModes[0] : '';

            const allIds = this._accountIds.map(id => ((bulkDetails || {})[id]?.[idKey] || null));
            const allIdsIdentical = allIds.every(i => i === allIds[0]);
            const tmplRecordId = (allIdsIdentical && allIds[0]) ? allIds[0] : null;

            loadedCanvas.sort((a, b) => a.index - b.index);
            loadedCanvas = this._reindex(loadedCanvas);
            return { canvasData: loadedCanvas, templateName: tmplName, templateRecordId: tmplRecordId, defaultAttachmentMode: defaultMode, originalCanvasData: JSON.stringify(loadedCanvas), originalTemplateName: tmplName, originalDefaultAttachmentMode: defaultMode };
        } else {
            Object.values(this._allConfigsMap).forEach(config => {
                if (config.isDefaultRequired) {
                    loadedCanvas.push({
                        key:        config.stageKey,
                        label:      config.label,
                        iconName:   config.iconName,
                        index:      config.stageKey === 'Resume' ? 0 : 999,
                        isRequired: true,
                        isLocked:   true,
                        documentCount: 0,
                        showCountControl: config.showCountControl
                    });
                }
            });
            loadedCanvas = this._reindex(loadedCanvas);
            return { canvasData: loadedCanvas, templateName: '', templateRecordId: null, defaultAttachmentMode: '', originalCanvasData: JSON.stringify(loadedCanvas), originalTemplateName: '', originalDefaultAttachmentMode: '' };
        }
    }

    // ── Tab support ───────────────────────────────────────────────────────────
    get currentCanvas() {
        return this.activeTab === 'Permanent' ? this.permanentCanvas : this.temporaryCanvas;
    }
    get isPermanentTab()    { return this.activeTab === 'Permanent'; }
    get permanentTabClass() { return 'bulk-tab-btn' + (this.activeTab === 'Permanent' ? ' bulk-tab-btn--active bulk-tab-btn--permanent' : ''); }
    get temporaryTabClass() { return 'bulk-tab-btn' + (this.activeTab === 'Temporary' ? ' bulk-tab-btn--active bulk-tab-btn--temporary' : ''); }

    handleTabSwitch(event) {
        // Sync current state to the active canvas before switching
        if (this.activeTab === 'Permanent') {
            this.permanentCanvas = { ...this.permanentCanvas, canvasData: [...this.canvasData], templateName: this.templateName, defaultAttachmentMode: this.defaultAttachmentMode };
        } else {
            this.temporaryCanvas = { ...this.temporaryCanvas, canvasData: [...this.canvasData], templateName: this.templateName, defaultAttachmentMode: this.defaultAttachmentMode };
        }

        this.activeTab             = event.currentTarget.dataset.tab;
        this.canvasData            = [...this.currentCanvas.canvasData];
        this.templateName          = this.currentCanvas.templateName;
        this.defaultAttachmentMode = this.currentCanvas.defaultAttachmentMode;
        this._originalCanvasData   = this.currentCanvas.originalCanvasData;
        this.markDirty();
    }

    get selectedCount()   { return this._accountIds.length; }
    get isCanvasEmpty()   { return this.canvasData.length === 0; }
    get paletteStages()   { return this.paletteData; }
    get totalCount()      { return this.canvasData.length; }
    get requiredCount()   { return this.canvasData.filter(s => s.isRequired).length; }

    get totalLinkedJobs() {
        return Object.values(this._accountJobCounts).reduce((sum, n) => sum + (n || 0), 0);
    }
    get hasJobsAcrossAccounts() { return this.totalLinkedJobs > 0; }

    get hasConflicts() {
        const hasAnyTemplate = Object.values(this._accountHasTemplate).some(Boolean);
        const first = Object.values(this._accountHasTemplate)[0];
        const allSame = Object.values(this._accountHasTemplate).every(v => v === first);
        return hasAnyTemplate && !allSame;
    }

    get accountChips() {
        return this._accountIds.map(id => ({
            id,
            name:        this._accountNamesMap[id] || id,
            hasTemplate: this._accountHasTemplate[id] || false
        }));
    }

    get canvasStages() {
        const total = this.canvasData.length;
        return this.canvasData.map((s, i) => ({
            ...s,
            isFirst:             i === 0,
            isLast:              i === total - 1,
            rowClass:            'bulk-stage-row bulk-stage-row--active',
            requiredToggleClass: s.isRequired ? 'bulk-toggle bulk-toggle--on' : 'bulk-toggle',
            requiredLabel:       s.isRequired ? 'Yes' : 'No',
            isRequiredStr:       String(s.isRequired),
            isDraggable:         s.key !== 'Review'
        }));
    }

    handleDragStart(event) {
        this._draggedKey = event.currentTarget.dataset.key;
        event.dataTransfer.effectAllowed = 'move';
        event.currentTarget.classList.add('bulk-row-dragging');
    }
    handleDragOver(event) {
        event.preventDefault();
        event.dataTransfer.dropEffect = 'move';
        if (event.currentTarget.dataset.key !== this._draggedKey) {
            event.currentTarget.classList.add('bulk-row-drag-over');
        }
    }
    handleDragLeave(event) {
        event.currentTarget.classList.remove('bulk-row-drag-over');
    }
    handleDrop(event) {
        event.preventDefault();
        event.currentTarget.classList.remove('bulk-row-drag-over');
        const droppedKey = event.currentTarget.dataset.key;
        if (this._draggedKey && this._draggedKey !== droppedKey) {
            const dragIdx = this.canvasData.findIndex(s => s.key === this._draggedKey);
            const dropIdx = this.canvasData.findIndex(s => s.key === droppedKey);
            if (dragIdx > -1 && dropIdx > -1) {
                const newData = [...this.canvasData];
                const [item]  = newData.splice(dragIdx, 1);
                newData.splice(dropIdx, 0, item);
                this.canvasData = newData;
                this.reindexCanvas();
                this.markDirty();
            }
        }
        this.cleanupDragStyles();
        this._draggedKey = null;
    }
    handleDragOverContainer(event) { event.preventDefault(); }
    cleanupDragStyles() {
        this.template.querySelectorAll('.bulk-stage-row').forEach(row => {
            row.classList.remove('bulk-row-dragging', 'bulk-row-drag-over');
        });
    }

    openSettingsModal() {
        const canvasKeys = new Set(this.canvasData.map(s => s.key));
        this.paletteData = Object.values(this._allConfigsMap).map(config => ({
            key:        config.stageKey,
            label:      config.label,
            iconName:   config.iconName,
            isSelected: config.isDefaultRequired || canvasKeys.has(config.stageKey),
            isLocked:   config.isDefaultRequired,
            itemClass:  config.isDefaultRequired
                            ? 'bulk-palette-item bulk-palette-item--locked'
                            : 'bulk-palette-item'
        }));
        this.isModalOpen = true;
    }
    closeSettingsModal() { this.isModalOpen = false; }

    handlePaletteSelection(event) {
        const key     = event.currentTarget.dataset.key;
        const checked = event.target.checked;
        this.paletteData = this.paletteData.map(item =>
            item.key === key && !item.isLocked ? { ...item, isSelected: checked } : item
        );
    }

    applySettings() {
        let newCanvas = [...this.canvasData];
        this.paletteData.forEach(item => {
            const exists = newCanvas.find(s => s.key === item.key);
            if (item.isSelected && !exists) {
                const config = this._allConfigsMap[item.key];
                newCanvas.push({
                    key:        config.stageKey,
                    label:      config.label,
                    iconName:   config.iconName,
                    isRequired: config.isDefaultRequired || false,
                    isLocked:   config.isDefaultRequired,
                    documentCount: 0,
                    showCountControl: config.showCountControl
                });
            } else if (!item.isSelected && exists && !exists.isLocked) {
                newCanvas = newCanvas.filter(s => s.key !== item.key);
            }
        });
        this.canvasData = newCanvas;
        this.reindexCanvas();
        this.markDirty();
        this.closeSettingsModal();
    }

    handleRemoveFromCanvas(event) {
        const key   = event.currentTarget.dataset.key;
        const stage = this.canvasData.find(s => s.key === key);
        if (stage && stage.isLocked) return;
        this.canvasData = this.canvasData.filter(s => s.key !== key);
        this.reindexCanvas();
        this.markDirty();
    }
    handleToggleRequired(event) {
        const key = event.currentTarget.dataset.key;
        this.canvasData = this.canvasData.map(s =>
            s.key === key && !s.isLocked ? { ...s, isRequired: !s.isRequired } : s
        );
        this.markDirty();
    }

    handleIncrementCount(event) {
        const key = event.currentTarget.dataset.key;
        this.canvasData = this.canvasData.map(s => {
            if (s.key === key) {
                const currentCount = s.documentCount || 0;
                return { ...s, documentCount: currentCount + 1 };
            }
            return s;
        });
        this.markDirty();
    }

    handleDecrementCount(event) {
        const key = event.currentTarget.dataset.key;
        this.canvasData = this.canvasData.map(s => {
            if (s.key === key) {
                const currentCount = s.documentCount || 0;
                return { ...s, documentCount: currentCount > 0 ? currentCount - 1 : 0 };
            }
            return s;
        });
        this.markDirty();
    }

    handleReset() {
        this.canvasData = JSON.parse(this._originalCanvasData);
        this.isDirty    = false;
    }

    handleTemplateNameChange(event) {
        this.templateName = event.detail.value;
        if (this.activeTab === 'Permanent') {
            this.permanentCanvas = { ...this.permanentCanvas, templateName: event.detail.value };
        } else {
            this.temporaryCanvas = { ...this.temporaryCanvas, templateName: event.detail.value };
        }
        this.markDirty();
    }

    handleAttachmentModeChange(event) {
        this.defaultAttachmentMode = event.detail.value;
        if (this.activeTab === 'Permanent') {
            this.permanentCanvas = { ...this.permanentCanvas, defaultAttachmentMode: event.detail.value };
        } else {
            this.temporaryCanvas = { ...this.temporaryCanvas, defaultAttachmentMode: event.detail.value };
        }
        this.markDirty();
    }

    async handleSave() {
        if (!this._accountIds.length) {
            this.showToast('Error', 'No accounts selected.', 'error');
            return;
        }

        const inputCmp = this.template.querySelector('.bulk-name-input');
        if (inputCmp && !inputCmp.checkValidity()) {
            inputCmp.reportValidity();
            return;
        }

        this.isSaving = true;
        try {
            const payload = this.canvasData.map(s => ({
                stageKey:   s.key,
                stageIndex: s.index,
                isRequired: s.isRequired,
                isActive:   true,
                documentCount: s.documentCount || 0
            }));

            const result = await saveBulkAccountTemplate({
                accountIds:   this._accountIds,
                stagesJson:   JSON.stringify(payload),
                templateName: this.templateName || '',
                templateType: this.activeTab,
                defaultAttachmentMode: this.defaultAttachmentMode || '',
                templateId:   this.currentCanvas.templateRecordId
            });

            // Update saved state for this tab
            if (this.activeTab === 'Permanent') {
                this.permanentCanvas = { ...this.permanentCanvas, canvasData: [...this.canvasData], originalCanvasData: JSON.stringify(this.canvasData), originalTemplateName: this.templateName, originalDefaultAttachmentMode: this.defaultAttachmentMode };
            } else {
                this.temporaryCanvas = { ...this.temporaryCanvas, canvasData: [...this.canvasData], originalCanvasData: JSON.stringify(this.canvasData), originalTemplateName: this.templateName, originalDefaultAttachmentMode: this.defaultAttachmentMode };
            }

            this._originalCanvasData = JSON.stringify(this.canvasData);
            this.isDirty = false;

            const accountsUpdated = result?.accountsUpdated || this._accountIds.length;
            this.showToast('Success', `Template saved to ${accountsUpdated} account(s).`, 'success');
            
            // Auto-redirect removed per user request

        } catch (error) {
            this.showToast('Error', this.getErrorMessage(error), 'error');
        } finally {
            this.isSaving = false;
        }
    }

    handleClose() {
        this.dispatchEvent(new FlowNavigationFinishEvent());
    }

    _reindex(canvasData) {
        // Always keep 'Review' pinned as the last stage
        const review    = canvasData.filter(s => s.key === 'Review');
        const others    = canvasData.filter(s => s.key !== 'Review');
        return [...others, ...review].map((s, i) => ({ ...s, index: i + 1 }));
    }

    reindexCanvas() {
        // Always keep 'Review' pinned as the last stage
        const nonReview = this.canvasData.filter(s => s.key !== 'Review');
        const review    = this.canvasData.filter(s => s.key === 'Review');
        const ordered   = [...nonReview, ...review];
        this.canvasData = ordered.map((s, i) => ({ ...s, index: i + 1 }));
    }
    markDirty() {
        const dataDirty = JSON.stringify(this.canvasData) !== this._originalCanvasData;
        const nameDirty = this.templateName !== this.currentCanvas.originalTemplateName;
        const modeDirty = this.defaultAttachmentMode !== this.currentCanvas.originalDefaultAttachmentMode;
        this.isDirty = dataDirty || nameDirty || modeDirty;
    }

    // ── Inline Notification ────────────────────────────────────────────────────
    get hasNotification()    { return !!this.notificationMessage; }
    get notificationIcon() {
        if (this.notificationType === 'error')   return 'utility:error';
        if (this.notificationType === 'success') return 'utility:success';
        return 'utility:warning';
    }
    get notificationClass() {
        return 'bulk-notification bulk-notification--' + (this.notificationType || 'warning');
    }
    dismissNotification() {
        this.notificationMessage = '';
        this.notificationType    = '';
    }
    showNotification(message, type) {
        this.notificationMessage = message;
        this.notificationType    = type || 'error';
        // Auto-dismiss success after 4 seconds
        if (type === 'success') {
            setTimeout(() => { this.notificationMessage = ''; this.notificationType = ''; }, 4000);
        }
    }

    showToast(title, message, variant) {
        // Also dispatch toast for non-Flow contexts
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
        // Always show inline notification (visible inside Flow modal)
        this.showNotification(message, variant);
    }
    getErrorMessage(error) {
        if (Array.isArray(error?.body))               return error.body.map(e => e.message).join(', ');
        if (typeof error?.body?.message === 'string') return error.body.message;
        if (typeof error?.message === 'string')       return error.message;
        return 'Unknown error';
    }
}