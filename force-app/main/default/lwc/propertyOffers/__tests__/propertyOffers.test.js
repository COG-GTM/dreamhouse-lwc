import { createElement } from '@lwc/engine-dom';
import PropertyOffers, { percentBelowAsking } from 'c/propertyOffers';
import { ShowToastEventName } from 'lightning/platformShowToastEvent';
import { getRecord, notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import getOffers from '@salesforce/apex/OfferController.getOffers';
import submitOffer from '@salesforce/apex/OfferController.submitOffer';
import approveOffer from '@salesforce/apex/OfferController.approveOffer';
import acceptOffer from '@salesforce/apex/OfferController.acceptOffer';
import rejectOffer from '@salesforce/apex/OfferController.rejectOffer';

jest.mock(
    '@salesforce/apex/OfferController.getOffers',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/OfferController.submitOffer',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/OfferController.approveOffer',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/OfferController.acceptOffer',
    () => ({ default: jest.fn() }),
    { virtual: true }
);
jest.mock(
    '@salesforce/apex/OfferController.rejectOffer',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

const PROPERTY_ID = 'a0Vaj00000ec4VAEAY';
const JANE = {
    Id: 'a0Xaj0000000001AAA',
    Buyer_Name__c: 'Jane Buyer',
    Amount__c: 820000,
    Percent_Below_Asking__c: 3.0,
    Status__c: 'Submitted'
};
const SAM = {
    Id: 'a0Xaj0000000002AAA',
    Buyer_Name__c: 'Sam Lowball',
    Amount__c: 720000,
    Percent_Below_Asking__c: 14.8,
    Status__c: 'Needs Approval'
};

function result(offers = [], overrides = {}) {
    return {
        askingPrice: 845000,
        propertyStatus: 'Available',
        canApprove: true,
        offers,
        ...overrides
    };
}

async function flushPromises() {
    for (let i = 0; i < 5; i++) {
        // eslint-disable-next-line no-await-in-loop
        await Promise.resolve();
    }
}

async function createComponent() {
    const element = createElement('c-property-offers', { is: PropertyOffers });
    element.recordId = PROPERTY_ID;
    document.body.appendChild(element);
    await flushPromises();
    return element;
}

function input(element, label) {
    return [...element.shadowRoot.querySelectorAll('lightning-input')].find(
        (el) => el.label === label
    );
}

function buttons(element, label) {
    return [...element.shadowRoot.querySelectorAll('lightning-button')].filter(
        (el) => el.label === label
    );
}

async function type(element, label, value) {
    const el = input(element, label);
    el.value = value;
    el.dispatchEvent(new CustomEvent('change'));
    await flushPromises();
}

describe('c-property-offers', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    describe('percentBelowAsking', () => {
        it('rounds to one decimal place like Apex', () => {
            expect(percentBelowAsking(845000, 720000)).toBe(14.8);
            expect(percentBelowAsking(845000, 820000)).toBe(3);
            expect(percentBelowAsking(100, 110)).toBe(-10);
            expect(percentBelowAsking(1000, 899.5)).toBe(10.1);
            expect(percentBelowAsking(2001801, 1800620)).toBe(10);
            expect(percentBelowAsking(0, 100)).toBeNull();
            expect(percentBelowAsking(845000, 0)).toBeNull();
        });
    });

    it('renders an empty Offers card', async () => {
        getOffers.mockResolvedValue(result());
        const element = await createComponent();

        expect(getOffers).toHaveBeenCalledWith({ propertyId: PROPERTY_ID });
        const card = element.shadowRoot.querySelector('lightning-card');
        expect(card.title).toBe('Offers (0)');
        expect(
            element.shadowRoot.querySelector('[data-id="empty"]').textContent
        ).toContain('No offers yet.');
        expect(buttons(element, 'Submit offer')[0].disabled).toBe(true);
    });

    it('previews % below asking within the threshold', async () => {
        getOffers.mockResolvedValue(result());
        const element = await createComponent();

        await type(element, 'Offer amount', '820000');

        const preview = element.shadowRoot.querySelector('[data-id="preview"]');
        expect(preview.textContent).toBe('3.0% below asking');
        expect(preview.className).not.toContain('slds-text-color_error');
    });

    it('warns when the offer needs broker approval', async () => {
        getOffers.mockResolvedValue(result());
        const element = await createComponent();

        await type(element, 'Offer amount', '720000');

        const preview = element.shadowRoot.querySelector('[data-id="preview"]');
        expect(preview.textContent).toBe(
            '14.8% below asking, needs broker approval'
        );
        expect(preview.className).toContain('slds-text-color_error');
    });

    it('shows offers above asking', async () => {
        getOffers.mockResolvedValue(result());
        const element = await createComponent();

        await type(element, 'Offer amount', '900000');

        expect(
            element.shadowRoot.querySelector('[data-id="preview"]').textContent
        ).toBe('6.5% above asking');
    });

    it('submits an offer and reloads the list', async () => {
        getOffers.mockResolvedValueOnce(result());
        getOffers.mockResolvedValueOnce(result([JANE]));
        submitOffer.mockResolvedValue(JANE);
        const element = await createComponent();
        const toastHandler = jest.fn();
        element.addEventListener(ShowToastEventName, toastHandler);

        await type(element, 'Buyer name', 'Jane Buyer');
        await type(element, 'Offer amount', '820000');
        const submit = buttons(element, 'Submit offer')[0];
        expect(submit.disabled).toBe(false);
        submit.click();
        await flushPromises();

        expect(submitOffer).toHaveBeenCalledWith({
            propertyId: PROPERTY_ID,
            buyerName: 'Jane Buyer',
            amount: 820000
        });
        expect(getOffers).toHaveBeenCalledTimes(2);
        expect(toastHandler.mock.calls[0][0].detail.variant).toBe('success');
        expect(element.shadowRoot.querySelector('lightning-card').title).toBe(
            'Offers (1)'
        );
        expect(input(element, 'Buyer name').value).toBe('');
    });

    it('hides Accept on a Needs Approval offer and shows Approve to brokers', async () => {
        getOffers.mockResolvedValue(result([JANE, SAM]));
        const element = await createComponent();

        const badges = [
            ...element.shadowRoot.querySelectorAll('[data-status]')
        ].map((el) => el.textContent);
        expect(badges).toEqual(['Submitted', 'Needs Approval']);
        expect(buttons(element, 'Accept').map((b) => b.dataset.id)).toEqual([
            JANE.Id
        ]);
        expect(buttons(element, 'Approve').map((b) => b.dataset.id)).toEqual([
            SAM.Id
        ]);
        expect(buttons(element, 'Reject')).toHaveLength(2);
    });

    it('hides Approve from users without the Approve Offers permission', async () => {
        getOffers.mockResolvedValue(result([SAM], { canApprove: false }));
        const element = await createComponent();

        expect(buttons(element, 'Approve')).toHaveLength(0);
        expect(buttons(element, 'Accept')).toHaveLength(0);
    });

    it('approves an offer', async () => {
        getOffers.mockResolvedValueOnce(result([SAM]));
        getOffers.mockResolvedValueOnce(
            result([{ ...SAM, Status__c: 'Approved' }])
        );
        approveOffer.mockResolvedValue();
        const element = await createComponent();

        buttons(element, 'Approve')[0].click();
        await flushPromises();

        expect(approveOffer).toHaveBeenCalledWith({ offerId: SAM.Id });
        expect(buttons(element, 'Accept').map((b) => b.dataset.id)).toEqual([
            SAM.Id
        ]);
    });

    it('accepts an offer and refreshes the property record', async () => {
        getOffers.mockResolvedValueOnce(
            result([JANE, { ...SAM, Status__c: 'Approved' }])
        );
        getOffers.mockResolvedValueOnce(
            result(
                [
                    { ...JANE, Status__c: 'Rejected' },
                    { ...SAM, Status__c: 'Accepted' }
                ],
                { propertyStatus: 'Under Agreement' }
            )
        );
        acceptOffer.mockResolvedValue();
        const element = await createComponent();

        buttons(element, 'Accept')[1].click();
        await flushPromises();

        expect(acceptOffer).toHaveBeenCalledWith({ offerId: SAM.Id });
        expect(notifyRecordUpdateAvailable).toHaveBeenCalledWith([
            { recordId: PROPERTY_ID }
        ]);
        const badges = [
            ...element.shadowRoot.querySelectorAll('[data-status]')
        ].map((el) => el.textContent);
        expect(badges).toEqual(['Rejected', 'Accepted']);
        expect(buttons(element, 'Accept')).toHaveLength(0);
        expect(buttons(element, 'Reject')).toHaveLength(0);
        expect(input(element, 'Buyer name')).toBeUndefined();
        expect(
            element.shadowRoot.querySelector('[data-id="unavailable"]')
                .textContent
        ).toContain('Under Agreement');
    });

    it('rejects an offer', async () => {
        getOffers.mockResolvedValueOnce(result([JANE]));
        getOffers.mockResolvedValueOnce(
            result([{ ...JANE, Status__c: 'Rejected' }])
        );
        rejectOffer.mockResolvedValue();
        const element = await createComponent();

        buttons(element, 'Reject')[0].click();
        await flushPromises();

        expect(rejectOffer).toHaveBeenCalledWith({ offerId: JANE.Id });
        expect(
            element.shadowRoot.querySelector('[data-status]').textContent
        ).toBe('Rejected');
    });

    it('shows an error toast when an action fails', async () => {
        getOffers.mockResolvedValue(result([SAM]));
        approveOffer.mockRejectedValue({
            body: {
                message:
                    'Only brokers with the Approve Offers permission can approve offers.'
            },
            ok: false,
            status: 400
        });
        const element = await createComponent();
        const toastHandler = jest.fn();
        element.addEventListener(ShowToastEventName, toastHandler);

        buttons(element, 'Approve')[0].click();
        await flushPromises();

        expect(toastHandler).toHaveBeenCalled();
        expect(toastHandler.mock.calls[0][0].detail.variant).toBe('error');
        expect(
            element.shadowRoot.querySelector('[role="alert"]').textContent
        ).toContain('Approve Offers');
    });

    it('shows a load error', async () => {
        getOffers.mockRejectedValue({
            body: { message: 'Property not found.' }
        });
        const element = await createComponent();

        expect(
            element.shadowRoot.querySelector('[role="alert"]').textContent
        ).toContain('Property not found.');
    });

    it('clears the form when the offer saves but the reload fails', async () => {
        getOffers.mockResolvedValueOnce(result());
        getOffers.mockRejectedValueOnce({ body: { message: 'Timed out.' } });
        submitOffer.mockResolvedValue(JANE);
        const element = await createComponent();

        await type(element, 'Buyer name', 'Jane Buyer');
        await type(element, 'Offer amount', '820000');
        buttons(element, 'Submit offer')[0].click();
        await flushPromises();

        expect(input(element, 'Buyer name').value).toBe('');
        expect(buttons(element, 'Submit offer')[0].disabled).toBe(true);
    });

    it('reloads when the property status is edited on the record page', async () => {
        getOffers.mockResolvedValueOnce(result([JANE]));
        getOffers.mockResolvedValueOnce(
            result([JANE], { propertyStatus: 'Closed' })
        );
        const element = await createComponent();

        getRecord.emit({
            fields: {
                Status__c: { value: 'Available' },
                Price__c: { value: 845000 }
            }
        });
        await flushPromises();
        expect(getOffers).toHaveBeenCalledTimes(1);

        getRecord.emit({
            fields: {
                Status__c: { value: 'Closed' },
                Price__c: { value: 845000 }
            }
        });
        await flushPromises();
        expect(getOffers).toHaveBeenCalledTimes(2);
        expect(buttons(element, 'Submit offer')).toHaveLength(0);
    });

    it('labels saved offers above asking', async () => {
        getOffers.mockResolvedValue(
            result([
                {
                    ...JANE,
                    Amount__c: 900000,
                    Percent_Below_Asking__c: -6.5
                }
            ])
        );
        const element = await createComponent();

        expect(element.shadowRoot.textContent).toContain('6.5% above asking');
        expect(element.shadowRoot.textContent).not.toContain('below asking');
    });

    it('is accessible', async () => {
        getOffers.mockResolvedValue(result([JANE, SAM]));
        const element = await createComponent();

        await expect(element).toBeAccessible();
    });
});
