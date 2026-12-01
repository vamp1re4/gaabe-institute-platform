# Content protection capability boundary

## Enforced now

- Original uploads are stored in a private R2 bucket through the authenticated
  asset Worker; browsers do not receive R2 credentials.
- Only staff in the selected organization can upload.
- Delivery is authorized server-side for each request. A learner must have an
  active enrollment for content linked to the requested asset; staff must
  belong to the asset's organization. Requests for an asset that is not
  `ready` are denied.
- Every authorized delivery is recorded in `asset_access_events`. Assets use
  `inline` presentation with `private, no-store`, `X-Content-Type-Options`,
  `X-Frame-Options: DENY`, and `Referrer-Policy: no-referrer` headers.
- R2 remains private: browsers receive neither bucket credentials nor a public
  object URL.
- Course approval rejects linked material that is not marked `ready`.

## Before general learner document release

- Expiring, resource-specific derived-page/media authorizations rather than
  serving a complete original to the browser.
- Per-student watermarks on derived document pages and video overlays.
- Session revocation, device limits, and print/copy deterrence that preserves
  accessibility.
- A dedicated page-rendering pipeline for formats that cannot safely receive a
  dynamic watermark at the Worker edge.

## Honest limitation

A website cannot universally prevent screenshots, screen recordings, browser
extraction or photography by an authorized viewer. This project will use
server-side access control and accountable watermarking, not claim impossible
browser-level guarantees. The current Worker protects authorization, cache
handling, and auditability; it does not claim to watermark arbitrary original
files or stop OS-level capture.
