# Share to Halation: document intake

What is left of the plan: the owner's decisions and the parts that are not built. The built parts (share sheet, Inbox, batch review, rules and the skill file) are specified by the code and tests in `apps/ios/HowMuch/Capture` and `apps/ios/HowMuchTests`. Section numbers are the original plan's, so they have gaps.

## 4. Owner decisions

| Question | Decision |
| --- | --- |
| Where reading happens | On the phone. Most people will use Halation as a standalone iOS app, so there is no server step (owner, 18 Oct 2026; this replaces the earlier hybrid plan that read PDFs and long documents on the Worker). Text is read on device; when the owner has set up their own AI provider and key, that provider reads the text first, then Apple Intelligence, then the line reader. |
| Images to outside models | Allowed in principle (owner, 7 Oct 2026), but not built: only the text read on the phone goes to the owner's AI provider. Images never leave the phone. |
| Flow after Send | Fire and forget; a local notification when ready to review. |
| Auto-saving | High-confidence items may save themselves as **unapproved** ("new"), using a different-colour new indicator (teal) so agent-added rows are obvious. Everything else waits for review. |
| Fix to a reconciled row | Warn, don't block ("Reconciled 6 Oct · approving reopens it"). |
| Skill file and rules storage | On the server when connected, on the device otherwise. |
| External agents | Should read and write the skill file and rules through the API, and submit jobs into the same Inbox. |
| Rules export | Plain text, bundled with other exports (low priority). Needs the "Export everything" feature, which is being built separately. |

### 7.5 Reconcile ([05](share-intake/05-reconcile.png))

- Title "Reconcile" / "UOB One · 1 to 30 Sep 2026".
- Balance panel: "Statement closing" and "Register at 30 Sep" side by side, then "Off by −$14.20" (red) or "Balanced" (green tick), with "Adding the 2 missing balances it".
- Segmented: Matched 41 · Missing 2 · Extra 1. Matched collapsed by default. Missing are New proposals with checkboxes. Extra rows offer **Keep** (not yet posted), **Mark cleared and match…**, **Delete…** (confirmed).
- Footnotes: "Already reconciled through 31 Aug." and "The PDF is deleted from your server once you finish here."
- Bottom: **Add 2 missing**, then **Reconcile through 30 Sep…**, which opens the existing reconciliation sheet with balance and date prefilled so its acknowledgement copy stays the single source. The outbox must drain first (per `offline-writes.md`).
- States: statement for a different account ("This looks like a UOB statement but was sent to DBS", **Switch to UOB**); multi-account statement (one segment per account); unsure period (editable period row).

## 10. Routing and evals

Routing below is superseded: reading stays on the phone (section 4). The eval set still applies, now comparing the owner's provider with Apple Intelligence and the line reader.

Starting rule: one image under N recognised lines → on device; PDF, multi-page or over N lines → server. The share sheet shows the destination; the owner can override it. Do not surface eval scores in the product.

Measure per source type: field accuracy (amount, date, payee, direction), add-vs-fix precision, duplicate recall, latency, cost, and auto-save precision (how often an auto-saved row is later edited or deleted).

Eval set from the owner's own material, de-identified, alongside `fixtures/`, each with an expected-proposals JSON: about 15 GrabPay/PayNow screenshots, 10 card receipts, 5 multi-currency receipts, 3 bank statement PDFs (one scanned), 5 fix cases with the target row and a note, 5 near-duplicates.

Privacy: superseded with the routing above. Nothing is uploaded to the Worker; the document's text goes only to the owner's own AI provider when one is set up (see [`docs/ai-providers.md`](../ai-providers.md#shared-documents-share-to-halation)).

## 11. Where Jev fits (to investigate)

Jev (TypeSafe AI) is already in Halation as a "System One" decision model: it answers a **Choice** question over options the code supplies, returns a probability distribution, and cannot produce a label it wasn't offered (`apps/api/src/categoriser.ts`). Today it picks categories on create, with auto-apply thresholds 0.6 with evidence and 0.85 without.

That shape (code supplies candidates, a fast model picks one, with calibrated-looking confidence) fits several decisions in this pipeline. The implementer should evaluate each against the eval set rather than assume:

1. **Category** for each New proposal. Already built; learned rules sit above it (a matching rule sets the category and skips Jev).
2. **Add vs fix target**: offer the matcher's candidate rows plus "None of these (new)". Jev picks; the deterministic score stays a gate. Could resolve the ambiguous middle band the matcher alone leaves to the owner.
3. **Duplicate or not** for near-matches.
4. **Account** when the owner chose "Let Halation decide": options are open accounts.
5. **Auto-save gate**: Jev's confidence as one input to whether a row saves itself as new, alongside rule hits and matcher strength.
6. **Rule scope** in Remember this?: options global / this account / this payee.
7. **Routing** (on device vs server) from document features, if a heuristic proves too blunt.
8. **Statement line kind** (spend, refund, payment, fee, cashback) for reconcile.

The likely split: a reading model (on-device or vision) extracts text and structure (System Two-ish, slower); deterministic code builds candidates; Jev makes the fast discrete choices; the owner reviews. Questions to answer: latency and cost per batch, how Jev's confidence correlates with correctness on the eval set, whether its distributions are a better auto-save signal than the reader's own confidence, and whether the TypeSafe key (server-only today) means these calls must run on the Worker, which matters for the on-device path when offline.

## 13. Phases

**First version:** share sheet UI with account, hint, note and destination line; multi-image and PDF activation in `HowMuchShare/Info.plist`; Job and Proposal persisted in the app group; on-device reading only; deterministic matcher; batch review with approve, edit, reject; local notifications; Inbox band; skill file on device; rules only through explicit confirm.

**Deferred from the first version** (the skill file and rules shipped on device only):

- Rule detail does not yet link its source examples to the register; it names the original batch while it is still in the Inbox.
- Currency and date order are stored in the skill file but nothing reads them, so the editor hides them. The duplicate window is live.
- Rule hit and override counts come from approvals in review only, not from later edits made in the register.
- Rules never change a row that is already in the register (Fix and Already in rows); they shape New rows only.
- Skill notes reach only the model readers (the owner's AI provider or Apple Intelligence), capped at 1,500 characters including account notes.
- Added in the first version: an on-device fallback line reader (`IntakeLineParser`) for when Apple Intelligence is unavailable or finds nothing. Its rows are capped at Likely and always reviewed.

**Phase 2:** reading with the owner's own AI provider first (built: the document's text, never the image, goes to the provider chosen in AI provider settings; on failure the read falls back to this device); reconcile jobs; auto-save as unapproved with the teal indicator; eval harness; Jev decisions that pass the evals. Server-side reading on the Worker is dropped. Syncing the skill and rules to the server waits until external agents need them (phase 3).

**Phase 3:** chat follow-up on batches; job submission through the API for external agents (OpenClaw and others), shown with their origin in the Inbox; iPad and web review; rules export through Export everything.

## 14. Riskiest assumptions to test

1. Fire and forget feels trustworthy. Watch for repeat shares of the same document.
2. Auto add-vs-fix is right often enough that Fix rows reassure rather than confuse. Measure flips and rejects.
3. Remember this? feels like control, not nagging. Watch how often it is dismissed and how broad proposed rules are.
4. Auto-save precision is high enough that teal NEW rows rarely need edits.
