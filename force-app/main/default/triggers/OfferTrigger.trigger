trigger OfferTrigger on Offer__c(before update) {
    OfferService.enforceImmutability(Trigger.new, Trigger.oldMap);
}
