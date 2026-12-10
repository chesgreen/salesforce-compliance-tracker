# Compliance Tracker — Salesforce Declarative Automation Project

A no-code Salesforce app that tracks regulatory requirements (GDPR, SOX, OSHA, NIST and more), routes evidence to reviewers, escalates high-risk items and flags missed deadlines automatically. Built in a Salesforce Developer Edition org with record-triggered flows, validation rules, a permission set, the Salesforce mobile app and a Lightning dashboard.

## ▶ Demo video (2:27)

[![Watch the demo on YouTube](screenshots/00-demo-video-thumbnail.png)](https://youtu.be/Ki7eFLC6tYc)

**[Watch on YouTube](https://youtu.be/Ki7eFLC6tYc)**: a Critical item escalated on save → a validation rule blocking review without a reviewer → review routing with an iPhone push → the duplicate guard in Flow 2 → the scheduled-path queue → the live Compliance Health dashboard.

**Highlights**
- 4 flows: a before-save flow, an after-save notification flow, a scheduled-path deadline flow and an admin cleanup screen flow
- Review and escalation alerts as tasks, bell notifications and **mobile push notifications**
- **Duplicate guards** in two flows: resubmitting an item doesn't create a second review request, and re-entering the schedule doesn't create a second reminder
- Scheduled reminders that cancel themselves when work is finished
- 18-case test plan, all passed, including a **50-record bulk import with 0 failures**
- Tested as a standard user on desktop and on iPhone

---

## The scenario (fictional)

This project models a fictional mid-size company that tracks compliance work in spreadsheets. Deadlines slip, nobody knows who is reviewing what, and when auditors ask for evidence it is scattered across inboxes.

## The solution

Every requirement becomes a **Compliance Item** with an owner, a reviewer, a due date, a risk level and a link to its evidence. Validation rules stop incomplete records, a guided Path shows people what to do at each stage, and flows do the chasing: they stamp key dates, notify reviewers, escalate risky items, send 7-day reminders and mark late work Overdue. A dashboard on the app's Home page shows the compliance manager where things stand.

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

## Security model

- **Profile:** Standard User (baseline access)
- **Permission set** `Compliance Tracker User`: Read, Create and Edit on Compliance Items (no Delete), plus access to the Compliance Tracker app
- **Page layout:** System Tracking fields are read-only for standard users

Tested by logging in as a standard user: no pencils on System Tracking fields, no Delete or Change Owner buttons, and an attempt to transfer ownership through the Owner field was refused by Salesforce.

| Read-only fields as a standard user | Ownership change refused |
| --- | --- |
| ![Standard user record actions](screenshots/29-standard-user-record-actions.png) | ![Transfer blocked](screenshots/30-standard-user-transfer-blocked.png) |

## Mobile

The same app runs in the Salesforce mobile app: the reviewer signs in on iPhone, receives push notifications from Flow 2, and sees the compact-layout fields in the record header.

| Compliance Items on iPhone | Compact layout |
| --- | --- |
| ![Mobile Compliance Items tab](screenshots/22-mobile-compliance-items-tab.png) | ![Mobile compact layout](screenshots/25-mobile-compact-layout.png) |

## Reports and dashboard

Five reports in a shared **Compliance** folder feed the **Compliance Health** dashboard, set as the Compliance Tracker app's Home page:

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

## Testing

All 18 test cases passed (December 2026).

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
| 14 | Permissions | Standard user can't edit system fields, delete, or change owner |
| 15 | No duplicate reminder | Re-entering the conditions keeps one reminder task |
| 16 | Reminder still created | A new item still gets exactly one reminder |
| 17 | No duplicate review request | Resubmitting while a review task is open creates no new task and no push |
| 18 | Fresh review after completion | Once earlier review tasks are completed, resubmitting creates exactly one new task + push |

![Bulk import: 50 processed, 0 failed](screenshots/31-bulk-import-50-records.png)

The bulk test file is in [`data/compliance-items-bulk-test-50.csv`](data/compliance-items-bulk-test-50.csv).

## What I'd add next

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
| `screenshots/` | 36 numbered screenshots of the build and tests, plus the video thumbnail |
| `data/compliance-items-bulk-test-50.csv` | The 50-row file used for the bulk-safety test (test 13) |
| `compliance-tracker/` | Salesforce DX project with the app's metadata, retrieved from the org with Salesforce CLI: the custom object, fields and validation rules, page and compact layouts, Path, Lightning app and pages, all 4 flows, the custom notification type, the permission set, and the reports and dashboard. `manifest/package.xml` lists every component. |

## Built with

Salesforce Developer Edition · Flow Builder (record-triggered, scheduled-path and screen flows) · Validation Rules · Path · Lightning App Builder · Permission Sets · Custom Notifications · Salesforce Mobile App · Reports & Dashboards · Data Import Wizard · Salesforce CLI · VS Code + Salesforce Extension Pack · Git

**Author:** Chester Green · [LinkedIn](https://www.linkedin.com/in/chester-a-green/) · [Demo video](https://youtu.be/Ki7eFLC6tYc)
