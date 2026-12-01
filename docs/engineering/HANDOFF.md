# Handoff — content foundation

## 2026-12-01 — Teal Ocean UI/UX overhaul

- Replaced the retired Cobalt/blue-pink/blue-red visual directions with the
  shared Teal Ocean and selective Midnight Emerald semantic design system.
- Implemented independent light, dark, and system theme preference behavior,
  persistent local fallback, startup theme application, theme-aware browser
  chrome, Teal student frosted surfaces, and structured admin surfaces.
- Updated shared buttons, badges, notices, cards, forms, tables, worksheet
  surfaces, document chrome, progress indicators, navigation, focus states and
  mobile density without changing product APIs or business logic.
- See `DESIGN_SYSTEM.md` for token and typography ownership.

## 2026-12-01 — Item 7 hardening baseline

- Deployed `gaabe-private-assets` version
  `d8e88583-0ab6-4430-bbaf-9be369c28301` and `gaabe-ai-gateway` version
  `70fd7801-56d5-4203-a455-fb226c3639cd`.
- Asset and AI error responses now explicitly use no-store and defensive
  browser headers. AI browser routes stream and bound request bodies to 16 KiB
  before parsing, rather than buffering unbounded JSON.
- Corrected the asset Worker test to assert the current server-authorized R2
  flow. Targeted asset/AI tests passed (9 tests), as did both Worker typechecks.
- Supabase security audit confirmed browser-facing SECURITY DEFINER RPCs are
  executable by the `anon` database role because Firebase tokens map there.
  Each such function validates the dedicated Firebase token and its own actor
  authorization. Service-only RPCs are separately denied to `anon` and
  `authenticated`. This is an architectural caveat, not a clean-linter claim.
- Added `OPERATIONS.md` and `CLIENT_ONBOARDING.md` with backup/restore,
  incident, child-data, account-transfer, and real-content acceptance steps.

### Still required before launch

- Configure and validate a distributed rate-limiting control (Cloudflare WAF,
  Rate Limiting, or a reviewed Durable Object design); no in-memory substitute
  is represented as production protection.
- Run authenticated cross-user/RLS adversarial tests with real non-production
  learner, guardian, and staff accounts.
- Enable client-controlled backup retention and perform a non-production
  restore drill. Client legal approval is required for privacy, consent,
  retention, and incident-notification policies.

## 2026-12-01 — Guardian, recommendations and asset controls

### Implemented and deployed

- Applied `20261201183000_personalization_guardian_and_asset_access.sql` and
  `20261201190000_staff_personalization_directory.sql` to Supabase.
- Staff can use `/support` in the admin portal to link an existing guardian
  account to a learner, recording mandatory consent evidence, and to create a
  teacher-approved personal recommendation in English or Dhivehi.
- Guardians can use `/guardian` in the learner portal to see only children for
  whom they hold an active `learning_data` consent. The summary RPC exposes
  only published results, attendance, and published announcements.
- Learners see only their own published teacher recommendations on their
  dashboard. Direct browser writes are blocked by RLS.
- The `gaabe-private-assets` Worker now calls a server-authorized asset RPC on
  every retrieval. It requires staff organization membership or a learner's
  active enrollment, logs the authorized delivery, keeps R2 private, and
  returns strict no-store, nosniff, deny-frame and no-referrer headers.
- Deployed admin release `03d045e1-8318-4034-96c3-edfa9fd95219` and learner
  release `f3e668ad-d7e7-48f5-980b-be00f11cf8f5`.

### Verification and limits

- `npm run typecheck` and both production builds passed. The new routes return
  HTTP 200 on their deployed domains.
- No real learner and guardian accounts or consent evidence were supplied, so
  an authenticated guardian onboarding cycle has not been run. The staff UI
  deliberately refuses to invent a guardian account or consent record.
- Personalization is currently teacher-authored, learner-specific guidance;
  it is not an automated profiling engine or a substitute for teacher review.
- The delivery controls do not watermark arbitrary originals, issue expiring
  per-page views, or prevent OS-level screenshots/screen recording. See
  `CONTENT_PROTECTION.md` for the capability boundary.

## 2026-12-01 — Institute management foundation

- Applied `20261201170000_institute_management_foundation.sql` to Supabase.
- Adds organization-scoped academic years, classrooms, teacher and learner
  membership, attendance sessions/records, and published announcements.
- Direct table mutation is blocked by RLS; staff-only SECURITY DEFINER RPCs
  create academic years/classes, enroll learners, record attendance, and
  publish announcements. Learners may only read their own attendance and
  announcements addressed to their active classroom.
- This is backend foundation only. Admin/student management screens and
  operational end-to-end testing remain unfinished.

## 2026-12-01 — AI marking workflow recovery

### Implemented and deployed

- Applied Supabase migrations for durable AI marking workflow, teacher-owned
  batch items and progress, calibration controls and metrics, bilingual
  marking settings, learner-safe published-result reads, and marking-scheme
  authoring. The exact migration sources are under `supabase/migrations/`.
- Deployed `gaabe-ai-gateway` version `aef70ed6-36f0-4476-9362-22d177077caf`.
  It now dispatches teacher-created batches to `gaabe-ai-jobs`, validates a
  structured semantic-marking result, and recovers an already-completed job's
  durable result projection on queue redelivery instead of overwriting a
  teacher override.
- Deployed the staff portal version
  `76a73ce0-c72c-42f0-8542-2472c5fa21a1` at `admindemo.techtasks.store` with
  marking-scheme authoring, language/strictness controls, batch selection and
  progress, calibration controls, moderation overrides and publication.
- Deployed the student portal version
  `2a7b2686-2a1c-452f-a15a-3f2d91df6d75` at `clientdemo.techtasks.store`; its
  Results screen now reads only the signed-in learner's published, question-
  level results via a server-authorized RPC.

### Verified during implementation

- `npm run typecheck` passed.
- Both Vite production builds passed.
- `npm run typecheck:ai` passed.
- `services/ai-worker/src/schemas.test.ts` passed (3 tests).
- The AI Worker `/health` endpoint returned `{ "service": "ai-gateway", "ready": true }`.
- Post-deployment database inspection confirmed the batch, calibration,
  learner-results, settings and semantic-marking RPCs exist.

### Important remaining verification

- No real worksheet attempts or teacher account existed in the production
  database during this session, so no live Gemini call, authenticated batch,
  calibration comparison, moderation action, or learner-result view was run.
- Formal integration, RLS adversarial, queue retry, browser/device, and Gemini
  quality tests remain intentionally deferred; the system must not be called
  academically validated until a teacher reviews calibration samples.
- Student result publication intentionally remains teacher-controlled. AI jobs
  are forced into review and cannot publish marks.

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
