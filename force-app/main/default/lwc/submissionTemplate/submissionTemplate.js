import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import STAGE_CONFIG_JSON_FIELD from '@salesforce/schema/Candidate_Submission__c.Stage_Config_JSON__c';
import TEMPLATE_NAME_FIELD from '@salesforce/schema/Candidate_Submission__c.Template_Name__c';

const FIELDS = [STAGE_CONFIG_JSON_FIELD, TEMPLATE_NAME_FIELD];

export default class SubmissionTemplate extends LightningElement {
    @api recordId;
    stages = [];
    error;
    templateName = 'Requirement Stages'; // Default title

    @wire(getRecord, { recordId: '$recordId', fields: FIELDS })
    wiredRecord({ error, data }) {
        if (data) {
            this.error = undefined;
            const nameVal = getFieldValue(data, TEMPLATE_NAME_FIELD);
            if (nameVal) {
                this.templateName = nameVal;
            }
            
            const jsonStr = getFieldValue(data, STAGE_CONFIG_JSON_FIELD);
            if (jsonStr) {
                try {
                    // Stage_Config_JSON__c is a Rich Text field, so it contains HTML tags (e.g., <p>) 
                    // and encoded entities (e.g., &quot;). We use DOMParser to extract the plain text.
                    const doc = new DOMParser().parseFromString(jsonStr, 'text/html');
                    const cleanJsonStr = doc.body.textContent || "";

                    let parsedStages = JSON.parse(cleanJsonStr);
                    // Sort stages by stageIndex to ensure correct order
                    parsedStages.sort((a, b) => a.stageIndex - b.stageIndex);
                    
                    // Add an icon or formatting properties if needed
                    this.stages = parsedStages.map(stage => {
                        return {
                            ...stage,
                            // Add a unique key for iteration
                            id: stage.stageKey + '_' + stage.stageIndex
                        };
                    });
                } catch (e) {
                    console.error('Error parsing Stage_Config_JSON__c', e);
                    this.stages = [];
                }
            } else {
                this.stages = [];
            }
        } else if (error) {
            this.error = error;
            this.stages = [];
            console.error('Error fetching record data', error);
        }
    }

    get hasStages() {
        return this.stages && this.stages.length > 0;
    }
}