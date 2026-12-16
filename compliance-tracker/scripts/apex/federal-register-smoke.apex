// Smoke test for 2D.2: real Federal Register callout as the running user. Not deployed.
Compliance_Item__c item = [
    SELECT Id, Name, Regulation__c
    FROM Compliance_Item__c
    WHERE Name = 'Forklift Operator Certification'
    LIMIT 1
];
List<FederalRegisterService.RegulationUpdate> updates = FederalRegisterService.findUpdates(item.Id);
System.debug('Regulation: ' + item.Regulation__c + ' | documents: ' + updates.size());
for (FederalRegisterService.RegulationUpdate u : updates) {
    System.debug(u.publicationDate + ' | ' + u.documentType + ' | ' + u.agencies + ' | ' + u.title);
}