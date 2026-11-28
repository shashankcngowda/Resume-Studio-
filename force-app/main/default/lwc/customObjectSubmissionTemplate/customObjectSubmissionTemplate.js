import { LightningElement, api, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { CloseActionScreenEvent } from 'lightning/actions';

import getAllStageConfigs    from '@salesforce/apex/CustomObjectSubmissionTemplateCtrl.getAllStageConfigs';
import getCustomObjectTemplate   from '@salesforce/apex/CustomObjectSubmissionTemplateCtrl.getCustomObjectTemplate';
import saveCustomObjectTemplate  from '@salesforce/apex/CustomObjectSubmissionTemplateCtrl.saveCustomObjectTemplate';
import deleteCustomObjectTemplate from '@salesforce/apex/CustomObjectSubmissionTemplateCtrl.deleteCustomObjectTemplate';
import getJobTypeMappings    from '@salesforce/apex/CustomObjectSubmissionTemplateCtrl.getJobTypeMappings';

const EMPTY_CANVAS = () => ({
    canvasData:          [],
    templateName:        '',
    isInherited:         false,
    hasParentTemplate:   false,
    inheritedFromName:   '',
    inheritedFromId:     '',
    templateRecordId:    null,
    originalCanvasData:  '[]',
    originalTemplateName: '',
    defaultAttachmentMode: '',
    originalDefaultAttachmentMode: ''
});

export default class CustomObjectSubmissionTemplate extends LightningElement {

    // ─── recordId injected by Quick Action on the Record page ────────────────
    _recordId;

    @track permanentJobTypes = 'Permanent Full Time, Permanent Part Time';
    @track temporaryJobTypes = 'Contract Full Time, Contract Part Time, Per Diem / PRN, Temp To Perm, Part Time';

    @wire(getJobTypeMappings)
    wiredMappings({ error, data }) {
        if (data) {
            if (data.permanent) this.permanentJobTypes = data.permanent;
            if (data.temporary) this.temporaryJobTypes = data.temporary;
        }
    }

    @api
    get recordId() {
        return this._recordId;
    }
    set recordId(value) {
        if (value) {
            this._recordId = value;
            this.loadData();
        }
    }

    // ─── State ────────────────────────────────────────────────────────────────
    @track isModalOpen  = false;
    @track isLoading    = true;
    @track isSaving     = false;
    @track paletteData  = [];

    // Active tab: 'Permanent' | 'Temporary'
    @track activeTab = 'Permanent';

    // Independent canvas state per tab
    @track permanentCanvas = EMPTY_CANVAS();
    @track temporaryCanvas = EMPTY_CANVAS();

    _allConfigsMap = {};
    _draggedKey    = null;

    // ─── Computed: which canvas is active ────────────────────────────────────
    get currentCanvas() {
        return this.activeTab === 'Permanent' ? this.permanentCanvas : this.temporaryCanvas;
    }

    setCurrentCanvas(updater) {
        if (this.activeTab === 'Permanent') {
            this.permanentCanvas = { ...this.permanentCanvas, ...updater(this.permanentCanvas) };
        } else {
            this.temporaryCanvas = { ...this.temporaryCanvas, ...updater(this.temporaryCanvas) };
        }
    }

    // ─── Tab getters ──────────────────────────────────────────────────────────
    get isPermanentTab()    { return this.activeTab === 'Permanent'; }
    get permanentTabClass() { return 'st-tab-btn' + (this.activeTab === 'Permanent' ? ' st-tab-btn--active st-tab-btn--permanent' : ''); }
    get temporaryTabClass() { return 'st-tab-btn' + (this.activeTab === 'Temporary' ? ' st-tab-btn--active st-tab-btn--temporary' : ''); }

    // ─── Canvas getters (from current tab) ───────────────────────────────────
    get canvasData()         { return this.currentCanvas.canvasData; }
    get templateName()       { return this.currentCanvas.templateName; }
    get defaultAttachmentMode() { return this.currentCanvas.defaultAttachmentMode; }
    get isInherited()        { return this.currentCanvas.isInherited; }
    get inheritedFromName()  { return this.currentCanvas.inheritedFromName; }
    get inheritedFromId()    { return this.currentCanvas.inheritedFromId; }

    get isDirty() {
        const c = this.currentCanvas;
        return JSON.stringify(c.canvasData) !== c.originalCanvasData
            || c.templateName !== c.originalTemplateName
            || c.defaultAttachmentMode !== c.originalDefaultAttachmentMode;
    }

    get attachmentModeOptions() {
        return [
            { label: '-- None --', value: '' },
            { label: 'Separate', value: 'Separate' },
            { label: 'Merge', value: 'Merge' }
        ];
    }

    get isCanvasEmpty()       { return this.currentCanvas.canvasData.length === 0; }
    get paletteStages()       { return this.paletteData; }
    get totalCount()          { return this.currentCanvas.canvasData.length; }
    get requiredCount()       { return this.currentCanvas.canvasData.filter(s => s.isRequired).length; }
    get showInheritedBadge()  { return this.currentCanvas.isInherited && !this.isDirty; }
    get inheritedBadgeLabel() { return `Inherited from: ${this.currentCanvas.inheritedFromName}`; }
    get hasOwnTemplate()      { return this.currentCanvas.templateRecordId != null && !this.currentCanvas.isInherited; }
    get removeButtonLabel()   { return this.currentCanvas.hasParentTemplate ? 'Remove Override (Revert to Parent)' : 'Delete Template'; }

    get canvasStages() {
        const total = this.currentCanvas.canvasData.length;
        return this.currentCanvas.canvasData.map((s, i) => ({
            ...s,
            isFirst:             i === 0,
            isLast:              i === total - 1,
            rowClass:            'st-stage-row st-stage-row--active',
            requiredToggleClass: s.isRequired ? 'st-toggle st-toggle--on' : 'st-toggle',
            requiredLabel:       s.isRequired ? 'Yes' : 'No',
            isRequiredStr:       String(s.isRequired),
            isDraggable:         s.key !== 'Review'
        }));
    }

    // ─── Load Data ────────────────────────────────────────────────────────────
    async loadData() {
        this.isLoading = true;
        try {
            const [configs, templateResult] = await Promise.all([
                getAllStageConfigs(),
                getCustomObjectTemplate({ recordId: this.recordId })
            ]);

            // Build config map { stageKey → config }
            this._allConfigsMap = {};
            (configs || []).forEach(c => {
                this._allConfigsMap[c.stageKey] = c;
            });

            // Populate Permanent canvas
            this.permanentCanvas = this._buildCanvas(
                templateResult.permanentStages        || [],
                templateResult.permanentTemplateName  || '',
                templateResult.permanentDefaultAttachmentMode || '',
                templateResult.permanentTemplateRecordId || null,
                templateResult.permanentIsInherited   || false,
                templateResult.permanentInheritedFromName || '',
                templateResult.permanentInheritedFromId   || '',
                templateResult.permanentHasParentTemplate || false
            );

            // Populate Temporary canvas
            this.temporaryCanvas = this._buildCanvas(
                templateResult.temporaryStages        || [],
                templateResult.temporaryTemplateName  || '',
                templateResult.temporaryDefaultAttachmentMode || '',
                templateResult.temporaryTemplateRecordId || null,
                templateResult.temporaryIsInherited   || false,
                templateResult.temporaryInheritedFromName || '',
                templateResult.temporaryInheritedFromId   || '',
                templateResult.temporaryHasParentTemplate || false
            );

        } catch (error) {
            this.showToast('Error', this.getErrorMessage(error), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    _buildCanvas(savedStages, tmplName, defaultAttachmentMode, tmplRecordId, isInherited, inheritedFromName, inheritedFromId, hasParentTemplate) {
        let loadedCanvas = [];
        let savedKeys    = new Set();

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

        // Enforce mandatory defaults not yet saved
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

        loadedCanvas.sort((a, b) => a.index - b.index);
        loadedCanvas = this._reindex(loadedCanvas);

        const inheritedName = isInherited ? '' : (tmplName || '');

        return {
            canvasData:           loadedCanvas,
            templateName:         inheritedName,
            defaultAttachmentMode: defaultAttachmentMode || '',
            isInherited:          isInherited || false,
            hasParentTemplate:    hasParentTemplate || false,
            inheritedFromName:    inheritedFromName || '',
            inheritedFromId:      inheritedFromId   || '',
            templateRecordId:     tmplRecordId,
            originalCanvasData:   JSON.stringify(loadedCanvas),
            originalTemplateName: inheritedName,
            originalDefaultAttachmentMode: defaultAttachmentMode || ''
        };
    }

    // ─── Tab Switch ───────────────────────────────────────────────────────────
    handleTabSwitch(event) {
        this.activeTab = event.currentTarget.dataset.tab;
    }

    // ─── Template Name & Settings ─────────────────────────────────────────────
    handleTemplateNameChange(event) {
        const val = event.detail.value;
        this.setCurrentCanvas(c => ({ templateName: val }));
    }

    handleAttachmentModeChange(event) {
        const val = event.detail.value;
        this.setCurrentCanvas(c => ({ defaultAttachmentMode: val }));
    }

    // ─── Revert to parent ─────────────────────────────────────────────────────
    async handleRevertToParent() {
        const typeName = this.activeTab;
        if (!confirm(`Remove this record's own ${typeName} template and revert to inheriting from parent?`)) return;
        this.isSaving = true;
        try {
            await deleteCustomObjectTemplate({ recordId: this.recordId, templateType: typeName });
            this.showToast('Success', `${typeName} template removed. This record now inherits from its parent.`, 'success');
            await this.loadData();
        } catch (error) {
            this.showToast('Error', this.getErrorMessage(error), 'error');
        } finally {
            this.isSaving = false;
        }
    }

    // ─── Drag & Drop ──────────────────────────────────────────────────────────
    handleDragStart(event) {
        this._draggedKey = event.currentTarget.dataset.key;
        event.dataTransfer.effectAllowed = 'move';
        event.currentTarget.classList.add('st-row-dragging');
    }

    handleDragOver(event) {
        event.preventDefault();
        event.dataTransfer.dropEffect = 'move';
        if (event.currentTarget.dataset.key !== this._draggedKey) {
            event.currentTarget.classList.add('st-row-drag-over');
        }
    }

    handleDragLeave(event) {
        event.currentTarget.classList.remove('st-row-drag-over');
    }

    handleDrop(event) {
        event.preventDefault();
        event.currentTarget.classList.remove('st-row-drag-over');

        const droppedKey = event.currentTarget.dataset.key;
        if (this._draggedKey && this._draggedKey !== droppedKey) {
            const current  = [...this.currentCanvas.canvasData];
            const dragIdx  = current.findIndex(s => s.key === this._draggedKey);
            const dropIdx  = current.findIndex(s => s.key === droppedKey);
            if (dragIdx > -1 && dropIdx > -1) {
                const [item] = current.splice(dragIdx, 1);
                current.splice(dropIdx, 0, item);
                this._updateCanvasData(this._reindex(current));
            }
        }
        this.cleanupDragStyles();
        this._draggedKey = null;
    }

    handleDragOverContainer(event) { event.preventDefault(); }

    cleanupDragStyles() {
        this.template.querySelectorAll('.st-stage-row').forEach(row => {
            row.classList.remove('st-row-dragging', 'st-row-drag-over');
        });
    }

    // ─── Modal & Palette ──────────────────────────────────────────────────────
    openSettingsModal() {
        const canvasKeys = new Set(this.currentCanvas.canvasData.map(s => s.key));
        this.paletteData = Object.values(this._allConfigsMap).map(config => ({
            key:        config.stageKey,
            label:      config.label,
            iconName:   config.iconName,
            isSelected: config.isDefaultRequired || canvasKeys.has(config.stageKey),
            isLocked:   config.isDefaultRequired,
            itemClass:  config.isDefaultRequired
                            ? 'st-palette-item st-palette-item--locked'
                            : 'st-palette-item'
        }));
        this.isModalOpen = true;
    }

    closeSettingsModal() { this.isModalOpen = false; }

    handlePaletteSelection(event) {
        const key     = event.currentTarget.dataset.key;
        const checked = event.target.checked;
        this.paletteData = this.paletteData.map(item =>
            item.key === key && !item.isLocked
                ? { ...item, isSelected: checked }
                : item
        );
    }

    applySettings() {
        let newCanvas = [...this.currentCanvas.canvasData];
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
        this._updateCanvasData(this._reindex(newCanvas));
        this.closeSettingsModal();
    }

    // ─── Canvas Actions ───────────────────────────────────────────────────────
    handleRemoveFromCanvas(event) {
        const key   = event.currentTarget.dataset.key;
        const stage = this.currentCanvas.canvasData.find(s => s.key === key);
        if (stage && stage.isLocked) return;
        this._updateCanvasData(this._reindex(this.currentCanvas.canvasData.filter(s => s.key !== key)));
    }

    handleToggleRequired(event) {
        const key = event.currentTarget.dataset.key;
        this._updateCanvasData(
            this.currentCanvas.canvasData.map(s =>
                s.key === key && !s.isLocked ? { ...s, isRequired: !s.isRequired } : s
            )
        );
    }

    handleIncrementCount(event) {
        const key = event.currentTarget.dataset.key;
        this._updateCanvasData(
            this.currentCanvas.canvasData.map(s => {
                if (s.key === key) {
                    const currentCount = s.documentCount || 0;
                    return { ...s, documentCount: currentCount + 1 };
                }
                return s;
            })
        );
    }

    handleDecrementCount(event) {
        const key = event.currentTarget.dataset.key;
        this._updateCanvasData(
            this.currentCanvas.canvasData.map(s => {
                if (s.key === key) {
                    const currentCount = s.documentCount || 0;
                    return { ...s, documentCount: currentCount > 0 ? currentCount - 1 : 0 };
                }
                return s;
            })
        );
    }

    // ─── Save & Reset ─────────────────────────────────────────────────────────
    handleReset() {
        const c = this.currentCanvas;
        const resetObj = { 
            canvasData: JSON.parse(c.originalCanvasData), 
            templateName: c.originalTemplateName,
            defaultAttachmentMode: c.originalDefaultAttachmentMode
        };
        this.setCurrentCanvas(() => resetObj);
    }

    async handleSave() {
        const inputCmp = this.template.querySelector('.st-name-input');
        if (inputCmp && !inputCmp.checkValidity()) {
            inputCmp.reportValidity();
            return;
        }

        this.isSaving = true;
        try {
            const c       = this.currentCanvas;
            const payload = c.canvasData.map(s => ({
                stageKey:   s.key,
                stageIndex: s.index,
                isRequired: s.isRequired,
                isActive:   true,
                documentCount: s.documentCount || 0
            }));

            await saveCustomObjectTemplate({
                recordId:    this.recordId,
                stagesJson:   JSON.stringify(payload),
                templateName: c.templateName || '',
                templateType: this.activeTab,
                defaultAttachmentMode: c.defaultAttachmentMode || ''
            });

            // Mark saved state
            if (this.activeTab === 'Permanent') {
                this.permanentCanvas = {
                    ...this.permanentCanvas,
                    originalCanvasData:   JSON.stringify(this.permanentCanvas.canvasData),
                    originalTemplateName: this.permanentCanvas.templateName,
                    originalDefaultAttachmentMode: this.permanentCanvas.defaultAttachmentMode,
                    isInherited:          false
                };
            } else {
                this.temporaryCanvas = {
                    ...this.temporaryCanvas,
                    originalCanvasData:   JSON.stringify(this.temporaryCanvas.canvasData),
                    originalTemplateName: this.temporaryCanvas.templateName,
                    originalDefaultAttachmentMode: this.temporaryCanvas.defaultAttachmentMode,
                    isInherited:          false
                };
            }

            this.showToast('Success', `${this.activeTab} submission template saved.`, 'success');
            this.dispatchEvent(new CloseActionScreenEvent());

        } catch (error) {
            this.showToast('Error', this.getErrorMessage(error), 'error');
        } finally {
            this.isSaving = false;
        }
    }

    // ─── Utilities ────────────────────────────────────────────────────────────
    _reindex(canvasData) {
        // Always keep 'Review' pinned as the last stage
        const review    = canvasData.filter(s => s.key === 'Review');
        const others    = canvasData.filter(s => s.key !== 'Review');
        return [...others, ...review].map((s, i) => ({ ...s, index: i + 1 }));
    }

    _updateCanvasData(newData) {
        if (this.activeTab === 'Permanent') {
            this.permanentCanvas = { ...this.permanentCanvas, canvasData: newData };
        } else {
            this.temporaryCanvas = { ...this.temporaryCanvas, canvasData: newData };
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    getErrorMessage(error) {
        if (Array.isArray(error?.body))               return error.body.map(e => e.message).join(', ');
        if (typeof error?.body?.message === 'string') return error.body.message;
        if (typeof error?.message === 'string')       return error.message;
        return 'Unknown error';
    }
}
