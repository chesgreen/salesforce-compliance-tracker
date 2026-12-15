import { LightningElement, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { refreshApex } from '@salesforce/apex';
import getMyOpenReviews from '@salesforce/apex/ComplianceItemService.getMyOpenReviews';
import markReviewed from '@salesforce/apex/ComplianceItemService.markReviewed';

// Badge style for each Risk Level picklist value.
const RISK_BADGE_CLASS = {
    Critical: 'slds-badge slds-theme_error',
    High: 'slds-badge slds-theme_warning',
    Medium: 'slds-badge',
    Low: 'slds-badge slds-badge_lightest'
};

// Today's date as YYYY-MM-DD in the user's own time zone.
// Apex Date values arrive as the same text format, so they compare as strings.
function todayIso() {
    const now = new Date();
    const month = String(now.getMonth() + 1).padStart(2, '0');
    const day = String(now.getDate()).padStart(2, '0');
    return `${now.getFullYear()}-${month}-${day}`;
}

// Pulls a readable message out of an Apex or wire error.
function errorMessage(error) {
    if (Array.isArray(error?.body)) {
        return error.body.map((e) => e.message).join(', ');
    }
    return error?.body?.message || error?.message || 'Unknown error';
}

export default class MyReviewQueue extends NavigationMixin(LightningElement) {
    reviews = [];
    errorText;
    isLoading = true;
    savingTaskId;
    wiredReviewsResult; // the whole wire result, kept for refreshApex

    @wire(getMyOpenReviews)
    wiredReviews(result) {
        this.wiredReviewsResult = result;
        const { data, error } = result;
        if (data) {
            this.reviews = data;
            this.errorText = undefined;
            this.isLoading = false;
        } else if (error) {
            this.reviews = [];
            this.errorText = errorMessage(error);
            this.isLoading = false;
        }
    }

    get displayRows() {
        const today = todayIso();
        return this.reviews.map((review) => ({
            ...review,
            riskBadgeClass: RISK_BADGE_CLASS[review.riskLevel] || 'slds-badge',
            isOverdue: Boolean(review.taskDueDate) && review.taskDueDate < today,
            isSaving: review.taskId === this.savingTaskId
        }));
    }

    get hasRows() {
        return this.reviews.length > 0;
    }

    get cardTitle() {
        return this.isLoading ? 'My Review Queue' : `My Review Queue (${this.reviews.length})`;
    }

    handleOpenItem(event) {
        event.preventDefault();
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: {
                recordId: event.currentTarget.dataset.itemId,
                objectApiName: 'Compliance_Item__c',
                actionName: 'view'
            }
        });
    }

    async handleMarkReviewed(event) {
        const taskId = event.currentTarget.dataset.taskId;
        this.savingTaskId = taskId;
        try {
            await markReviewed({ taskId });
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Review recorded',
                    message: 'The review task is now Completed.',
                    variant: 'success'
                })
            );
            await refreshApex(this.wiredReviewsResult);
        } catch (error) {
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Could not mark the review',
                    message: errorMessage(error),
                    variant: 'error'
                })
            );
        } finally {
            this.savingTaskId = undefined;
        }
    }
}