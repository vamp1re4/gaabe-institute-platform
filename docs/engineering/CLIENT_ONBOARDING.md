# Client content and account handover

This is the Item 8 runbook. It deliberately does not use placeholder students,
invent guardian consent, or publish unapproved educational material.

## Client-owned accounts before launch

- Transfer the GitHub repository, Cloudflare account/resources, Supabase
  project, Firebase project, R2 bucket, Resend domain/API ownership, and Stripe
  account to client-controlled organizations. Grant Tech.Tasks least-privilege
  operational access only where the client requests it.
- Rotate all Worker secrets after transfer. Confirm the new client-owned secret
  values are present without printing them in chat, commits, or browser code.
- Keep Stripe in test mode until merchant eligibility, currency support, tax,
  refund, and client approval are confirmed separately.

## Teacher content intake order

1. Create the teacher account and institute organization; verify staff role.
2. Add academic year, grade/class groups, and real enrolled learner accounts.
3. Upload source lessons/files through the private asset flow. Wait for each
   asset's validation/processing status before linking it to content.
4. Create a course, lesson, worksheet, marking scheme, and presentation from
   teacher-approved source material. Preview as a learner before publishing.
5. Add reviewed English and Dhivehi copy. Verify real Thaana/Arabic content on
   Android, iOS, and desktop rather than accepting machine translation blindly.
6. Create guardian accounts only with documented consent, then link through
   Admin → Learner support. Test each guardian sees only the correct child.
7. Create test subscriptions and complete the separate Stripe test checkout
   flow before considering payments ready.

## Acceptance evidence to retain

- Teacher sign-in and role verification.
- One real course/lesson/worksheet publication preview.
- A learner's autosave, submission, teacher moderation, and published-result
  journey.
- Guardian-consent record and cross-child access denial check.
- Asset authorization denial for an unrelated learner.
- Mobile screenshots using real English, Dhivehi, Arabic, and mixed content.
- Backup-restore rehearsal record and a client-approved launch sign-off.
