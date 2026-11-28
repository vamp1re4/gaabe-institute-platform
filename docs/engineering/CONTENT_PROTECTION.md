# Content protection capability boundary

## Enforced now

- Original uploads are stored in a private R2 bucket through the authenticated
  asset Worker; browsers do not receive R2 credentials.
- Only staff in the selected organization can upload.
- Originals use attachment-only delivery, `private, no-store` caching and are
  unavailable while queued for processing.
- Course approval rejects linked material that is not marked `ready`.

## Planned before learner document delivery

- Server-side entitlement checks for every derived page/media request.
- Short-lived, resource-specific authorization.
- Derived page images/text rather than direct original-document delivery.
- Optional per-student watermark overlays and access audit events.
- Session revocation and controlled print/copy deterrence that preserves
  accessibility.

## Honest limitation

A website cannot universally prevent screenshots, screen recordings, browser
extraction or photography by an authorized viewer. This project will use
server-side access control and accountable watermarking, not claim impossible
browser-level guarantees.
