/**
 * Business rules for property offers: submission with discount approval,
 * broker approval, acceptance and rejection.
 */
public with sharing class OfferService {
    public static final Decimal APPROVAL_THRESHOLD_PERCENT = 10;

    public static final String STATUS_SUBMITTED = 'Submitted';
    public static final String STATUS_NEEDS_APPROVAL = 'Needs Approval';
    public static final String STATUS_APPROVED = 'Approved';
    public static final String STATUS_ACCEPTED = 'Accepted';
    public static final String STATUS_REJECTED = 'Rejected';

    public static final String PROPERTY_UNDER_AGREEMENT = 'Under Agreement';
    public static final String PROPERTY_CLOSED = 'Closed';

    public static final String APPROVE_PERMISSION = 'Approve_Offers';

    private static final Set<String> OPEN_STATUSES = new Set<String>{
        STATUS_SUBMITTED,
        STATUS_NEEDS_APPROVAL,
        STATUS_APPROVED
    };
    private static final Set<String> ACCEPTABLE_STATUSES = new Set<String>{
        STATUS_SUBMITTED,
        STATUS_APPROVED
    };
    private static final Set<String> UNAVAILABLE_PROPERTY_STATUSES = new Set<String>{
        PROPERTY_UNDER_AGREEMENT,
        PROPERTY_CLOSED
    };

    private static Boolean statusChangeAllowed = false;

    public class OfferException extends Exception {
    }

    public static Decimal percentBelowAsking(
        Decimal askingPrice,
        Decimal amount
    ) {
        if (askingPrice == null || askingPrice <= 0 || amount == null) {
            return null;
        }
        return ((askingPrice - amount) /
            askingPrice *
            100)
            .setScale(1, RoundingMode.HALF_UP);
    }

    public static Boolean requiresApproval(Decimal percentBelow) {
        return percentBelow != null &&
            percentBelow > APPROVAL_THRESHOLD_PERCENT;
    }

    public static Boolean canApprove() {
        return FeatureManagement.checkPermission(APPROVE_PERMISSION);
    }

    public static Boolean isPropertyAvailable(String propertyStatus) {
        return !UNAVAILABLE_PROPERTY_STATUSES.contains(propertyStatus);
    }

    public static Offer__c submit(
        Id propertyId,
        String buyerName,
        Decimal amount
    ) {
        if (String.isBlank(buyerName)) {
            throw new OfferException('Enter the buyer name.');
        }
        if (amount == null || amount <= 0) {
            throw new OfferException('Offer amount must be greater than zero.');
        }
        Property__c property = lockProperty(propertyId);
        if (!isPropertyAvailable(property.Status__c)) {
            throw new OfferException(
                'This property is ' +
                    property.Status__c +
                    ' and is no longer taking offers.'
            );
        }
        if (property.Price__c == null || property.Price__c <= 0) {
            throw new OfferException('This property has no asking price.');
        }

        Decimal percentBelow = percentBelowAsking(property.Price__c, amount);
        Offer__c offer = new Offer__c(
            Property__c = property.Id,
            Buyer_Name__c = buyerName.trim(),
            Amount__c = amount,
            Percent_Below_Asking__c = percentBelow,
            Status__c = requiresApproval(percentBelow)
                ? STATUS_NEEDS_APPROVAL
                : STATUS_SUBMITTED
        );
        statusChangeAllowed = true;
        try {
            insert as user offer;
        } finally {
            statusChangeAllowed = false;
        }
        return offer;
    }

    public static void approve(Id offerId) {
        if (!canApprove()) {
            throw new OfferException(
                'Only brokers with the Approve Offers permission can approve offers.'
            );
        }
        Offer__c offer = getLockedOffer(offerId);
        if (offer.Status__c != STATUS_NEEDS_APPROVAL) {
            throw new OfferException(
                'Only offers that need approval can be approved.'
            );
        }
        updateStatuses(
            new List<Offer__c>{
                new Offer__c(Id = offer.Id, Status__c = STATUS_APPROVED)
            }
        );
    }

    public static void accept(Id offerId) {
        Offer__c offer = getLockedOffer(offerId);
        if (offer.Status__c == STATUS_NEEDS_APPROVAL) {
            throw new OfferException(
                'This offer is more than 10% below asking and needs broker approval before it can be accepted.'
            );
        }
        if (!ACCEPTABLE_STATUSES.contains(offer.Status__c)) {
            throw new OfferException(
                'Only submitted or approved offers can be accepted.'
            );
        }

        Property__c property = lockProperty(offer.Property__c);
        if (!isPropertyAvailable(property.Status__c)) {
            throw new OfferException(
                'This property is already ' + property.Status__c + '.'
            );
        }

        List<Offer__c> changes = new List<Offer__c>{
            new Offer__c(Id = offer.Id, Status__c = STATUS_ACCEPTED)
        };
        for (Offer__c other : [
            SELECT Id
            FROM Offer__c
            WHERE
                Property__c = :property.Id
                AND Id != :offer.Id
                AND Status__c IN :OPEN_STATUSES
            WITH USER_MODE
        ]) {
            changes.add(
                new Offer__c(Id = other.Id, Status__c = STATUS_REJECTED)
            );
        }
        updateStatuses(changes);

        update as user new Property__c(
            Id = property.Id,
            Status__c = PROPERTY_UNDER_AGREEMENT,
            Date_Agreement__c = Date.today()
        );
    }

    public static void reject(Id offerId) {
        Offer__c offer = getLockedOffer(offerId);
        if (!OPEN_STATUSES.contains(offer.Status__c)) {
            throw new OfferException('Only open offers can be rejected.');
        }
        updateStatuses(
            new List<Offer__c>{
                new Offer__c(Id = offer.Id, Status__c = STATUS_REJECTED)
            }
        );
    }

    /**
     * Called from OfferTrigger (before insert). Offers are only created by
     * submit, which sets the status and % below asking.
     */
    public static void enforceSubmission(List<Offer__c> offers) {
        if (statusChangeAllowed) {
            return;
        }
        for (Offer__c offer : offers) {
            offer.addError('Offers can only be created with Submit Offer.');
        }
    }

    /**
     * Called from OfferTrigger (before update). Buyer, amount and % below asking are
     * fixed at submission, and status only changes through approve, accept or
     * reject.
     */
    public static void enforceImmutability(
        List<Offer__c> offers,
        Map<Id, Offer__c> oldOffers
    ) {
        for (Offer__c offer : offers) {
            Offer__c old = oldOffers.get(offer.Id);
            if (
                offer.Buyer_Name__c != old.Buyer_Name__c ||
                offer.Amount__c != old.Amount__c ||
                offer.Percent_Below_Asking__c != old.Percent_Below_Asking__c
            ) {
                offer.addError(
                    'Offer buyer, amount and % below asking cannot be changed after submission.'
                );
            }
            if (offer.Status__c != old.Status__c && !statusChangeAllowed) {
                offer.addError(
                    'Offer status can only be changed with Approve, Accept or Reject.'
                );
            }
        }
    }

    private static void updateStatuses(List<Offer__c> offers) {
        statusChangeAllowed = true;
        try {
            update as user offers;
        } finally {
            statusChangeAllowed = false;
        }
    }

    // Every offer write locks the property row first, so submit, approve,
    // accept and reject on the same property run one at a time.
    private static Property__c lockProperty(Id propertyId) {
        List<Property__c> properties = [
            SELECT Id, Price__c, Status__c
            FROM Property__c
            WHERE Id = :propertyId
            WITH USER_MODE
            FOR UPDATE
        ];
        if (properties.isEmpty()) {
            throw new OfferException('Property not found.');
        }
        return properties[0];
    }

    private static Offer__c getLockedOffer(Id offerId) {
        lockProperty(getOffer(offerId).Property__c);
        return getOffer(offerId);
    }

    private static Offer__c getOffer(Id offerId) {
        List<Offer__c> offers = [
            SELECT Id, Status__c, Property__c
            FROM Offer__c
            WHERE Id = :offerId
            WITH USER_MODE
        ];
        if (offers.isEmpty()) {
            throw new OfferException('Offer not found.');
        }
        return offers[0];
    }
}
