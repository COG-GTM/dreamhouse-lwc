import { LightningElement, api, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import {
    getRecord,
    getFieldValue,
    notifyRecordUpdateAvailable
} from 'lightning/uiRecordApi';
import { reduceErrors } from 'c/ldsUtils';
import getOffers from '@salesforce/apex/OfferController.getOffers';
import submitOffer from '@salesforce/apex/OfferController.submitOffer';
import approveOffer from '@salesforce/apex/OfferController.approveOffer';
import acceptOffer from '@salesforce/apex/OfferController.acceptOffer';
import rejectOffer from '@salesforce/apex/OfferController.rejectOffer';
import STATUS_FIELD from '@salesforce/schema/Property__c.Status__c';
import PRICE_FIELD from '@salesforce/schema/Property__c.Price__c';

export const APPROVAL_THRESHOLD_PERCENT = 10;
const OPEN_STATUSES = ['Submitted', 'Needs Approval', 'Approved'];
const ACCEPTABLE_STATUSES = ['Submitted', 'Approved'];
const UNAVAILABLE_PROPERTY_STATUSES = ['Under Agreement', 'Closed'];
const BADGE_CLASSES = {
    Submitted: 'slds-badge',
    'Needs Approval': 'slds-badge slds-theme_warning',
    Approved: 'slds-badge slds-badge_inverse',
    Accepted: 'slds-badge slds-theme_success',
    Rejected: 'slds-badge slds-theme_error'
};

// Matches OfferService.percentBelowAsking: one decimal place, half up.
export function percentBelowAsking(askingPrice, amount) {
    if (!askingPrice || askingPrice <= 0 || !amount) {
        return null;
    }
    const raw = ((askingPrice - amount) / askingPrice) * 100;
    const tenths = Math.round(Number((Math.abs(raw) * 10).toPrecision(12)));
    return (Math.sign(raw) * tenths) / 10;
}

function percentLabel(percent) {
    if (percent === null || percent === undefined) {
        return '';
    }
    const value = Number(percent);
    return value < 0
        ? `${Math.abs(value).toFixed(1)}% above asking`
        : `${value.toFixed(1)}% below asking`;
}

export default class PropertyOffers extends LightningElement {
    @api recordId;

    buyerName = '';
    amount;
    askingPrice;
    propertyStatus;
    canApprove = false;
    offers = [];
    error;
    isBusy = false;
    wiredPropertyKey;
    loadSequence = 0;

    connectedCallback() {
        this.loadOffers();
    }

    // Reload when the property's status or price is edited on the record page.
    @wire(getRecord, {
        recordId: '$recordId',
        fields: [STATUS_FIELD, PRICE_FIELD]
    })
    wiredProperty({ data }) {
        if (!data) {
            return;
        }
        const key = `${getFieldValue(data, STATUS_FIELD)}|${getFieldValue(
            data,
            PRICE_FIELD
        )}`;
        if (
            this.wiredPropertyKey !== undefined &&
            key !== this.wiredPropertyKey
        ) {
            this.loadOffers();
        }
        this.wiredPropertyKey = key;
    }

    async loadOffers() {
        const sequence = ++this.loadSequence;
        try {
            const result = await getOffers({ propertyId: this.recordId });
            if (sequence !== this.loadSequence) {
                return;
            }
            this.askingPrice = result.askingPrice;
            this.propertyStatus = result.propertyStatus;
            this.canApprove = result.canApprove;
            this.offers = result.offers || [];
            this.error = undefined;
        } catch (error) {
            if (sequence === this.loadSequence) {
                this.error = reduceErrors(error).join(', ');
            }
        }
    }

    get cardTitle() {
        return `Offers (${this.offers.length})`;
    }

    get isPropertyAvailable() {
        return !UNAVAILABLE_PROPERTY_STATUSES.includes(this.propertyStatus);
    }

    get unavailableMessage() {
        return `This property is ${this.propertyStatus} and is no longer taking offers.`;
    }

    get previewPercent() {
        return percentBelowAsking(this.askingPrice, Number(this.amount));
    }

    get hasPreview() {
        return this.previewPercent !== null && Number(this.amount) > 0;
    }

    get needsApproval() {
        return (
            this.hasPreview && this.previewPercent > APPROVAL_THRESHOLD_PERCENT
        );
    }

    get previewText() {
        const pct = this.previewPercent;
        if (pct < 0) {
            return `${Math.abs(pct).toFixed(1)}% above asking`;
        }
        const text = `${pct.toFixed(1)}% below asking`;
        return this.needsApproval ? `${text}, needs broker approval` : text;
    }

    get previewClass() {
        return this.needsApproval
            ? 'slds-text-color_error slds-m-top_x-small'
            : 'slds-text-color_weak slds-m-top_x-small';
    }

    get submitDisabled() {
        return (
            this.isBusy || !this.buyerName.trim() || !(Number(this.amount) > 0)
        );
    }

    get hasOffers() {
        return this.offers.length > 0;
    }

    get offerRows() {
        return this.offers.map((offer) => ({
            ...offer,
            percentLabel: percentLabel(offer.Percent_Below_Asking__c),
            badgeClass: BADGE_CLASSES[offer.Status__c] || 'slds-badge',
            showApprove:
                this.canApprove && offer.Status__c === 'Needs Approval',
            showAccept:
                this.isPropertyAvailable &&
                ACCEPTABLE_STATUSES.includes(offer.Status__c),
            showReject: OPEN_STATUSES.includes(offer.Status__c)
        }));
    }

    handleBuyerChange(event) {
        this.buyerName = event.target.value || '';
    }

    handleAmountChange(event) {
        this.amount = event.target.value;
    }

    async handleSubmit() {
        await this.runAction(
            () =>
                submitOffer({
                    propertyId: this.recordId,
                    buyerName: this.buyerName,
                    amount: Number(this.amount)
                }),
            (offer) => {
                this.buyerName = '';
                this.amount = undefined;
                return offer && offer.Status__c === 'Needs Approval'
                    ? 'Offer submitted. It needs broker approval.'
                    : 'Offer submitted.';
            }
        );
    }

    handleApprove(event) {
        const offerId = event.target.dataset.id;
        return this.runAction(
            () => approveOffer({ offerId }),
            () => 'Offer approved.'
        );
    }

    handleAccept(event) {
        const offerId = event.target.dataset.id;
        return this.runAction(
            () => acceptOffer({ offerId }),
            () => 'Offer accepted. The property is now Under Agreement.',
            true
        );
    }

    handleReject(event) {
        const offerId = event.target.dataset.id;
        return this.runAction(
            () => rejectOffer({ offerId }),
            () => 'Offer rejected.'
        );
    }

    async runAction(action, successMessage, propertyChanged = false) {
        this.isBusy = true;
        this.error = undefined;
        try {
            const result = await action();
            this.toast('Success', successMessage(result), 'success');
            await this.loadOffers();
            if (propertyChanged) {
                await notifyRecordUpdateAvailable([
                    { recordId: this.recordId }
                ]);
            }
        } catch (error) {
            this.error = reduceErrors(error).join(', ');
            this.toast('Error', this.error, 'error');
        } finally {
            this.isBusy = false;
        }
    }

    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
