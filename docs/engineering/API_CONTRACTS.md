# API contracts

## Private asset ingestion

**Worker:** `gaabe-private-assets`  
**Endpoint:** `POST /v1/assets`  
**Caller:** authenticated staff browser only

Required headers:

- `Authorization: Bearer <Firebase ID token>`
- `X-Organization-Id: <organization UUID>`
- `X-Course-Id: <course UUID>` (optional for an unlinked library upload)
- `X-Filename: <URI-encoded original filename>`
- `Content-Type: <allowlisted MIME type>`

The request body is the file stream. The Worker accepts files up to 25 MiB in
this first implementation. It only accepts a recognized filename extension and
an exactly matching MIME type. The original is written with private R2 cache
and attachment-only metadata, then the database RPC creates the asset,
validation job, course link and audit event atomically.

Successful response:

```json
{
  "asset": {
    "id": "uuid",
    "original_filename": "lesson.pdf",
    "content_type": "application/pdf",
    "byte_size": 12345,
    "processingStatus": "queued"
  }
}
```

The response is **not** proof that a document is safe or published. `queued`
means no processor has validated it yet. The endpoint returns `409
asset_not_ready` for reads until the processing service marks the asset ready.

## Database entrypoint

`public.create_uploaded_asset(...)` is the only browser-callable path that
creates asset metadata. It verifies the Firebase identity and staff membership,
enforces an organization-scoped R2 key, creates the validation job and writes
an audit event in one transaction. Direct client inserts into `public.assets`
are revoked.

## Processing boundary

Only a future server-side processing service using a privileged, non-browser
credential may update asset processing status or create derivatives. It must
not be exposed through the Supabase Data API or a frontend environment value.
# Processing workflow

`POST /v1/assets` is an authenticated staff upload endpoint. After its
transactional metadata RPC succeeds, it sends `{ "assetId": "uuid", "kind":
"file_validation" }` to the private `gaabe-content-processing` queue. A failed
queue publication returns `503 processing_enqueue_failed`; the client must not
present the upload as available.

The queue consumer has no browser-facing API. It claims a queued job through
the service-role-only `claim_asset_processing_job` RPC, validates the R2 object
against its persisted size and declared signature, then calls
`complete_asset_validation`. Duplicate queue delivery is safe: only one
consumer can claim a queued job. Temporary Worker or database failures use
Cloudflare Queue retries and its configured dead-letter path.

Successful signature validation changes an asset only to the private
`processing` state. It does **not** make an original downloadable or renderable.
Malware scanning, safe conversion, OCR, page rendering and derivative approval
remain a separate, isolated stage.

# Worksheet runtime RPCs

All worksheet RPCs require an authenticated Gaabe Firebase JWT. They are
server-authoritative and are the supported production write path; browser
clients do not receive permission to write attempt records directly.

| RPC | Caller | Input | Result / errors |
|---|---|---|---|
| `create_worksheet_draft` | authorized teacher | worksheet UUID, title, instruction object | next immutable-version draft |
| `replace_worksheet_draft_questions` | authorized teacher | draft UUID, its current `updated_at`, question array | saved draft; rejects stale editor updates |
| `publish_worksheet_draft` | organization owner | draft UUID | archives the previous published revision, then publishes exactly one replacement |
| `begin_worksheet_attempt` | eligible learner | published version UUID | existing open attempt or a new pinned attempt |
| `save_worksheet_answer` | attempt owner | attempt UUID, version-question UUID, JSON answer, expected revision | next answer revision; rejects stale saves and oversized payloads |
| `submit_worksheet_attempt` | attempt owner | attempt UUID | server-generated submission receipt after required-answer validation |

Question payloads for draft replacement are structured JSON objects containing
`position`, `question_type`, `prompt`, optional `configuration`,
`maximum_marks`, and optional `required`. A published version is never edited:
teacher changes go through a new draft so historical student answers retain the
exact questions they were shown.

# AI gateway contract

The `gaabe-ai-gateway` Worker is queue-consumer only: browsers cannot call it
and never receive a Gemini credential. A future authorized feature endpoint may
enqueue only `{ "jobId": "uuid" }`. The Worker claims that job through a
service-role-only RPC, resolves its logical model alias from Worker
configuration, and submits a JSON-only request to Gemini.

Each job contains separately stored `trusted_context` (teacher-approved rubric
or instruction) and `untrusted_input` (student answer or uploaded text). The
gateway makes that separation explicit in its prompt envelope and validates the
returned JSON before recording it. A malformed result, missing alias, provider
failure, or exhausted request budget never grants marks, publishes content, or
modifies grades. Feature-specific endpoints, marking limits and teacher
moderation are still required before the AI gateway can be used.

# Marking and moderation contract

Marking schemes are private, versioned records tied to a specific immutable
worksheet version. They contain teacher-approved criteria, optional exact
answers for deterministic question types, accepted alternatives, and a
strictness profile. Students cannot read them.

Exact question types use the server-authoritative deterministic grader. Open
answers remain pending until an AI marking job produces a validated result and,
where required, a teacher reviews it. Results have hard database bounds from
zero to that question's maximum marks. `apply_teacher_mark_override` is the
only supported override path; it requires staff authorization and creates an
immutable audit record. Grades are never student-visible until a later explicit
publication action.

