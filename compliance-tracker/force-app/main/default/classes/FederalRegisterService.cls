/**
 * Looks up recent Federal Register documents for a Compliance Item's regulation.
 * Calls the public Federal Register API through the Federal_Register Named Credential
 * (no API key; endpoint and auth live in Setup, not in code).
 */
public with sharing class FederalRegisterService {

    @TestVisible
    private static final String SEARCH_PATH = 'callout:Federal_Register/api/v1/documents.json';
    @TestVisible
    private static final Integer MAX_RESULTS = 5;
    private static final Integer TIMEOUT_MS = 10000;
    private static final Integer SUMMARY_LENGTH = 300;
    private static final String SITE_PREFIX = 'https://www.federalregister.gov/';
    private static final List<String> FIELDS = new List<String>{
        'title', 'type', 'abstract', 'document_number', 'html_url', 'publication_date', 'agencies'
    };

    /**
     * Thrown by the service for any expected failure; the message is safe to show a user.
     */
    public class FederalRegisterException extends Exception {}

    /**
     * One Federal Register document, shaped for the LWC.
     */
    public class RegulationUpdate {
        @AuraEnabled public String documentNumber;
        @AuraEnabled public String title;
        @AuraEnabled public String documentType;
        @AuraEnabled public Date publicationDate;
        @AuraEnabled public String agencies;
        @AuraEnabled public String summary;
        @AuraEnabled public String url;
    }

    /**
     * @description LWC entry point: same as findUpdates, with errors converted for Lightning.
     * @param itemId Compliance Item Id
     * @return up to MAX_RESULTS documents, newest first
     */
    @AuraEnabled(cacheable=true)
    public static List<RegulationUpdate> getRegulationUpdates(Id itemId) {
        try {
            return findUpdates(itemId);
        } catch (FederalRegisterException e) {
            AuraHandledException auraError = new AuraHandledException(e.getMessage());
            auraError.setMessage(e.getMessage());
            throw auraError;
        }
    }

    /**
     * @description Returns the newest Federal Register documents that match the item's Regulation.
     * Usable from any Apex context (anonymous Apex, Flow, agents).
     * @param itemId Compliance Item Id
     * @return up to MAX_RESULTS documents, newest first; empty when the item has no Regulation
     */
    public static List<RegulationUpdate> findUpdates(Id itemId) {
        String regulation = getRegulation(itemId);
        if (String.isBlank(regulation)) {
            return new List<RegulationUpdate>();
        }
        HttpResponse res;
        try {
            res = new Http().send(buildRequest(regulation));
        } catch (System.CalloutException e) {
            throw new FederalRegisterException('Could not reach the Federal Register. Try again later.', e);
        }
        if (res.getStatusCode() != 200) {
            throw new FederalRegisterException(
                'The Federal Register returned status ' + res.getStatusCode() + '. Try again later.'
            );
        }
        return parse(res.getBody());
    }

    // Reads the regulation as the running user: sharing + FLS enforced.
    // No object/field access makes USER_MODE throw; treat it like "not found".
    private static String getRegulation(Id itemId) {
        List<Compliance_Item__c> items;
        try {
            items = [
                SELECT Regulation__c
                FROM Compliance_Item__c
                WHERE Id = :itemId
                WITH USER_MODE
                LIMIT 1
            ];
        } catch (QueryException e) {
            items = new List<Compliance_Item__c>();
        }
        if (items.isEmpty()) {
            throw new FederalRegisterException('This compliance item was not found, or you do not have access to it.');
        }
        return items[0].Regulation__c;
    }

    @TestVisible
    private static HttpRequest buildRequest(String regulation) {
        List<String> params = new List<String>{
            'conditions%5Bterm%5D=' + EncodingUtil.urlEncode(regulation, 'UTF-8'),
            'order=newest',
            'per_page=' + MAX_RESULTS
        };
        for (String field : FIELDS) {
            params.add('fields%5B%5D=' + field);
        }
        HttpRequest req = new HttpRequest();
        req.setEndpoint(SEARCH_PATH + '?' + String.join(params, '&'));
        req.setMethod('GET');
        req.setHeader('Accept', 'application/json');
        req.setTimeout(TIMEOUT_MS);
        return req;
    }

    // Untyped parse: the API's "abstract" key is an Apex reserved word.
    @TestVisible
    private static List<RegulationUpdate> parse(String body) {
        List<RegulationUpdate> updates = new List<RegulationUpdate>();
        Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(body);
        List<Object> results = (List<Object>) payload.get('results');
        if (results == null) {
            return updates;
        }
        for (Object row : results) {
            updates.add(toUpdate((Map<String, Object>) row));
        }
        return updates;
    }

    private static RegulationUpdate toUpdate(Map<String, Object> doc) {
        RegulationUpdate u = new RegulationUpdate();
        u.documentNumber = (String) doc.get('document_number');
        u.title = (String) doc.get('title');
        u.documentType = (String) doc.get('type');
        String published = (String) doc.get('publication_date');
        u.publicationDate = String.isBlank(published) ? null : Date.valueOf(published);
        u.agencies = joinAgencies((List<Object>) doc.get('agencies'));
        u.summary = ((String) doc.get('abstract'))?.abbreviate(SUMMARY_LENGTH);
        String link = (String) doc.get('html_url');
        u.url = (link != null && link.startsWith(SITE_PREFIX)) ? link : null;
        return u;
    }

    private static String joinAgencies(List<Object> agencies) {
        List<String> names = new List<String>();
        if (agencies == null) {
            return '';
        }
        for (Object entry : agencies) {
            Map<String, Object> agency = (Map<String, Object>) entry;
            String name = (String) agency.get('name');
            if (String.isBlank(name)) {
                name = (String) agency.get('raw_name');
            }
            if (String.isNotBlank(name)) {
                names.add(name);
            }
        }
        return String.join(names, ', ');
    }
}