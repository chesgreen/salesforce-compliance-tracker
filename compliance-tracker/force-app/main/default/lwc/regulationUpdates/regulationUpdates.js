import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import REGULATION_FIELD from '@salesforce/schema/Compliance_Item__c.Regulation__c';
import getRegulationUpdates from '@salesforce/apex/FederalRegisterService.getRegulationUpdates';

export default class RegulationUpdates extends LightningElement {
    @api recordId;
    updates = [];
    error;
    isLoading = true;

    // The item's Regulation__c (Lightning Data Service) – shown as the search term
    @wire(getRecord, { recordId: '$recordId', fields: [REGULATION_FIELD] })
    record;

    // Apex callout through the Named Credential; cacheable, so @wire works
    @wire(getRegulationUpdates, { itemId: '$recordId' })
    wiredUpdates({ data, error }) {
        if (data) {
            this.updates = data;
            this.error = undefined;
            this.isLoading = false;
        } else if (error) {
            this.updates = [];
            this.error = errorMessage(error);
            this.isLoading = false;
        }
    }

    get regulation() {
        return this.record?.data ? getFieldValue(this.record.data, REGULATION_FIELD) : undefined;
    }

    get noRegulation() {
        return Boolean(this.record?.data) && !this.regulation;
    }

    get hasUpdates() {
        return this.updates.length > 0;
    }

    get cardTitle() {
        return this.hasUpdates ? `Regulation Updates (${this.updates.length})` : 'Regulation Updates';
    }
}

function errorMessage(error) {
    if (Array.isArray(error?.body)) {
        return error.body.map((e) => e.message).join(', ');
    }
    return error?.body?.message || 'Could not load regulation updates.';
}