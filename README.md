# Compliance Tracker — Salesforce Automation, Security, Apex & LWC Project

A Salesforce app that tracks regulatory requirements (GDPR, SOX, OSHA, NIST and more), routes evidence to reviewers, escalates high-risk items and flags missed deadlines automatically. Built in a Salesforce Developer Edition org with record-triggered flows, validation rules, a Private sharing model with roles, a sharing rule and permission sets, Apex managed sharing for assigned reviewers, a Lightning Web Component review queue backed by a user-mode Apex service class, the Salesforce mobile app and a Lightning dashboard.

## ▶ Demo video (2:27)

[![Watch the demo on YouTube](screenshots/00-demo-video-thumbnail.png)](https://youtu.be/Ki7eFLC6tYc)

**[Watch on YouTube](https://youtu.be/Ki7eFLC6tYc)**: a Critical item escalated on save → a validation rule blocking review without a reviewer → review routing with an iPhone push → the duplicate guard in Flow 2 → the scheduled-path queue → the live Compliance Health dashboard.

**Highlights**
- 4 flows: a before-save flow, an after-save notification flow, a scheduled-path deadline flow and an admin cleanup screen flow
- Review and escalation alerts as tasks, bell notifications and **mobile push notifications**
- **Duplicate guards** in two flows: resubmitting an item doesn't create a second review request, and re-entering the schedule doesn't create a second reminder
- Scheduled reminders that cancel themselves when work is finished
- **Least-privilege security model**: Private sharing, a role hierarchy, an owner-based sharing rule and two self-contained permission sets, plus a dashboard that shows each viewer only the records they can see
- **Apex managed sharing** that keeps each item shared with its assigned reviewer, whoever owns it, with a bulkified trigger handler and **8 unit tests at 100% coverage**
- **My Review Queue**, a **Lightning Web Component** on the Home page where reviewers see and close their open review tasks, backed by an Apex service class that runs in **user mode** (**9 unit tests at 100% coverage**)
- A **clean Salesforce Code Analyzer scan (0 violations)** on all Apex and the component
- 37 test cases, including a **50-record bulk import with 0 failures**, 13 security tests and 6 tests of the review queue. One security test **found a sharing design gap**, and a re-test confirmed the Apex fix (see [Security & sharing](#security--sharing))
- Tested as three users on desktop, iPhone and iPad

---

## The scenario (fictional)

This project models a fictional mid-size company that tracks compliance work in spreadsheets. Deadlines slip, nobody knows who is reviewing what, and when auditors ask for evidence it is scattered across inboxes.

## The solution

Every requirement becomes a **Compliance Item** with an owner, a reviewer, a due date, a risk level and a link to its evidence. Validation rules stop incomplete records, a guided Path shows people what to do at each stage, and flows do the chasing: they stamp key dates, notify reviewers, escalate risky items, send 7-day reminders and mark late work Overdue. The app's Home page gives each reviewer a queue of the reviews waiting for them, and a dashboard shows the compliance manager where things stand.

![Compliance Health dashboard](screenshots/26-dashboard-home-populated.png)

---

## Data model

One custom object, `Compliance_Item__c` (Record Name: *Requirement Name*), with field history tracking on the fields auditors care about.

| Field | API name | Type | Purpose |
| --- | --- | --- | --- |
| Category | `Category__c` | Picklist | Data Privacy, Financial Controls, Workplace Safety, IT Security, HR & Labor, Regulatory Filing. Required on the page layout |
| Regulation | `Regulation__c` | Text(80) | e.g. GDPR Art. 30, SOX 404, OSHA 1910 |
| Status | `Status__c` | Picklist | Not Started, In Progress, Submitted for Review, Compliant, Overdue, Non-Compliant |
| Risk Level | `Risk_Level__c` | Picklist | Low, Medium (default), High, Critical |
| Due Date | `Due_Date__c` | Date | Required |
| Reviewer | `Reviewer__c` | Lookup(User) | Who signs off the evidence |
| Evidence Link | `Evidence_Link__c` | URL | Link to the audit evidence |
| Completed Date | `Completed_Date__c` | Date | Set by Flow 1 |
| Last Status Change | `Last_Status_Change__c` | Date/Time | Set by Flow 1 |
| Escalated | `Escalated__c` | Checkbox | Set by Flow 1 |
| Days Until Due | `Days_Until_Due__c` | Formula (Number) | `IF(ISPICKVAL(Status__c, "Compliant"), NULL, Due_Date__c - TODAY())` |
| Notes | `Notes__c` | Long Text Area | Free text for auditors |

![Custom fields](screenshots/01-data-model-fields.png)

## Guardrails and user experience

| Validation rule | Blocks | Message |
| --- | --- | --- |
| `Evidence_Required_When_Compliant` | Status = Compliant with no Evidence Link | "Add an Evidence Link before marking this item Compliant." |
| `Reviewer_Required_For_Review` | Status = Submitted for Review with no Reviewer | "Choose a Reviewer before submitting for review." |

- **Path** on Status with guidance for each stage and a celebration when an item becomes Compliant
- **Page layout** with a read-only *System Tracking* section for the flow-maintained fields, and **Category required** on the New/Edit form
- **Compact layout** so Status, Risk Level, Due Date and Escalated show in the record header on desktop and mobile
- **Compliance Item History** related list as an audit trail

| Validation in action | Path celebration |
| --- | --- |
| ![Evidence Link validation](screenshots/23-validation-evidence-required.png) | ![Path celebration](screenshots/07-path-confetti.png) |

| Reviewer required | Category required on the New form |
| --- | --- |
| ![Reviewer validation](screenshots/28-validation-reviewer-required.png) | ![Category required](screenshots/35-category-required-new-form.png) |

---

## Automation

### Flow 1 — `Compliance Item | Before Save | Field Stamps`
A **before-save** (Fast Field Updates) flow, so it updates the record without extra DML. It stamps **Last Status Change** whenever Status changes, sets **Completed Date** when an item becomes Compliant and clears it if the item is reopened, and sets **Escalated** for Critical items and for High-risk items due within 14 days.

![Flow 1 canvas](screenshots/02-flow1-canvas.png)

### Flow 2 — `Compliance Item | After Save | Notifications` (V3)
An **after-save** flow with two independent Decisions (a Decision runs only its first matching outcome, and one save can be both a review request and an escalation):
- **Submitted for review** → **V3 first looks for an open "Review compliance evidence" task for the same item and reviewer.** If one exists, nothing happens. If not, it creates a task for the reviewer due in 3 days and sends a "Compliance review needed" notification (desktop bell and mobile push).
- **Newly escalated** → a High-priority task and a "Compliance item escalated" notification for the owner

`ISNEW()` / `ISCHANGED()` formulas make sure it only fires when the relevant field actually changes.

**Why V3:** during the demo dry run, sending the same item back for review a second time created a second open review task for the reviewer. V3 adds the guard; V2 stays available for rollback.

![Flow 2 V3 duplicate guard](screenshots/36-flow2-v3-duplicate-guard.png)

| Tasks created | Push on the reviewer's iPhone |
| --- | --- |
| ![Review and escalation tasks](screenshots/14-flow2-tasks-created.png) | ![Mobile push notification](screenshots/24-mobile-push-notification.png) |

### Flow 3 — `Compliance Item | Scheduled | Deadline Reminders` (V2)
A record-triggered flow with **scheduled paths**, running "only when a record is updated to meet the condition requirements" (open items with a due date):
- **7 days before** the due date → a "Due in 7 days" reminder task for the owner. **V2** first checks for an existing open reminder, so an item that leaves and re-enters the conditions doesn't get a duplicate.
- **1 day after** the due date → Status set to **Overdue**.

When an item is marked Compliant, its pending reminders are cancelled automatically. If the due date changes, they are rescheduled.

![Flow 3 V2 canvas](screenshots/27-flow3-v2-canvas.png)

| Queued paths | Cancelled when completed |
| --- | --- |
| ![Time-Based Automations queue](screenshots/17-time-based-automations-queue.png) | ![Queue empty after Compliant](screenshots/19-scheduled-paths-cancelled.png) |

### Flow 4 — `Compliance Item | Screen | Bulk Test Cleanup`
An admin **screen flow** used to remove the 50 bulk-test records: it finds records named "Bulk Test…", shows how many it found, asks for confirmation, then deletes them in one step (they go to the Recycle Bin). It stays inactive and is run only from Flow Builder, so it can't be launched by accident.

| Cleanup flow | Confirmation before delete |
| --- | --- |
| ![Cleanup flow canvas](screenshots/32-cleanup-flow-canvas.png) | ![Found 50 records](screenshots/33-cleanup-confirm-50.png) |

---

## Security & sharing

The first version used Salesforce's default for a new custom object, **Public Read/Write**, with one permission set that let the reviewer edit any item. Phase 2 replaced that with a least-privilege model built around three people:

| User | Role | License · Profile | Permission set | Compliance Items |
| --- | --- | --- | --- | --- |
| Chester Green (analyst, owns the items) | Compliance Analyst | Salesforce · System Administrator | — | Full access (admin) |
| Franklin Pierce (manager) | Compliance Manager | Salesforce Platform · Standard Platform User | `Compliance Tracker Manager` | Read, Create, Edit on the analysts' items through the role hierarchy; can transfer; no Delete |
| Riley Reviewer (reviewer) | Compliance Reviewer | Salesforce · Standard User | `Compliance Tracker User` | Read only: the analysts' items through the sharing rule, plus every item he is assigned to review through Apex managed sharing |

### How access is built up

1. **Org-wide default: Private** (internal and external), with *Grant Access Using Hierarchies* on. A user sees only the items they own, plus what the layers below open up.
2. **Role hierarchy:** Compliance Manager above Compliance Analyst and Compliance Reviewer. The manager inherits read/write on every item the analysts own.
3. **Owner-based sharing rule** `Analyst Items Read by Reviewers`: items owned by the Compliance Analyst role are shared **Read Only** with the Compliance Reviewer role.
4. **Apex managed sharing** on `Reviewer__c`: each item is also shared **Read Only** with its own assigned reviewer, whoever owns it (added after test 25b, see [below](#a-gap-found-by-testing-25b-and-the-fix)).
5. **Permission sets that carry their own field-level security.** The Standard User profile grants no access to Compliance Items, so the permission set alone decides object access. `Compliance Tracker User` is Read only with read-only FLS on all 12 fields. `Compliance Tracker Manager` (cloned from it, no license restriction so it fits a Platform user) has Read, Create and Edit, with the four flow-maintained fields read-only. Both are self-contained, so they deploy to a new org without depending on profile settings. Both also grant access to the `ComplianceItemService` Apex class behind the Home page review queue (see [Code: Apex + LWC](#code-apex--lwc)).
6. **Reports and dashboard:** the Compliance report and dashboard folders are shared with the roles, and **Compliance Health runs as the dashboard viewer**, so every user sees numbers for only the records they can access.

| Role hierarchy | OWD Private |
| --- | --- |
| ![Role hierarchy](screenshots/37-role-hierarchy.png) | ![Compliance Item OWD Private](screenshots/38-owd-compliance-item-private.png) |

| Sharing rule: Analyst → Reviewer, Read Only | Dashboard runs as the viewer |
| --- | --- |
| ![Sharing rule](screenshots/39-sharing-rule-analyst-to-reviewer.png) | ![View Dashboard As: The dashboard viewer](screenshots/40-dashboard-run-as-viewer.png) |

### Security tests

Each test was run by logging in as the user (desktop), on the reviewer's iPhone, or on the manager's iPad.

| # | Test | Result |
| --- | --- | --- |
| 19 | Reviewer can view but not edit | Pass: header shows only Printable View; no pencils on any field |
| 20 | Reviewer can't create | Pass: no New button on the Compliance Items list |
| 20a | Path button refused for a read-only user | Pass: *Mark Status as Complete* is visible, but the save fails with "Unable to create/update fields: Status" |
| 21 | Reviewer closes his own review task on a read-only item | Pass: task ownership is separate from access to the parent record |
| 22 | Reviewer's dashboard | Pass: "Viewing as Riley Reviewer", every component populated |
| 23 | Manager's dashboard | Pass: "Viewing as Franklin Pierce", every component populated |
| 24 | Manager edits an analyst's item | Pass: Last Modified By = manager, Owner unchanged, no pencils on flow-maintained fields |
| 25 | Manager can create but not delete | Pass: New on the list; no Delete on the record |
| 25a | Manager can transfer an analyst's item | Pass: full access through the hierarchy includes Change Owner |
| 25b | Reviewer access after an owner change | **Design gap found** (below), fixed with Apex managed sharing |
| 26 | Flows still run when the manager submits | Pass: Flow 1 stamps Last Status Change and Flow 2 creates the reviewer's task and push, even though the manager can't edit those fields, because record-triggered flows run in system context |
| 27 | Manager edits on the iPad app | Pass: same actions (Edit, Change Owner, no Delete) and same record access as on desktop |
| 28 | 25b re-run after the Apex fix | Pass: after the transfer the reviewer still sees all 14 items and opens the item read-only, on desktop and iPhone |

| Manager's dashboard | Reviewer's dashboard |
| --- | --- |
| ![Viewing as Franklin Pierce](screenshots/41-dashboard-viewing-as-franklin.png) | ![Viewing as Riley Reviewer](screenshots/43-dashboard-viewing-as-riley.png) |

| Manager edits an analyst's item (desktop) | Same edit on the iPad app |
| --- | --- |
| ![Manager edits analyst item](screenshots/42-manager-edits-analyst-item.png) | ![iPad manager edit](screenshots/47-ipad-manager-edits-analyst-item.png) |

![Reviewer push after the manager submits for review](screenshots/44-mobile-push-franklin-submitted.png)

### A gap found by testing (25b) and the fix

The sharing rule is based on **who owns the item**. When the manager took ownership of an item, it was no longer owned by someone in the Compliance Analyst role, so the reviewer lost Read access straight away. His list dropped from 14 items to 13, and tapping the review notification on his iPhone opened "We couldn't find the record you're trying to access". He still had an open review task for that item. Transferring the item back restored his access.

| Reviewer's iPhone after the transfer | Reviewer's list: 13 items |
| --- | --- |
| ![Record not found on mobile](screenshots/45-reviewer-locked-out-after-transfer.png) | ![Reviewer's list after transfer](screenshots/46-riley-list-13-items-after-transfer.png) |

**The fix: Apex managed sharing keyed on `Reviewer__c`.** Each item is shared with its own reviewer, whoever owns it:

- An **Apex sharing reason**, `Reviewer Access` (`Reviewer_Access__c`), marks these shares. Unlike manual shares, shares with an Apex sharing reason are kept when the record changes owner.
- `ComplianceItemTrigger` (after insert, after update) is a one-line trigger: it passes `Trigger.operationType` and the records to `ComplianceItemSharing.handleTrigger`, which routes each event with `switch on`.
- On insert, and whenever the Reviewer or the Owner changes, the class removes the item's old Reviewer Access shares and adds one **Read** share for the current reviewer. It skips items where the reviewer is also the owner, because Salesforce doesn't allow sharing a record with its own owner.
- It is **bulkified**: one query and one delete for the whole batch, then one partial-success insert (`Database.insert(shares, false)`), so 200 records cost the same number of statements as one.
- The class runs `without sharing` because it maintains share records for whoever saves the item, including users who can't share the record themselves. It only touches its own Reviewer Access rows.
- A one-off anonymous Apex script back-filled the shares for the existing items: 14 processed, 4 with a reviewer.

`ComplianceItemSharingTest` covers the rules with 8 tests (all pass, **100% coverage** of the class and the trigger): a share on insert; no share without a reviewer; no share when the reviewer is the owner; the share moves when the reviewer changes and goes away when the reviewer is cleared; **the reviewer keeps read access after an owner change** (checked with `System.runAs` as the reviewer and a `WITH USER_MODE` query); transfer to the reviewer is handled without errors; and a 200-record insert creates exactly one share per item.

**Test 28** repeated test 25b in the org: after the manager took ownership, the reviewer's list still showed all 14 items and the item opened read-only, on desktop and on his iPhone.

| Test 28: reviewer's list still has 14 items | Reviewer opens the item, owned by the manager |
| --- | --- |
| ![Reviewer's list after transfer: 14 items](screenshots/49-riley-list-14-items-after-transfer.png) | ![Reviewer keeps access after transfer](screenshots/50-reviewer-keeps-access-after-transfer.png) |

![Apex test results: 8 of 8 passed, 100% coverage](screenshots/48-apex-sharing-tests-100-coverage.png)

**Why not a second sharing rule?** A rule sharing manager-owned items with the Reviewer role would have been quicker, but it gives every reviewer access to every manager-owned item rather than only the reviewer assigned to it.

---

## Code: Apex + LWC

Reviewers used to find their work through task notifications or the Activity panel of each item. The **My Review Queue** component on the app's Home page lists every open review task assigned to the current user, soonest due first, and lets them mark each one reviewed without leaving the page. It is a Lightning Web Component backed by an Apex service class, and both follow the security model above: the component shows only what the user is allowed to see.

### Apex service class: `ComplianceItemService`

- **Runs in user mode.** The class is declared `with sharing`, every query uses `WITH USER_MODE`, and the one update uses `Database.update(…, AccessLevel.USER_MODE)`. Record sharing, object permissions and field-level security are all enforced, so the code can't return or change anything the user couldn't reach through the standard UI.
- **`getMyOpenReviews()`** (`@AuraEnabled(cacheable=true)`) returns the current user's open "Review compliance evidence" tasks on Compliance Items, soonest due first (up to 200), each with the item's name, risk level, status and due date.
- **Tasks on items the user can't read.** A review task can be assigned to someone who can't open its item (task ownership is separate from record access, as test 21 showed). Instead of filtering on `What.Type` in SOQL, the class checks `WhatId.getSObjectType()` in Apex, so these tasks aren't dropped from the list. It then reads the items in user mode. Any item the user can't read comes back as a row with `canOpenItem = false` and no item details, so the reviewer still sees the task but nothing about an item he isn't allowed to read.
- **`markReviewed(taskId)`** sets the task to Completed, but only if it is an open review task assigned to the current user. Anything else gets an `AuraHandledException` with a readable message: "This review task is already closed or is not assigned to you."
- **`getItemsNeedingAttention()`** (cacheable) returns open items that are Overdue or Escalated. It isn't used by the component yet; it is groundwork for a planned AI agent.
- Both permission sets grant access to the class, so the reviewer (Salesforce license) and the manager (Salesforce Platform license) can call it without admin rights.

`ComplianceItemServiceTest` has 9 tests (all pass, **100% coverage**). It creates two Standard Platform users, a reviewer and an outsider, inside `System.runAs` to avoid mixed-DML errors, and checks: the reviewer's list comes back soonest first; a task on an item the reviewer can't read comes back as a no-access row; 202 open tasks return 200; `markReviewed` closes the user's own task and refuses someone else's task, a closed task and a task that isn't a review; and the attention list shows one item to its owner and one to its reviewer, but nothing to the outsider.

### Lightning Web Component: `myReviewQueue`

- **Reads with `@wire`, writes imperatively.** The list comes from `@wire(getMyOpenReviews)`, and the component keeps the whole wired result so it can call `refreshApex` later. **Mark reviewed** calls `markReviewed` imperatively, shows a success or error toast, then refreshes the list. The button is disabled while its save is running.
- **Navigation:** the item name links to the record page with `NavigationMixin`. Rows for items the user can't read show "No access to this item" in grey, with no link.
- **At a glance:** risk badges (Critical red, High amber, Medium and Low grey), an **Overdue** flag when the review due date is before today, and a count in the card title, "My Review Queue (n)". When the list is empty it shows "No open review tasks. You're all caught up."
- **Dates:** Apex sends a Date as a date-only value. Formatted in a US time zone it would show the day before, so the component formats it with `time-zone="UTC"`.
- **On the page:** the component is exposed for Home and App pages and sits at the top of the Compliance Tracker Home page, above the dashboard, placed with Lightning App Builder.

### Review queue tests

Each test was run in the org as the user (desktop, "Login as" for Riley and Franklin).

| # | Test | Result |
| --- | --- | --- |
| 29 | Empty state (analyst) | Pass: "My Review Queue (0)" and "No open review tasks. You're all caught up." |
| 30 | Reviewer's queue | Pass: 5 open review tasks, soonest first, with risk badges and Overdue flags, and dates matching the tasks |
| 31 | Mark reviewed | Pass: "Review recorded" toast, the list refreshes from 5 to 4, then to 3 on a second task, and each task shows as completed in its item's Activity |
| 32 | Manager (Platform license, no admin) | Pass: the component loads with no Apex access error, so the permission set's class access works |
| 33 | Task on an item the reviewer can't read | Pass: grey "No access to this item" row, Risk and Status blank, due date shown |
| 34 | Mark reviewed on that row | Pass: the task closes; the task owner can complete it without access to the item |

**What testing showed:**
- On its first run the queue showed **three open review tasks for the same item**. They dated from before the Flow 2 V3 duplicate guard, so the component made old duplicates visible, and two of them were closed from the queue in test 31.
- While setting up test 33, the test item first showed up with a link. Querying `Compliance_Item__Share` showed a row with RowCause `Owner`: the reviewer had become the item's owner during setup. With ownership moved back to the manager, the row showed as "No access to this item". The component reflects real access rather than assumptions about it.

| Analyst: empty queue (test 29) | Reviewer: 5 open reviews (test 30) |
| --- | --- |
| ![My Review Queue empty state](screenshots/53-home-review-queue-empty-chester.png) | ![Reviewer's queue with 5 tasks](screenshots/54-review-queue-riley.png) |

| Mark reviewed: toast and refresh (test 31) | No access to this item (test 33) |
| --- | --- |
| ![Review recorded toast](screenshots/55-mark-reviewed-toast-riley.png) | ![No access row](screenshots/56-review-queue-no-access-row.png) |

![Service class tests: 9 of 9 passed, 100% coverage](screenshots/52-service-class-tests-100-coverage.png)

---

## Mobile

The same app runs in the Salesforce mobile app: the reviewer signs in on iPhone, receives push notifications from Flow 2, and sees the compact-layout fields in the record header. The manager uses the app on an iPad, where the same permissions and sharing apply (test 27).

| Compliance Items on iPhone | Compact layout |
| --- | --- |
| ![Mobile Compliance Items tab](screenshots/22-mobile-compliance-items-tab.png) | ![Mobile compact layout](screenshots/25-mobile-compact-layout.png) |

## Reports and dashboard

Five reports in a shared **Compliance** folder feed the **Compliance Health** dashboard on the Compliance Tracker app's Home page, below the review queue. The dashboard runs as the viewer, so each user's numbers follow their own access (see [Security & sharing](#security--sharing)).

| Component | Report |
| --- | --- |
| Metric (red when 1 or more) | Overdue Items |
| Donut | Items by Status |
| Stacked bar | Open Items by Category and Risk |
| Lightning table | Escalated Items, soonest due first |
| Vertical bar | Completed This Quarter |

---

## Design decisions

- **Three record-triggered flows, one job each.** Scheduled paths need a different trigger setting ("only when updated to meet the conditions") than notifications, and same-record field updates belong before save. Smaller flows are easier to test and change.
- **Before-save for field stamps, after-save for related work.** Before-save updates are faster and use no extra DML; tasks, notifications and scheduled work need after-save.
- **Change detection with `ISNEW()` / `ISCHANGED()`** so editing an item doesn't create duplicate tasks.
- **Duplicate guards (idempotency checks) where testing found duplicates:** Flow 3 V2 checks for an open reminder before creating one, and Flow 2 V3 checks for an open review task before creating a task or sending a notification.
- **Validation rules before automation**, so flows only act on complete records.
- **Versioning:** changes go into a new flow version that is tested before activation; the old version stays available for rollback.
- **Least privilege, opened up in layers:** Private OWD first, then the role hierarchy and a sharing rule to grant exactly the access each role needs.
- **Permission sets over profiles:** the profiles grant no object access, so access lives in permission sets that include their own field-level security and can be assigned or deployed on their own.
- **Dynamic dashboard:** reports filtered to "All compliance items" and a dashboard that runs as the viewer, so one dashboard serves every role without showing anyone records they can't open.
- **Code only where configuration falls short:** declarative sharing can't share a record with the user named in one of its fields, so that one rule is in Apex. The trigger stays thin, the logic is in a bulkified handler class, and the fix shipped with unit tests at 100% coverage and a clean static-analysis scan.
- **`without sharing` only where it's needed:** the sharing handler has to write share rows for any user who saves an item, so it runs in system mode and touches only its own rows. The service class behind the component does the opposite: `with sharing` and user mode throughout, because it acts for the person looking at the screen.
- **Wire for reads, imperative calls for writes:** the queue loads through a cacheable `@wire`, and Mark reviewed calls Apex directly and then refreshes the cached list with `refreshApex`, so the page updates without a reload.
- **Fail closed, but keep the task visible:** a task whose item the user can't read is shown without any item details rather than hidden, so nobody loses track of work assigned to them.

## Testing

**Phase 1 (automation):** all 18 test cases passed (December 2026).

| # | Test case | Expected result |
| --- | --- | --- |
| 1 | Status stamp | Last Status Change = now |
| 2 | Completion stamp | Completed Date = today; Days Until Due blank |
| 3 | Reopen | Completed Date cleared |
| 4 | Evidence guardrail | Save blocked without Evidence Link |
| 5 | Reviewer guardrail | Save blocked without Reviewer |
| 6 | Review routing | Reviewer task due in 3 days; bell + mobile push |
| 7 | Escalation — critical | Escalated; High-priority task + notification to owner |
| 8 | Escalation — high and near | Escalated when due within 14 days |
| 9 | No false escalation | High risk due in 60 days is not escalated |
| 10 | Overdue path | Past-due item set to Overdue within minutes |
| 11 | Reminder queued | Scheduled entries appear in Time-Based Automations |
| 12 | Reminder cancelled | Entries disappear when the item is marked Compliant |
| 13 | Bulk safety | 50 records imported in one job, 0 failures, every flow branch fired |
| 14 | Permissions (Phase 1 model) | Standard user can't edit system fields, delete, or change owner. Superseded by the Phase 2 security tests 19–21 |
| 15 | No duplicate reminder | Re-entering the conditions keeps one reminder task |
| 16 | Reminder still created | A new item still gets exactly one reminder |
| 17 | No duplicate review request | Resubmitting while a review task is open creates no new task and no push |
| 18 | Fresh review after completion | Once earlier review tasks are completed, resubmitting creates exactly one new task + push |

**Phase 2 (security):** 13 tests (19–28, including 20a, 25a and 25b). 25b found the sharing design gap described above; the other 12 passed, including test 28, which confirms the Apex fix. See [Security tests](#security-tests).

**Phase 2 (review queue):** 6 tests (29–34), all passed. See [Review queue tests](#review-queue-tests).

**37 test cases in total.**

**Apex unit tests:** 17 tests in two classes, all passing, with **100% coverage** of every Apex class and the trigger:
- `ComplianceItemSharingTest`: 8 tests for `ComplianceItemSharing` and `ComplianceItemTrigger`
- `ComplianceItemServiceTest`: 9 tests for `ComplianceItemService`

**Static analysis:** Salesforce Code Analyzer with its Recommended rules (PMD, CPD and regex engines) on the sharing class, its test class and the trigger. The first scan raised 20 Moderate and Low findings and no security findings. The trigger now makes a single hand-off call, and every public method has ApexDoc. The remaining findings are deliberate choices, suppressed in the code with the reason next to them: `scenario_expectedResult` test method names, `System.runAs` only in the test where the user's access is what's being tested, the debug line that reports failed shares, and the trigger's one hand-off call (PMD flags any statement in a trigger). Rescan: **0 violations**, and the 8 tests still pass at 100% coverage.

The service class, its test class and the component were scanned before each commit, the component with ESLint and Code Analyzer's built-in JavaScript and LWC rules (set in `code-analyzer.yml`). All came back with **0 violations**. The one suppression is on a test helper that takes four parameters, over PMD's limit.

![Code Analyzer: 0 violations](screenshots/51-code-analyzer-clean-scan.png)

![Bulk import: 50 processed, 0 failed](screenshots/31-bulk-import-50-records.png)

The bulk test file is in [`data/compliance-items-bulk-test-50.csv`](data/compliance-items-bulk-test-50.csv).

## What I'd add next

- Jest unit tests for the `myReviewQueue` component
- Fault paths on the notification actions, so a failed alert is logged instead of blocking the user's save
- Field-level security to make the system fields read-only for everyone, including admins
- An approval process before an item can be marked Compliant or Non-Compliant
- A required evidence file in Salesforce Files instead of only a link
- An Experience Cloud portal for external auditors

---

## Repository contents

| Path | What's in it |
| --- | --- |
| `README.md` | This overview |
| `screenshots/` | 56 numbered screenshots of the build and tests, plus the video thumbnail |
| `data/compliance-items-bulk-test-50.csv` | The 50-row file used for the bulk-safety test (test 13) |
| `compliance-tracker/` | Salesforce DX project with the app's metadata, retrieved from the org with Salesforce CLI: the custom object (with its Private sharing model and the `Reviewer_Access__c` Apex sharing reason), fields and validation rules, page and compact layouts, Path, Lightning app and pages, all 4 flows, the custom notification type, both permission sets, the three roles, the sharing rule, the reports and dashboard, the Apex code (`ComplianceItemSharing`, `ComplianceItemService`, their test classes and `ComplianceItemTrigger`) and the `myReviewQueue` Lightning Web Component. `scripts/apex/backfill-reviewer-shares.apex` is the one-off back-fill script, `code-analyzer.yml` holds the scan settings, and `manifest/package.xml` lists every component. |

## Built with

Salesforce Developer Edition · Flow Builder (record-triggered, scheduled-path and screen flows) · Validation Rules · Path · Lightning App Builder · Roles, Sharing Settings & Sharing Rules · Permission Sets & Field-Level Security · Apex (triggers, managed sharing, user-mode service class, unit tests) · Lightning Web Components (wire service, `refreshApex`, NavigationMixin, toasts) · Custom Notifications · Salesforce Mobile App (iPhone and iPad) · Reports & Dynamic Dashboards · Data Import Wizard · Salesforce CLI · Salesforce Code Analyzer (PMD, ESLint) · VS Code + Salesforce Extension Pack · Git

**Author:** Chester Green · [LinkedIn](https://www.linkedin.com/in/chester-a-green/) · [Demo video](https://youtu.be/Ki7eFLC6tYc)
