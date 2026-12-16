// Diagnostic for 2D.2: call the Named Credential directly and print what comes back.
HttpRequest req = new HttpRequest();
req.setEndpoint('callout:Federal_Register/api/v1/documents.json?conditions%5Bterm%5D=OSHA+1910.178&order=newest&per_page=2&fields%5B%5D=title&fields%5B%5D=publication_date');
req.setMethod('GET');
req.setHeader('Accept', 'application/json');
req.setTimeout(10000);
try {
    HttpResponse res = new Http().send(req);
    System.debug('STATUS ' + res.getStatusCode() + ' ' + res.getStatus());
    System.debug('BODY ' + res.getBody().left(400));
} catch (Exception e) {
    System.debug('ERR ' + e.getTypeName() + ': ' + e.getMessage());
}