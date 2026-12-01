public with sharing class OfferController {
    public class PropertyOffers {
        @AuraEnabled
        public Decimal askingPrice;
        @AuraEnabled
        public String propertyStatus;
        @AuraEnabled
        public Boolean canApprove;
        @AuraEnabled
        public List<Offer__c> offers;
    }

    @AuraEnabled
    public static PropertyOffers getOffers(Id propertyId) {
        try {
            List<Property__c> properties = [
                SELECT
                    Price__c,
                    Status__c,
                    (
                        SELECT
                            Id,
                            Name,
                            Buyer_Name__c,
                            Amount__c,
                            Percent_Below_Asking__c,
                            Status__c,
                            CreatedDate
                        FROM Offers__r
                        ORDER BY CreatedDate ASC, Name ASC
                    )
                FROM Property__c
                WHERE Id = :propertyId
                WITH USER_MODE
            ];
            if (properties.isEmpty()) {
                throw new OfferService.OfferException('Property not found.');
            }
            PropertyOffers result = new PropertyOffers();
            result.askingPrice = properties[0].Price__c;
            result.propertyStatus = properties[0].Status__c;
            result.canApprove = OfferService.canApprove();
            result.offers = properties[0].Offers__r;
            return result;
        } catch (Exception e) {
            throw toAuraException(e);
        }
    }

    @AuraEnabled
    public static Offer__c submitOffer(
        Id propertyId,
        String buyerName,
        Decimal amount
    ) {
        try {
            return OfferService.submit(propertyId, buyerName, amount);
        } catch (Exception e) {
            throw toAuraException(e);
        }
    }

    @AuraEnabled
    public static void approveOffer(Id offerId) {
        try {
            OfferService.approve(offerId);
        } catch (Exception e) {
            throw toAuraException(e);
        }
    }

    @AuraEnabled
    public static void acceptOffer(Id offerId) {
        try {
            OfferService.accept(offerId);
        } catch (Exception e) {
            throw toAuraException(e);
        }
    }

    @AuraEnabled
    public static void rejectOffer(Id offerId) {
        try {
            OfferService.reject(offerId);
        } catch (Exception e) {
            throw toAuraException(e);
        }
    }

    private static AuraHandledException toAuraException(Exception e) {
        String message = e instanceof DmlException
            ? ((DmlException) e).getDmlMessage(0)
            : e.getMessage();
        AuraHandledException auraException = new AuraHandledException(message);
        auraException.setMessage(message);
        return auraException;
    }
}
