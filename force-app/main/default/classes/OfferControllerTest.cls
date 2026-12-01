@isTest
private class OfferControllerTest {
    @TestSetup
    static void setup() {
        insert new Property__c(
            Name = 'Controller Test Property',
            Price__c = 845000,
            Status__c = 'Available'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Profile standardProfile = [
                SELECT Id
                FROM Profile
                WHERE Name = 'Standard User'
                LIMIT 1
            ];
            List<User> users = new List<User>();
            for (String alias : new List<String>{ 'agent', 'broker' }) {
                users.add(
                    new User(
                        Alias = alias,
                        Email = alias + '@offerctrl.dreamhouse.test',
                        Username = alias +
                            '.' +
                            Crypto.getRandomInteger() +
                            '@offerctrl.dreamhouse.test',
                        LastName = alias,
                        ProfileId = standardProfile.Id,
                        TimeZoneSidKey = 'America/Los_Angeles',
                        LocaleSidKey = 'en_US',
                        EmailEncodingKey = 'UTF-8',
                        LanguageLocaleKey = 'en_US'
                    )
                );
            }
            insert users;
            Id dreamhouse = [
                SELECT Id
                FROM PermissionSet
                WHERE Name = 'dreamhouse'
            ]
            .Id;
            Id broker = [
                SELECT Id
                FROM PermissionSet
                WHERE Name = 'Dreamhouse_Broker'
            ]
            .Id;
            insert new List<PermissionSetAssignment>{
                new PermissionSetAssignment(
                    AssigneeId = users[0].Id,
                    PermissionSetId = dreamhouse
                ),
                new PermissionSetAssignment(
                    AssigneeId = users[1].Id,
                    PermissionSetId = dreamhouse
                ),
                new PermissionSetAssignment(
                    AssigneeId = users[1].Id,
                    PermissionSetId = broker
                )
            };
        }
    }

    private static User getUser(String alias) {
        return [
            SELECT Id
            FROM User
            WHERE Alias = :alias AND Email LIKE '%@offerctrl.dreamhouse.test'
            LIMIT 1
        ];
    }

    private static Id propertyId() {
        return [
            SELECT Id
            FROM Property__c
            WHERE Name = 'Controller Test Property'
        ]
        .Id;
    }

    @isTest
    static void fullOfferFlowAsBroker() {
        Id propId = propertyId();
        System.runAs(getUser('broker')) {
            OfferController.PropertyOffers empty = OfferController.getOffers(
                propId
            );
            Assert.areEqual(845000, empty.askingPrice);
            Assert.areEqual('Available', empty.propertyStatus);
            Assert.isTrue(empty.canApprove);
            Assert.areEqual(0, empty.offers.size());

            Offer__c jane = OfferController.submitOffer(
                propId,
                'Jane Buyer',
                820000
            );
            Offer__c sam = OfferController.submitOffer(
                propId,
                'Sam Lowball',
                720000
            );
            Assert.areEqual('Submitted', jane.Status__c);
            Assert.areEqual('Needs Approval', sam.Status__c);

            OfferController.approveOffer(sam.Id);
            OfferController.acceptOffer(sam.Id);

            OfferController.PropertyOffers result = OfferController.getOffers(
                propId
            );
            Assert.areEqual('Under Agreement', result.propertyStatus);
            Map<String, String> statusByBuyer = new Map<String, String>();
            for (Offer__c o : result.offers) {
                statusByBuyer.put(o.Buyer_Name__c, o.Status__c);
            }
            Assert.areEqual('Rejected', statusByBuyer.get('Jane Buyer'));
            Assert.areEqual('Accepted', statusByBuyer.get('Sam Lowball'));
        }
    }

    @isTest
    static void agentGetsAuraErrorsForBlockedActions() {
        Id propId = propertyId();
        System.runAs(getUser('agent')) {
            Assert.isFalse(OfferController.getOffers(propId).canApprove);
            Offer__c sam = OfferController.submitOffer(
                propId,
                'Sam Lowball',
                720000
            );
            try {
                OfferController.approveOffer(sam.Id);
                Assert.fail('Agent should not approve');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('Approve Offers'));
            }
            try {
                OfferController.acceptOffer(sam.Id);
                Assert.fail('Needs Approval offer should not be accepted');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('needs broker approval'));
            }
            try {
                OfferController.submitOffer(propId, 'Zero', 0);
                Assert.fail('Zero offer should fail');
            } catch (AuraHandledException e) {
                Assert.areEqual(
                    'Offer amount must be greater than zero.',
                    e.getMessage()
                );
            }
            OfferController.rejectOffer(sam.Id);
            try {
                OfferController.rejectOffer(sam.Id);
                Assert.fail('Rejected offer should not be rejected again');
            } catch (AuraHandledException e) {
                Assert.areEqual(
                    'Only open offers can be rejected.',
                    e.getMessage()
                );
            }
        }
    }

    @isTest
    static void getOffersForMissingPropertyThrowsAuraError() {
        Property__c gone = new Property__c(Name = 'Gone');
        insert gone;
        delete gone;
        try {
            OfferController.getOffers(gone.Id);
            Assert.fail('Expected property not found');
        } catch (AuraHandledException e) {
            Assert.areEqual('Property not found.', e.getMessage());
        }
    }

    @isTest
    static void dmlErrorsAreReturnedAsReadableMessages() {
        Id propId = propertyId();
        System.runAs(getUser('agent')) {
            try {
                OfferController.submitOffer(propId, 'X'.repeat(200), 500000);
                Assert.fail('Expected a DML error for an over-long buyer name');
            } catch (AuraHandledException e) {
                Assert.isFalse(String.isBlank(e.getMessage()));
                Assert.isFalse(e.getMessage().startsWith('Insert failed'));
            }
        }
    }
}
