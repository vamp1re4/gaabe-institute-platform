import { validateSignature } from './signatures';

type ProcessingMessage = { assetId: string; kind: 'file_validation' };

type ClaimedJob = {
  job_id: string;
  asset_id: string;
  r2_key: string;
  content_type: string;
  byte_size: number;
};

export interface ContentProcessingEnv {
  ASSETS: R2Bucket;
  SUPABASE_URL: string;
  SUPABASE_SERVICE_ROLE_KEY: string;
}

function isMessage(value: unknown): value is ProcessingMessage {
  if (!value || typeof value !== 'object') return false;
  const message = value as Record<string, unknown>;
  return message.kind === 'file_validation'
    && typeof message.assetId === 'string'
    && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(message.assetId);
}

async function rpc(fetcher: typeof fetch, env: ContentProcessingEnv, procedure: string, body: Record<string, unknown>) {
  return fetcher(`${env.SUPABASE_URL}/rest/v1/rpc/${procedure}`, {
    method: 'POST',
    headers: {
      apikey: env.SUPABASE_SERVICE_ROLE_KEY,
      authorization: `Bearer ${env.SUPABASE_SERVICE_ROLE_KEY}`,
      'content-type': 'application/json',
    },
    body: JSON.stringify(body),
  });
}

async function complete(
  fetcher: typeof fetch,
  env: ContentProcessingEnv,
  jobId: string,
  outcome: 'accepted' | 'quarantined' | 'retryable_failure',
  errorCode: string | null,
  errorDetail: string | null,
  result: Record<string, unknown>,
) {
  const response = await rpc(fetcher, env, 'complete_asset_validation', {
    p_job_id: jobId,
    p_outcome: outcome,
    p_error_code: errorCode,
    p_error_detail: errorDetail,
    p_result: result,
  });
  if (!response.ok) throw new Error('asset_validation_completion_failed');
}

async function processValidation(fetcher: typeof fetch, env: ContentProcessingEnv, assetId: string) {
  const claimResponse = await rpc(fetcher, env, 'claim_asset_processing_job', { p_asset_id: assetId });
  if (!claimResponse.ok) throw new Error('asset_validation_claim_failed');
  const rows = await claimResponse.json() as ClaimedJob[];
  const job = rows[0];
  // An identical queue delivery may arrive after an earlier consumer has
  // claimed or completed it. It is safe to acknowledge without reprocessing.
  if (!job) return;

  const object = await env.ASSETS.get(job.r2_key, { range: { offset: 0, length: 64 } });
  if (!object) {
    await complete(fetcher, env, job.job_id, 'quarantined', 'missing_object', 'The uploaded object is unavailable.', {});
    return;
  }
  if (object.size !== job.byte_size) {
    await complete(fetcher, env, job.job_id, 'quarantined', 'size_mismatch', 'The stored object size does not match upload metadata.', {
      expected_byte_size: job.byte_size,
      stored_byte_size: object.size,
    });
    return;
  }

  const sample = new Uint8Array(await object.arrayBuffer());
  const result = validateSignature(job.content_type, sample);
  if (!result.accepted) {
    await complete(fetcher, env, job.job_id, 'quarantined', result.code, result.detail, {});
    return;
  }
  await complete(fetcher, env, job.job_id, 'accepted', null, null, {
    detected_type: result.detectedType,
    byte_size: object.size,
  });
}

export function createContentProcessingWorker(fetcher: typeof fetch = fetch) {
  return {
    async fetch(request: Request): Promise<Response> {
      const url = new URL(request.url);
      if (request.method === 'GET' && url.pathname === '/health') {
        return Response.json({ service: 'content-processing', ready: true }, {
          headers: { 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' },
        });
      }
      return Response.json({ error: 'not_found' }, { status: 404, headers: { 'x-content-type-options': 'nosniff' } });
    },
    async queue(batch: MessageBatch<unknown>, env: ContentProcessingEnv): Promise<void> {
      for (const message of batch.messages) {
        if (!isMessage(message.body)) {
          message.ack();
          continue;
        }
        try {
          await processValidation(fetcher, env, message.body.assetId);
          message.ack();
        } catch {
          // Let Queues apply its configured bounded retry and dead-letter path.
          message.retry();
        }
      }
    },
  } satisfies ExportedHandler<ContentProcessingEnv>;
}

export default createContentProcessingWorker();
