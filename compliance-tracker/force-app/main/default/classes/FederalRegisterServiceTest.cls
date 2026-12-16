@SuppressWarnings('PMD.MethodNamingConventions, PMD.ApexUnitTestClassShouldHaveRunAs')
@IsTest
private class FederalRegisterServiceTest {

    private static final String REGULATION = 'OSHA 1910.178';
    private static final String WITH_REG = 'FR Test - With Regulation';
    private static final String NO_REG = 'FR Test - No Regulation';

    private static final String TWO_DOCS =
        '{"count":2,"results":[' +
        '{"document_number":"2026-00001","title":"Powered Industrial Trucks Update","type":"Rule",' +
        '"publication_date":"2026-11-02",' +
        '"html_url":"https://www.federalregister.gov/documents/2026/11/02/2026-00001/powered-industrial-trucks",' +
        '"abstract":"' + 'A'.repeat(400) + '",' +
        '"agencies":[{"name":"Labor Department"},{"raw_name":"OCCUPATIONAL SAFETY AND HEALTH ADMINISTRATION"}]},' +
        '{"document_number":"2026-00002","title":"Unexpected link","type":"Notice",' +
        '"publication_date":"2026-10-01","html_url":"https://example.com/not-federal-register",' +
        '"abstract":null,"agencies":null}' +
        ']}';

    /**
     * Fake Federal Register API: returns a canned response (or throws) and remembers the request.
     */
    private class FederalRegisterMock implements HttpCalloutMock {
        private Integer statusCode;
        private String body;
        private Boolean fail;
        public Integer calls = 0;
        public HttpRequest lastRequest;

        FederalRegisterMock(Integer statusCode, String body, Boolean fail) {
            this.statusCode = statusCode;
            this.body = body;
            this.fail = fail;
        }

        /**
         * @description Returns the canned response, or throws when fail is true.
         * @param req the outgoing request
         * @return the canned response
         */
        public HttpResponse respond(HttpRequest req) {
            calls++;
            lastRequest = req;
            if (fail) {
                throw new CalloutException('Read timed out');
            }
            HttpResponse res = new HttpResponse();
            res.setStatusCode(statusCode);
            res.setHeader('Content-Type', 'application/json');
            res.setBody(body);
            return res;
        }
    }

    @TestSetup
    static void setup() {
        insert new List<Compliance_Item__c>{ newItem(WITH_REG, REGULATION), newItem(NO_REG, null) };

        Profile platform = [SELECT Id FROM Profile WHERE Name = 'Standard Platform User' LIMIT 1];
        User reader = newUser('reader', platform.Id);
        User noAccess = newUser('noacce', platform.Id);
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert new List<User>{ reader, noAccess };
            PermissionSet userSet = [SELECT Id FROM PermissionSet WHERE Name = 'Compliance_Tracker_User' LIMIT 1];
            insert new PermissionSetAssignment(AssigneeId = reader.Id, PermissionSetId = userSet.Id);
        }
    }

    @IsTest
    static void findUpdates_parsesDocumentsAndBuildsRequest() {
        FederalRegisterMock mock = new FederalRegisterMock(200, TWO_DOCS, false);
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        List<FederalRegisterService.RegulationUpdate> updates = FederalRegisterService.findUpdates(itemId(WITH_REG));
        Test.stopTest();

        Assert.areEqual(1, mock.calls, 'One callout expected');
        String endpoint = mock.lastRequest.getEndpoint();
        Assert.isTrue(endpoint.startsWith(FederalRegisterService.SEARCH_PATH), 'Uses the Named Credential: ' + endpoint);
        Assert.isTrue(endpoint.contains('conditions%5Bterm%5D=OSHA+1910.178'), 'Regulation is URL-encoded: ' + endpoint);
        Assert.isTrue(endpoint.contains('order=newest'), 'Newest first: ' + endpoint);
        Assert.isTrue(endpoint.contains('per_page=' + FederalRegisterService.MAX_RESULTS), 'Page size: ' + endpoint);
        Assert.areEqual('GET', mock.lastRequest.getMethod(), 'GET request');

        Assert.areEqual(2, updates.size(), 'Both documents returned');
        FederalRegisterService.RegulationUpdate first = updates[0];
        Assert.areEqual('2026-00001', first.documentNumber, 'Document number');
        Assert.areEqual('Rule', first.documentType, 'Type');
        Assert.areEqual(Date.newInstance(2026, 11, 2), first.publicationDate, 'Date parsed');
        Assert.areEqual('Labor Department, OCCUPATIONAL SAFETY AND HEALTH ADMINISTRATION', first.agencies,
            'Agency names joined, raw_name used when name is missing');
        Assert.areEqual(300, first.summary.length(), 'Abstract shortened to 300 characters');
        Assert.isTrue(first.url.startsWith('https://www.federalregister.gov/'), 'Federal Register link kept');

        FederalRegisterService.RegulationUpdate second = updates[1];
        Assert.isNull(second.url, 'Links to other sites are dropped');
        Assert.isNull(second.summary, 'Missing abstract stays null');
        Assert.areEqual('', second.agencies, 'Missing agencies give an empty string');
    }

    @IsTest
    static void blankRegulation_returnsEmptyWithoutCallout() {
        FederalRegisterMock mock = new FederalRegisterMock(200, TWO_DOCS, false);
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        List<FederalRegisterService.RegulationUpdate> updates = FederalRegisterService.findUpdates(itemId(NO_REG));
        Test.stopTest();

        Assert.isTrue(updates.isEmpty(), 'No regulation, no results');
        Assert.areEqual(0, mock.calls, 'No callout when there is nothing to search for');
    }

    @IsTest
    static void noResults_returnsEmpty() {
        Test.setMock(HttpCalloutMock.class, new FederalRegisterMock(200, '{"count":0}', false));

        Test.startTest();
        List<FederalRegisterService.RegulationUpdate> updates = FederalRegisterService.findUpdates(itemId(WITH_REG));
        Test.stopTest();

        Assert.isTrue(updates.isEmpty(), 'A response without results gives an empty list');
    }

    @IsTest
    static void errorStatus_throwsServiceException() {
        Test.setMock(HttpCalloutMock.class, new FederalRegisterMock(503, '', false));
        Id itemId = itemId(WITH_REG);

        Test.startTest();
        try {
            FederalRegisterService.findUpdates(itemId);
            Assert.fail('Expected a FederalRegisterException');
        } catch (FederalRegisterService.FederalRegisterException e) {
            Assert.isTrue(e.getMessage().contains('503'), 'Status code in the message: ' + e.getMessage());
        }
        Test.stopTest();
    }

    @IsTest
    static void calloutFailure_throwsFriendlyMessage() {
        Test.setMock(HttpCalloutMock.class, new FederalRegisterMock(200, '', true));
        Id itemId = itemId(WITH_REG);

        Test.startTest();
        try {
            FederalRegisterService.findUpdates(itemId);
            Assert.fail('Expected a FederalRegisterException');
        } catch (FederalRegisterService.FederalRegisterException e) {
            Assert.isTrue(e.getMessage().startsWith('Could not reach the Federal Register'), e.getMessage());
            Assert.isInstanceOfType(e.getCause(), CalloutException.class, 'Original error kept as the cause');
        }
        Test.stopTest();
    }

    @IsTest
    static void lwcEntryPoint_convertsToAuraHandledException() {
        Test.setMock(HttpCalloutMock.class, new FederalRegisterMock(500, '', false));
        Id itemId = itemId(WITH_REG);

        Test.startTest();
        try {
            FederalRegisterService.getRegulationUpdates(itemId);
            Assert.fail('Expected an AuraHandledException');
        } catch (AuraHandledException e) {
            Assert.isTrue(e.getMessage().contains('500'), 'Readable message for the LWC: ' + e.getMessage());
        }
        Test.stopTest();
    }

    @IsTest
    static void readerWithoutSharing_getsNotFound() {
        Test.setMock(HttpCalloutMock.class, new FederalRegisterMock(200, TWO_DOCS, false));
        Id itemId = itemId(WITH_REG);
        User reader = [SELECT Id FROM User WHERE LastName = 'FRTest reader' LIMIT 1];
        String message;

        Test.startTest();
        System.runAs(reader) {
            message = notFoundMessage(itemId);
        }
        Test.stopTest();

        Assert.isNotNull(message, 'Expected a FederalRegisterException');
        Assert.isTrue(message.contains('not found'), 'Friendly no-access message: ' + message);
    }

    @IsTest
    static void userWithoutObjectAccess_getsNotFound() {
        Test.setMock(HttpCalloutMock.class, new FederalRegisterMock(200, TWO_DOCS, false));
        Id itemId = itemId(WITH_REG);
        User noAccess = [SELECT Id FROM User WHERE LastName = 'FRTest noacce' LIMIT 1];
        String message;

        Test.startTest();
        System.runAs(noAccess) {
            message = notFoundMessage(itemId);
        }
        Test.stopTest();

        Assert.isNotNull(message, 'Expected a FederalRegisterException');
        Assert.isTrue(message.contains('not found'), 'Friendly no-access message: ' + message);
    }

    // ---- helpers ----

    // Returns the service's error message, or null if no exception was thrown.
    private static String notFoundMessage(Id itemId) {
        try {
            FederalRegisterService.findUpdates(itemId);
        } catch (FederalRegisterService.FederalRegisterException e) {
            return e.getMessage();
        }
        return null;
    }

    private static Id itemId(String name) {
        return [SELECT Id FROM Compliance_Item__c WHERE Name = :name LIMIT 1].Id;
    }

    private static Compliance_Item__c newItem(String name, String regulation) {
        return new Compliance_Item__c(
            Name = name,
            Regulation__c = regulation,
            Category__c = 'Workplace Safety',
            Risk_Level__c = 'Low',
            Status__c = 'Not Started',
            Due_Date__c = Date.today().addDays(90)
        );
    }

    private static User newUser(String suffix, Id profileId) {
        String unique = suffix + '.' + System.currentTimeMillis();
        return new User(
            LastName = 'FRTest ' + suffix,
            Alias = ('fr' + suffix).left(8),
            Email = 'frtest.' + unique + '@example.com',
            Username = 'frtest.' + unique + '@example.com',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            TimeZoneSidKey = 'America/New_York',
            ProfileId = profileId
        );
    }
}