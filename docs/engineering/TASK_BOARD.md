# Engineering task board

This board supersedes the old “demo” framing. Gaabe Institute is a production
client project for one active teacher serving multiple grades. The existing
organization model remains so future teachers can be added without a rewrite.

| ID | Owner | Status | Acceptance criteria |
|---|---|---|---|
| CNT-001 | Codex | Tested, awaiting review | Private, allowlisted R2 ingestion creates an audited queued processing job and cannot publish original files. |
| CNT-002 | Codex | Tested, awaiting review | Queue consumer verifies persisted file signatures and size, quarantines invalid objects, and records bounded retryable failures. Provisioning the Queue and an isolated malware/conversion service requires approval. |
| CNT-003 | Codex | Ready | Derived PDF/image/text previews are versioned and served only after authorization. |
| WKS-001 | Codex | Under review | Versioned worksheet storage, teacher draft replacement and owner-controlled publishing APIs are implemented. The visual editor remains. |
| WKS-002 | Codex | Under review | Server-confirmed optimistic answer saves, duplicate-safe open attempts and submission receipts are implemented. Student UI integration, exams and reconnection UX remain. |
| AI-001 | Codex | Under review | Source-only Gemini queue gateway, model aliases, structured-output validation, job records and request budgets are implemented. Credential, Queue provisioning, live testing and feature-specific enqueue endpoints remain. |
| MRK-001 | Codex | Under review | Teacher-approved marking-scheme versions, deterministic grading primitives, AI-result records, moderation, and audit-preserving overrides are implemented. AI marking execution and grade publishing remain. |
| PAY-001 | Codex | Ready | Complete an isolated Stripe test checkout and webhook-to-entitlement integration test. Never enable live mode. |
| OPS-001 | Codex | Ready | Reconcile monitoring, backups, incident procedures and client-account handover. |

No task is production-complete merely because it compiles. Deployment and live
database application require separate owner approval.
