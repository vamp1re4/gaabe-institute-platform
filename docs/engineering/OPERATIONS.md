# Production operations and security baseline

## Service boundaries

- Supabase holds relational academic data and enforces organization and learner
  access through RLS plus Firebase-token validation.
- Private educational assets remain in R2 and are retrieved only through the
  asset Worker after server-side authorization.
- Gemini, Resend, Stripe, and Supabase service credentials are Worker secrets;
  they must never enter a Vite variable or client bundle.

## Backup and restoration

1. Enable and retain the Supabase project's managed database backups in the
   client-owned Supabase organization before launch.
2. Keep versioned private originals in R2 and regularly verify lifecycle and
   retention rules against the institute's data-retention decision.
3. At least once before launch, restore a non-production copy from a backup,
   confirm that migrations can be replayed, and document the recovery time.
4. Never run a restore against the live database as a test.

## Incident response

1. Contain: revoke affected Firebase sessions, Worker secrets, or provider keys
   as appropriate; disable the affected Worker route if access may be exposed.
2. Preserve evidence: record UTC timestamps, request IDs, Worker version IDs,
   and the smallest necessary log extracts. Do not export student answers into
   tickets or chat transcripts.
3. Assess scope from Supabase audit events, asset-access events, provider logs,
   and deployment history.
4. Recover with reviewed source, a new secret, and a verified deployment.
5. Inform the client under its approved privacy/incident process; document the
   cause and corrective action.

## Privacy and child data

- Collect only data required to operate teaching, assessment, guardian consent,
  and payments. Do not use student work for unrelated AI training or marketing.
- Teacher approval is mandatory before publishing AI-derived marks or learning
  recommendations.
- Guardian links require recorded consent evidence and can be revoked through
  the existing consent record. Guardians receive only their linked child's
  published information.
- Before launch, the client must approve retention, deletion/export requests,
  staff access, guardian consent wording, and the provider data-processing
  terms applicable in its jurisdiction.

## Known control boundaries

- Firebase identities may be represented as Supabase's `anon` role. Browser
  RPCs therefore validate the dedicated Firebase issuer/audience and identity
  in addition to database privileges. Service-only RPCs are explicitly denied
  to both `anon` and `authenticated`.
- Cloudflare Workers enforce payload bounds and origin checks. A distributed
  per-user/IP rate-limit binding is still a launch prerequisite; do not pretend
  an in-memory counter is a production rate limiter.
- Browser delivery cannot universally prevent screenshots or extraction by an
  authorized viewer. See `CONTENT_PROTECTION.md`.
