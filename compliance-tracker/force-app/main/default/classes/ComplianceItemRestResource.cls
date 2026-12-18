/**
 * @description Inbound REST API for Compliance Items (Phase 2D).
 *   GET  /services/apexrest/compliance-items      - items the caller can see (soonest due first, max 200)
 *   GET  /services/apexrest/compliance-items/{id} - one item
 *   POST /services/apexrest/compliance-items      - create an item from a JSON body (201)
 *   Runs with sharing and in user mode, so the caller's own access (Phase 2E) applies.
 */
@RestResource(urlMapping='/compliance-items/*')
global with sharing class ComplianceItemRestResource {

    private static final String ITEM_QUERY =
        'SELECT Id, Name, Category__c, Regulation__c, Status__c, Risk_Level__c, Due_Date__c, ' +
        'Days_Until_Due__c, Escalated__c, Completed_Date__c, Last_Status_Change__c, ' +
        'Reviewer__c, Reviewer__r.Name, Owner.Name, Evidence_Link__c, Notes__c ' +
        'FROM Compliance_Item__c';
    private static final Integer LIST_LIMIT = 200;
    private static final String NOT_FOUND_MESSAGE =
        'Compliance item not found, or you do not have access to it.';

    /**
     * @description Handles GET. Without an Id, lists the items the caller can see;
     *   with an Id, returns that item (400 for a malformed Id, 404 when not found or not visible).
     */
    @HttpGet
    global static void doGet() {
        String idText = idFromUri(RestContext.request.requestURI);
        if (String.isBlank(idText)) {
            sendList();
            return;
        }
        Id itemId = toItemId(idText);
        if (itemId == null) {
            sendError(400, 'INVALID_ID', 'Not a compliance item Id: ' + idText);
            return;
        }
        sendItem(200, itemId);
    }

    /**
     * @description Handles POST: creates a compliance item from the JSON body and returns it
     *   with HTTP 201 (403 without create permission; 400 for bad input or a validation rule error).
     */
    @HttpPost
    global static void doPost() {
        if (!Schema.SObjectType.Compliance_Item__c.isCreateable()) {
            sendError(403, 'INSUFFICIENT_ACCESS', 'You do not have permission to create compliance items.');
            return;
        }
        NewItemRequest body;
        try {
            body = parseBody(RestContext.request.requestBody);
        } catch (JSONException e) {
            sendError(400, 'INVALID_JSON', e.getMessage());
            return;
        }
        String problem = (body == null) ? 'The request body must be a JSON object.' : body.validate();
        if (problem != null) {
            sendError(400, 'INVALID_INPUT', problem);
            return;
        }
        Compliance_Item__c item = body.toRecord();
        try {
            Database.insert(item, AccessLevel.USER_MODE);
        } catch (DmlException e) {
            // Validation rules, bad picklist values, field access: return the platform's own message
            sendError(400, String.valueOf(e.getDmlType(0)), e.getDmlMessage(0));
            return;
        }
        RestContext.response.addHeader('Location', '/services/apexrest/compliance-items/' + item.Id);
        sendItem(201, item.Id);
    }

    // ---------- reading ----------

    private static void sendList() {
        List<Compliance_Item__c> rows;
        try {
            rows = Database.queryWithBinds(
                ITEM_QUERY + ' ORDER BY Due_Date__c ASC NULLS LAST, Name LIMIT :listLimit',
                new Map<String, Object>{ 'listLimit' => LIST_LIMIT },
                AccessLevel.USER_MODE
            );
        } catch (QueryException e) {
            // A user with no object access at all: user mode throws instead of returning nothing
            sendError(403, 'INSUFFICIENT_ACCESS', 'You do not have access to compliance items.');
            return;
        }
        ItemList result = new ItemList();
        for (Compliance_Item__c row : rows) {
            result.items.add(toResponse(row));
        }
        result.count = result.items.size();
        send(200, result);
    }

    private static void sendItem(Integer statusCode, Id itemId) {
        List<Compliance_Item__c> rows;
        try {
            rows = Database.queryWithBinds(
                ITEM_QUERY + ' WHERE Id = :itemId',
                new Map<String, Object>{ 'itemId' => itemId },
                AccessLevel.USER_MODE
            );
        } catch (QueryException e) {
            rows = new List<Compliance_Item__c>();
        }
        if (rows.isEmpty()) {
            sendError(404, 'NOT_FOUND', NOT_FOUND_MESSAGE);
            return;
        }
        send(statusCode, toResponse(rows[0]));
    }

    private static ItemResponse toResponse(Compliance_Item__c row) {
        ItemResponse r = new ItemResponse();
        r.id = row.Id;
        r.name = row.Name;
        r.category = row.Category__c;
        r.regulation = row.Regulation__c;
        r.status = row.Status__c;
        r.riskLevel = row.Risk_Level__c;
        r.dueDate = row.Due_Date__c;
        r.daysUntilDue = (row.Days_Until_Due__c == null) ? null : row.Days_Until_Due__c.intValue();
        r.escalated = row.Escalated__c;
        r.completedDate = row.Completed_Date__c;
        r.lastStatusChange = row.Last_Status_Change__c;
        r.reviewerId = row.Reviewer__c;
        r.reviewerName = row.Reviewer__r?.Name;
        r.ownerName = row.Owner?.Name;
        r.evidenceLink = row.Evidence_Link__c;
        r.notes = row.Notes__c;
        return r;
    }

    // ---------- helpers ----------

    private static NewItemRequest parseBody(Blob raw) {
        String text = (raw == null) ? '' : raw.toString().trim();
        if (String.isBlank(text)) {
            return null;
        }
        // Strict: unknown fields (e.g. "escalated") are rejected instead of silently ignored
        return (NewItemRequest) JSON.deserializeStrict(text, NewItemRequest.class);
    }

    private static String idFromUri(String uri) {
        String rest = (uri == null) ? '' : uri.substringAfter('/compliance-items');
        return rest.removeStart('/').removeEnd('/');
    }

    private static Id toItemId(String text) {
        try {
            Id candidate = Id.valueOf(text.trim());
            return (candidate.getSobjectType() == Compliance_Item__c.SObjectType) ? candidate : null;
        } catch (StringException e) {
            return null;
        }
    }

    private static void send(Integer statusCode, Object body) {
        RestResponse res = RestContext.response;
        res.statusCode = statusCode;
        res.addHeader('Content-Type', 'application/json');
        res.responseBody = Blob.valueOf(JSON.serialize(body, true)); // true = leave out nulls
    }

    private static void sendError(Integer statusCode, String errorCode, String message) {
        ErrorResponse err = new ErrorResponse();
        err.errorCode = errorCode;
        err.message = message;
        send(statusCode, err);
    }

    // ---------- JSON shapes ----------

    /**
     * @description POST body. All values are text, so a bad date or Id gets a clear 400
     *   instead of a parse error. The request checks its own rules (validate) and builds its record (toRecord).
     */
    public class NewItemRequest {
        public String name;
        public String category;
        public String regulation;
        public String status;
        public String riskLevel;
        public String dueDate;
        public String reviewerId;
        public String evidenceLink;
        public String notes;

        /**
         * @description Checks required fields and formats.
         * @return a readable description of the first problem, or null when the request is valid
         */
        public String validate() {
            List<String> missing = new List<String>();
            if (String.isBlank(name)) {
                missing.add('name');
            }
            if (String.isBlank(category)) {
                missing.add('category'); // page-layout "Required" doesn't apply to API saves
            }
            if (String.isBlank(dueDate)) {
                missing.add('dueDate');
            }
            if (!missing.isEmpty()) {
                return 'Required field(s) missing: ' + String.join(missing, ', ') + '.';
            }
            if (dueDateValue() == null) {
                return 'dueDate must be a date in YYYY-MM-DD format.';
            }
            if (String.isNotBlank(reviewerId) && reviewerUserId() == null) {
                return 'reviewerId must be a User Id.';
            }
            return null;
        }

        /**
         * @description Builds the record to insert. Defaults: Status Not Started, Risk Level Medium.
         * @return a new, unsaved Compliance_Item__c
         */
        public Compliance_Item__c toRecord() {
            return new Compliance_Item__c(
                Name = name.trim(),
                Category__c = category,
                Regulation__c = regulation,
                Status__c = String.isBlank(status) ? 'Not Started' : status,
                Risk_Level__c = String.isBlank(riskLevel) ? 'Medium' : riskLevel,
                Due_Date__c = dueDateValue(),
                Reviewer__c = reviewerUserId(),
                Evidence_Link__c = evidenceLink,
                Notes__c = notes
            );
        }

        // Inner classes can't have static methods, so these helpers are instance methods
        private Date dueDateValue() {
            String text = (dueDate == null) ? '' : dueDate.trim();
            try {
                return Date.valueOf(text);
            } catch (TypeException e) {
                return null;
            }
        }

        private Id reviewerUserId() {
            if (String.isBlank(reviewerId)) {
                return null;
            }
            try {
                Id candidate = Id.valueOf(reviewerId.trim());
                return (candidate.getSobjectType() == User.SObjectType) ? candidate : null;
            } catch (StringException e) {
                return null;
            }
        }
    }

    /**
     * @description One compliance item in a response. The field list is the API contract
     *   (it mirrors the record), so PMD's field-count limit is suppressed here only.
     */
    @SuppressWarnings('PMD.TooManyFields')
    public class ItemResponse {
        public Id id;
        public String name;
        public String category;
        public String regulation;
        public String status;
        public String riskLevel;
        public Date dueDate;
        public Integer daysUntilDue;
        public Boolean escalated;
        public Date completedDate;
        public Datetime lastStatusChange;
        public Id reviewerId;
        public String reviewerName;
        public String ownerName;
        public String evidenceLink;
        public String notes;
    }

    /** @description Response for GET without an Id. */
    public class ItemList {
        public Integer count;
        public List<ItemResponse> items = new List<ItemResponse>();
    }

    /** @description Error body: a code a program can check plus a readable message. */
    public class ErrorResponse {
        public String errorCode;
        public String message;
    }
}