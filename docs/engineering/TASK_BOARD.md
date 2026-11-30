# Engineering task board

This board supersedes the old “demo” framing. Gaabe Institute is a production
client project for one active teacher serving multiple grades. The existing
organization model remains so future teachers can be added without a rewrite.

| ID | Owner | Status | Acceptance criteria |
|---|---|---|---|
| CNT-001 | Codex | Tested, awaiting review | Private, allowlisted R2 ingestion creates an audited queued processing job and cannot publish original files. |
| CNT-002 | Codex | Tested, awaiting review | Queue consumer verifies persisted file signatures and size, quarantines invalid objects, and records bounded retryable failures. Provisioning the Queue and an isolated malware/conversion service requires approval. |
| CNT-003 | Codex | Ready | Derived PDF/image/text previews are versioned and served only after authorization. |
| WKS-001 | Codex | In progress | Versioned worksheet storage is implemented; editor and publish APIs remain. No historical attempt can change after a publish revision. |
| WKS-002 | Codex | Blocked by WKS-001 | Server-confirmed autosave, conflict recovery, submission receipts and timed exams. |
| AI-001 | Codex | Blocked by owner approval | Gemini gateway with server-only key, model routing, cost limits and prompt-injection isolation. |
| PAY-001 | Codex | Ready | Complete an isolated Stripe test checkout and webhook-to-entitlement integration test. Never enable live mode. |
| OPS-001 | Codex | Ready | Reconcile monitoring, backups, incident procedures and client-account handover. |

No task is production-complete merely because it compiles. Deployment and live
database application require separate owner approval.
