trigger OfferTrigger on Offer__c(before insert, before update) {
    if (Trigger.isInsert) {
        OfferService.enforceSubmission(Trigger.new);
    } else {
        OfferService.enforceImmutability(Trigger.new, Trigger.oldMap);
    }
}
