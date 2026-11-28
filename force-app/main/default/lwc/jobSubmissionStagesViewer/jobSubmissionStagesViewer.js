import { LightningElement, api, track } from 'lwc';
import getSubmissionTemplate from '@salesforce/apex/SubmissionTemplateController.getSubmissionTemplate';
import getAllStageConfigs from '@salesforce/apex/SubmissionTemplateController.getAllStageConfigs';

export default class JobSubmissionStagesViewer extends LightningElement {
    @api recordId;

    @track stages = [];
    @track isLoading = true;
    @track isInherited = false;
    @track inheritedFromName = '';
    @track templateName = '';
    @track hasError = false;

    connectedCallback() {
        this.loadStages();
    }

    async loadStages() {
        this.isLoading = true;
        this.hasError = false;
        try {
            const [configs, templateResult] = await Promise.all([
                getAllStageConfigs(),
                getSubmissionTemplate({ jobId: this.recordId })
            ]);

            let configMap = {};
            (configs || []).forEach(c => configMap[c.stageKey] = c);

            this.isInherited = templateResult.isInherited || false;
            this.inheritedFromName = templateResult.inheritedFromName || '';
            this.templateName = templateResult.templateName || '';

            let loadedStages = [];
            let savedKeys = new Set();
            const savedStages = templateResult.stages || [];

            savedStages.forEach(saved => {
                const config = configMap[saved.stageKey];
                if (config && saved.isActive) {
                    savedKeys.add(saved.stageKey);
                    loadedStages.push({
                        key: saved.stageKey,
                        label: config.label,
                        iconName: config.iconName,
                        index: saved.stageIndex,
                        isRequired: config.isDefaultRequired ? true : saved.isRequired,
                        documentCount: saved.documentCount || 0
                    });
                }
            });

            // Enforce default required
            Object.values(configMap).forEach(config => {
                if (config.isDefaultRequired && !savedKeys.has(config.stageKey)) {
                    loadedStages.push({
                        key: config.stageKey,
                        label: config.label,
                        iconName: config.iconName,
                        index: 999,
                        isRequired: true,
                        documentCount: 0
                    });
                }
            });

            loadedStages.sort((a, b) => a.index - b.index);
            
            // Re-index
            const nonReview = loadedStages.filter(s => s.key !== 'Review');
            const review = loadedStages.filter(s => s.key === 'Review');
            this.stages = [...nonReview, ...review].map((s, i) => ({
                ...s,
                displayIndex: i + 1,
                hasCount: s.documentCount > 0,
                badgeClass: s.isRequired ? 'st-badge st-badge--required' : 'st-badge st-badge--optional',
                badgeLabel: s.isRequired ? 'Required' : 'Optional'
            }));

        } catch (e) {
            console.error('Error loading stages:', e);
            this.hasError = true;
        } finally {
            this.isLoading = false;
        }
    }
    
    @api
    invoke() {
        // Expose a way for parent or quick action to refresh if needed
        this.loadStages();
    }

    handleRefresh() {
        this.loadStages();
    }
}