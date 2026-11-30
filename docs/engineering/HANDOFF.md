# Handoff — content foundation start

## Implemented on `codex/content-foundation`

- Additive migration `20261128123857_content_processing_foundation.sql`.
- Asset processing states, private job records, derivative metadata and
  organization-scoped course attachments.
- Transactional `create_uploaded_asset` RPC that produces asset metadata,
  validation job and audit event together.
- R2 Worker upload policy for supported formats and matching MIME types.
- Private upload control in the production admin portal.
- Worker unit tests and inclusion of the asset Worker in `npm run verify`.

## Verified locally

- `npm run verify`: type checks passed; 42 tests passed; student and admin
  production builds passed.

## Intentionally not done

- Migration was not applied to Supabase.
- Worker and web apps were not deployed.
- No new Cloudflare Queue, malware scanner, document-conversion provider,
  Gemini credential or paid service was created.
- No uploaded file is yet automatically validated or converted; it remains
  queued until CNT-002 is built and approved.

## In progress

- Additive worksheet-version schema: immutable published versions and question
  snapshots are being added without replacing the existing worksheet tables.
