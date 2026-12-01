@isTest
private class OfferServiceTest {
    private static final Decimal ASKING_PRICE = 845000;

    @TestSetup
    static void setup() {
        insert new Property__c(
            Name = 'Offer Test Property',
            Price__c = ASKING_PRICE,
            Status__c = 'Available'
        );
        insert new Property__c(
            Name = 'Closed Test Property',
            Price__c = ASKING_PRICE,
            Status__c = 'Closed'
        );
        insert new Property__c(Name = 'Unpriced Test Property');

        System.runAs(new User(Id = UserInfo.getUserId())) {
            createUser('agent', false);
            createUser('broker', true);
        }
    }

    private static void createUser(String alias, Boolean isBroker) {
        Profile standardProfile = [
            SELECT Id
            FROM Profile
            WHERE Name = 'Standard User'
            LIMIT 1
        ];
        User u = new User(
            Alias = alias,
            Email = alias + '@offers.dreamhouse.test',
            Username = alias +
                '.' +
                Crypto.getRandomInteger() +
                '@offers.dreamhouse.test',
            LastName = alias,
            ProfileId = standardProfile.Id,
            TimeZoneSidKey = 'America/Los_Angeles',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        insert u;
        List<String> permSets = new List<String>{ 'dreamhouse' };
        if (isBroker) {
            permSets.add('Dreamhouse_Broker');
        }
        List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
        for (PermissionSet ps : [
            SELECT Id
            FROM PermissionSet
            WHERE Name IN :permSets
        ]) {
            assignments.add(
                new PermissionSetAssignment(
                    AssigneeId = u.Id,
                    PermissionSetId = ps.Id
                )
            );
        }
        insert assignments;
    }

    private static User getUser(String alias) {
        return [
            SELECT Id
            FROM User
            WHERE Alias = :alias AND Email LIKE '%@offers.dreamhouse.test'
            LIMIT 1
        ];
    }

    private static Id propertyId(String name) {
        return [SELECT Id FROM Property__c WHERE Name = :name].Id;
    }

    private static Offer__c reload(Id offerId) {
        return [
            SELECT Status__c, Buyer_Name__c, Amount__c, Percent_Below_Asking__c
            FROM Offer__c
            WHERE Id = :offerId
        ];
    }

    @isTest
    static void percentBelowAskingRoundsToOneDecimal() {
        Assert.areEqual(14.8, OfferService.percentBelowAsking(845000, 720000));
        Assert.areEqual(3.0, OfferService.percentBelowAsking(845000, 820000));
        Assert.areEqual(-10.0, OfferService.percentBelowAsking(100, 110));
        Assert.isNull(OfferService.percentBelowAsking(0, 100));
        Assert.isNull(OfferService.percentBelowAsking(null, 100));
    }

    @isTest
    static void requiresApprovalOnlyAboveTenPercent() {
        Assert.isFalse(OfferService.requiresApproval(10.0));
        Assert.isTrue(OfferService.requiresApproval(10.1));
        Assert.isFalse(OfferService.requiresApproval(null));
    }

    @isTest
    static void submitSetsSubmittedWithinThreshold() {
        System.runAs(getUser('agent')) {
            Offer__c offer = OfferService.submit(
                propertyId('Offer Test Property'),
                '  Jane Buyer ',
                820000
            );
            Offer__c saved = reload(offer.Id);
            Assert.areEqual(OfferService.STATUS_SUBMITTED, saved.Status__c);
            Assert.areEqual(3.0, saved.Percent_Below_Asking__c);
            Assert.areEqual(
                'Jane Buyer',
                [SELECT Buyer_Name__c FROM Offer__c WHERE Id = :offer.Id]
                .Buyer_Name__c
            );
        }
    }

    @isTest
    static void submitSetsNeedsApprovalBeyondThreshold() {
        System.runAs(getUser('agent')) {
            Offer__c offer = OfferService.submit(
                propertyId('Offer Test Property'),
                'Sam Lowball',
                720000
            );
            Offer__c saved = reload(offer.Id);
            Assert.areEqual(
                OfferService.STATUS_NEEDS_APPROVAL,
                saved.Status__c
            );
            Assert.areEqual(14.8, saved.Percent_Below_Asking__c);
        }
    }

    @isTest
    static void submitRejectsInvalidInput() {
        Id propId = propertyId('Offer Test Property');
        for (Decimal amount : new List<Decimal>{ null, 0, -5 }) {
            try {
                OfferService.submit(propId, 'Buyer', amount);
                Assert.fail('Expected an error for amount ' + amount);
            } catch (OfferService.OfferException e) {
                Assert.areEqual(
                    'Offer amount must be greater than zero.',
                    e.getMessage()
                );
            }
        }
        try {
            OfferService.submit(propId, ' ', 500000);
            Assert.fail('Expected an error for a blank buyer');
        } catch (OfferService.OfferException e) {
            Assert.areEqual('Enter the buyer name.', e.getMessage());
        }
        Assert.areEqual(0, [SELECT COUNT() FROM Offer__c]);
    }

    @isTest
    static void submitBlocksUnavailableOrUnpricedProperties() {
        try {
            OfferService.submit(propertyId('Closed Test Property'), 'Buyer', 1);
            Assert.fail('Expected closed property error');
        } catch (OfferService.OfferException e) {
            Assert.isTrue(e.getMessage().contains('Closed'));
        }
        try {
            OfferService.submit(
                propertyId('Unpriced Test Property'),
                'Buyer',
                1
            );
            Assert.fail('Expected missing price error');
        } catch (OfferService.OfferException e) {
            Assert.areEqual(
                'This property has no asking price.',
                e.getMessage()
            );
        }
        Property__c deleted = new Property__c(Name = 'Gone', Price__c = 1);
        insert deleted;
        delete deleted;
        try {
            OfferService.submit(deleted.Id, 'Buyer', 1);
            Assert.fail('Expected property not found');
        } catch (OfferService.OfferException e) {
            Assert.areEqual('Property not found.', e.getMessage());
        }
    }

    @isTest
    static void agentCannotApproveButBrokerCan() {
        Id propId = propertyId('Offer Test Property');
        Offer__c offer;
        System.runAs(getUser('agent')) {
            offer = OfferService.submit(propId, 'Sam Lowball', 720000);
            Assert.isFalse(OfferService.canApprove());
            try {
                OfferService.approve(offer.Id);
                Assert.fail('Agent should not be able to approve');
            } catch (OfferService.OfferException e) {
                Assert.isTrue(e.getMessage().contains('Approve Offers'));
            }
            try {
                OfferService.accept(offer.Id);
                Assert.fail('Needs Approval offer should not be acceptable');
            } catch (OfferService.OfferException e) {
                Assert.isTrue(e.getMessage().contains('needs broker approval'));
            }
        }
        Assert.areEqual(
            OfferService.STATUS_NEEDS_APPROVAL,
            reload(offer.Id).Status__c
        );

        System.runAs(getUser('broker')) {
            Assert.isTrue(OfferService.canApprove());
            OfferService.approve(offer.Id);
        }
        Assert.areEqual(
            OfferService.STATUS_APPROVED,
            reload(offer.Id).Status__c
        );
    }

    @isTest
    static void approveRequiresNeedsApprovalStatus() {
        System.runAs(getUser('broker')) {
            Offer__c offer = OfferService.submit(
                propertyId('Offer Test Property'),
                'Jane Buyer',
                820000
            );
            try {
                OfferService.approve(offer.Id);
                Assert.fail('Submitted offer should not be approvable');
            } catch (OfferService.OfferException e) {
                Assert.areEqual(
                    'Only offers that need approval can be approved.',
                    e.getMessage()
                );
            }
        }
    }

    @isTest
    static void acceptRejectsOtherOpenOffersAndPutsPropertyUnderAgreement() {
        Id propId = propertyId('Offer Test Property');
        System.runAs(getUser('broker')) {
            Offer__c jane = OfferService.submit(propId, 'Jane Buyer', 820000);
            Offer__c sam = OfferService.submit(propId, 'Sam Lowball', 720000);
            OfferService.approve(sam.Id);
            OfferService.accept(sam.Id);

            Assert.areEqual(
                OfferService.STATUS_ACCEPTED,
                reload(sam.Id).Status__c
            );
            Assert.areEqual(
                OfferService.STATUS_REJECTED,
                reload(jane.Id).Status__c
            );
        }
        Property__c property = [
            SELECT Status__c, Date_Agreement__c
            FROM Property__c
            WHERE Id = :propId
        ];
        Assert.areEqual('Under Agreement', property.Status__c);
        Assert.areEqual(Date.today(), property.Date_Agreement__c);
    }

    @isTest
    static void acceptRefusesWhenPropertyAlreadyUnderAgreement() {
        Id propId = propertyId('Offer Test Property');
        Offer__c offer = OfferService.submit(propId, 'Jane Buyer', 820000);
        update new Property__c(Id = propId, Status__c = 'Under Agreement');
        try {
            OfferService.accept(offer.Id);
            Assert.fail('Expected property unavailable error');
        } catch (OfferService.OfferException e) {
            Assert.areEqual(
                'This property is already Under Agreement.',
                e.getMessage()
            );
        }
        Assert.areEqual(
            OfferService.STATUS_SUBMITTED,
            reload(offer.Id).Status__c
        );
    }

    @isTest
    static void acceptRequiresOpenOffer() {
        Offer__c offer = OfferService.submit(
            propertyId('Offer Test Property'),
            'Jane Buyer',
            820000
        );
        OfferService.reject(offer.Id);
        try {
            OfferService.accept(offer.Id);
            Assert.fail('Rejected offer should not be acceptable');
        } catch (OfferService.OfferException e) {
            Assert.areEqual(
                'Only submitted or approved offers can be accepted.',
                e.getMessage()
            );
        }
        try {
            OfferService.reject(offer.Id);
            Assert.fail('Rejected offer should not be rejectable again');
        } catch (OfferService.OfferException e) {
            Assert.areEqual(
                'Only open offers can be rejected.',
                e.getMessage()
            );
        }
    }

    @isTest
    static void rejectSetsRejected() {
        System.runAs(getUser('agent')) {
            Offer__c offer = OfferService.submit(
                propertyId('Offer Test Property'),
                'Jane Buyer',
                820000
            );
            OfferService.reject(offer.Id);
            Assert.areEqual(
                OfferService.STATUS_REJECTED,
                reload(offer.Id).Status__c
            );
        }
    }

    @isTest
    static void missingOfferThrowsNotFound() {
        Offer__c offer = OfferService.submit(
            propertyId('Offer Test Property'),
            'Jane Buyer',
            820000
        );
        delete offer;
        try {
            OfferService.reject(offer.Id);
            Assert.fail('Expected offer not found');
        } catch (OfferService.OfferException e) {
            Assert.areEqual('Offer not found.', e.getMessage());
        }
    }

    @isTest
    static void triggerBlocksDirectStatusAndAmountChanges() {
        Offer__c offer = OfferService.submit(
            propertyId('Offer Test Property'),
            'Sam Lowball',
            720000
        );

        Database.SaveResult statusResult = Database.update(
            new Offer__c(Id = offer.Id, Status__c = 'Accepted'),
            false
        );
        Assert.isFalse(statusResult.isSuccess());
        Assert.isTrue(
            statusResult.getErrors()[0]
                .getMessage()
                .contains('Approve, Accept or Reject')
        );

        Database.SaveResult amountResult = Database.update(
            new Offer__c(Id = offer.Id, Amount__c = 845000),
            false
        );
        Assert.isFalse(amountResult.isSuccess());
        Assert.isTrue(
            amountResult.getErrors()[0]
                .getMessage()
                .contains('cannot be changed')
        );

        Database.SaveResult percentResult = Database.update(
            new Offer__c(Id = offer.Id, Percent_Below_Asking__c = 0),
            false
        );
        Assert.isFalse(percentResult.isSuccess());

        Offer__c saved = reload(offer.Id);
        Assert.areEqual(OfferService.STATUS_NEEDS_APPROVAL, saved.Status__c);
        Assert.areEqual(720000, saved.Amount__c);

        Database.SaveResult buyerResult = Database.update(
            new Offer__c(Id = offer.Id, Buyer_Name__c = 'Someone Else'),
            false
        );
        Assert.isFalse(buyerResult.isSuccess());
        Assert.areEqual('Sam Lowball', reload(offer.Id).Buyer_Name__c);
    }

    @isTest
    static void triggerBlocksOffersCreatedOutsideSubmit() {
        Database.SaveResult result = Database.insert(
            new Offer__c(
                Property__c = propertyId('Offer Test Property'),
                Buyer_Name__c = 'Sam Lowball',
                Amount__c = 500000,
                Percent_Below_Asking__c = 0,
                Status__c = OfferService.STATUS_APPROVED
            ),
            false
        );
        Assert.isFalse(result.isSuccess());
        Assert.isTrue(
            result.getErrors()[0].getMessage().contains('Submit Offer')
        );
        Assert.areEqual(0, [SELECT COUNT() FROM Offer__c]);
    }
}
