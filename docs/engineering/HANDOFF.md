# Handoff — content foundation

## Implemented on `codex/content-foundation`

- Additive migration `20261128123857_content_processing_foundation.sql`.
- Asset processing states, private job records, derivative metadata and
  organization-scoped course attachments.
- Transactional `create_uploaded_asset` RPC that produces asset metadata,
  validation job and audit event together.
- R2 Worker upload policy for supported formats and matching MIME types.
- Private upload control in the production admin portal.
- Worker unit tests and inclusion of the asset Worker in `npm run verify`.
- Additive migration `20261130182112_content_processing_queue.sql`, defining
  service-role-only atomic job claim and completion RPCs.
- A `gaabe-content-processing` Queue consumer source Worker. It validates the
  stored object's byte size and file signature before moving the asset into its
  next private processing state; invalid objects are quarantined.
- The asset Worker now publishes a durable file-validation job after metadata
  creation and does not report upload success if publication fails.
- Signature checks for PDF, common image/audio/video types, legacy and modern
  Office formats, RTF, and an explicit SVG sanitization hold.

## Verified locally

- `npm run typecheck:content-processing`: passed.
- `npm run test`: 48 tests passed.

## Intentionally not done

- Migration was not applied to Supabase.
- Worker and web apps were not deployed.
- No Cloudflare Queue, malware scanner, document-conversion provider, Gemini
  credential or paid service was created.
- Source configuration references an intended Queue but does not provision it.
  The processor requires a `SUPABASE_SERVICE_ROLE_KEY` Worker secret only when
  it is separately deployed.
- Signature validation is not malware scanning, OCR, document conversion, or
  a safe preview renderer. Files remain private and unavailable to students
  until an isolated scanner/conversion stage produces approved derivatives.

## In progress

- Additive worksheet-version schema: immutable published versions and question
  snapshots are being added without replacing the existing worksheet tables.
- Additive migration `20261130182901_worksheet_runtime_apis.sql` introduces
  optimistic teacher draft updates, owner-controlled publish transitions,
  version-pinned student attempts, server-confirmed answer saves, and
  submission receipts. It has not been applied to Supabase.
- The visual worksheet editor, student production UI integration, timed exams,
  reconnect recovery interface, marking, and result publishing remain separate
  work. The local Supabase stack was unavailable, so this migration has had
  static review but not a live PostgreSQL replay.
- Additive migration `20261130183908_ai_gateway_foundation.sql` and the
  `gaabe-ai-gateway` Worker source establish queued, server-only Gemini job
  processing. It separates trusted teacher context from untrusted document or
  student data, uses configurable model aliases, JSON-schema output contracts,
  bounded retry, audit-ready job state, and organization request budgets.
- No Gemini API key, Cloudflare Queue, or AI Worker deployment was created.
  The Gemini local-project review bridge was configured but provider calls were
  unavailable, so its suggestions were not treated as implementation evidence.
- Additive migration `20261130184837_ai_marking_foundation.sql` adds private
  marking-scheme versions, criteria, result records, teacher overrides, and
  strict RLS. Deterministic grading logic is unit-tested in the shared
  worksheet package; semantic marking execution, teacher moderation screens,
  calibration, and grade publication have not been built or deployed.
