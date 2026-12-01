import { validateUpload } from './validation';

export interface AssetWorkerEnv {
  ASSETS: R2Bucket;
  PROCESSING_QUEUE: Queue<ProcessingMessage>;
  SUPABASE_URL: string;
  SUPABASE_PUBLISHABLE_KEY: string;
  ALLOWED_ORIGINS: string;
}

type ProcessingMessage = { assetId: string; kind: 'file_validation' };

const MAX_BYTES = 25 * 1024 * 1024;
const JSON_HEADERS = {
  'content-type': 'application/json; charset=utf-8',
  'cache-control': 'no-store',
  'content-security-policy': "default-src 'none'; frame-ancestors 'none'; base-uri 'none'",
  'referrer-policy': 'no-referrer',
  'x-content-type-options': 'nosniff',
  'x-frame-options': 'DENY',
};

function json(value: unknown, status = 200, headers: HeadersInit = {}) {
  return new Response(JSON.stringify(value), { status, headers: { ...JSON_HEADERS, ...headers } });
}

function cors(request: Request, env: AssetWorkerEnv): Record<string, string> | null {
  const origin = request.headers.get('origin');
  if (!origin) return {};
  const allowed = env.ALLOWED_ORIGINS.split(',').map((value) => value.trim());
  return allowed.includes(origin) ? { 'access-control-allow-origin': origin, vary: 'origin' } : null;
}

function bearer(request: Request) {
  const value = request.headers.get('authorization');
  return value?.startsWith('Bearer ') && value.length > 7 ? value : null;
}

async function supabase(fetcher: typeof fetch, env: AssetWorkerEnv, authorization: string, path: string, init: RequestInit = {}) {
  return fetcher(`${env.SUPABASE_URL}/rest/v1/${path}`, {
    ...init,
    headers: { apikey: env.SUPABASE_PUBLISHABLE_KEY, authorization, ...(init.headers ?? {}) },
  });
}

async function canUpload(fetcher: typeof fetch, env: AssetWorkerEnv, authorization: string, organizationId: string) {
  const response = await supabase(fetcher, env, authorization, `organization_members?organization_id=eq.${encodeURIComponent(organizationId)}&select=role`);
  if (!response.ok) return false;
  const rows = await response.json() as Array<{ role?: string }>;
  return rows.some((row) => row.role === 'owner' || row.role === 'admin' || row.role === 'teacher');
}

function uploadLength(request: Request) {
  const length = Number(request.headers.get('content-length') ?? 0);
  return Number.isSafeInteger(length) && length > 0 && length <= MAX_BYTES ? length : null;
}

function uploadFilename(request: Request) {
  const raw = request.headers.get('x-filename');
  if (!raw) return null;
  try { return decodeURIComponent(raw); } catch { return null; }
}

async function deleteObjectQuietly(env: AssetWorkerEnv, r2Key: string) {
  try { await env.ASSETS.delete(r2Key); } catch { /* Compensating deletion is best effort; the key is unguessable. */ }
}

export function createAssetWorker(fetcher: typeof fetch = fetch) {
  return {
    async fetch(request: Request, env: AssetWorkerEnv): Promise<Response> {
      const requestCors = cors(request, env);
      if (requestCors === null) return json({ error: 'origin_not_allowed' }, 403);
      if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: { ...requestCors, 'access-control-allow-methods': 'GET, POST, OPTIONS', 'access-control-allow-headers': 'authorization, content-type, x-filename, x-organization-id, x-course-id', 'access-control-max-age': '600' } });
      const authorization = bearer(request);
      if (!authorization) return json({ error: 'unauthorized' }, 401, requestCors);
      const url = new URL(request.url);

      if (request.method === 'POST' && url.pathname === '/v1/assets') {
        const organizationId = request.headers.get('x-organization-id');
        const courseId = request.headers.get('x-course-id');
        const filename = uploadFilename(request);
        const contentType = request.headers.get('content-type')?.split(';')[0]?.trim().toLowerCase() ?? '';
        if (!filename) return json({ error: 'invalid_filename' }, 400, requestCors);
        const validation = validateUpload(filename, contentType);
        const length = uploadLength(request);
        if (!organizationId || !request.body || !length) return json({ error: 'invalid_upload' }, 400, requestCors);
        if (!validation.ok) return json({ error: validation.code }, 400, requestCors);
        if (!await canUpload(fetcher, env, authorization, organizationId)) return json({ error: 'forbidden' }, 403, requestCors);

        const assetId = crypto.randomUUID();
        const r2Key = `organizations/${organizationId}/assets/${assetId}`;
        await env.ASSETS.put(r2Key, request.body, { httpMetadata: { contentType: validation.contentType, contentDisposition: `attachment; filename="${filename.replaceAll('"', '')}"` } });

        const stored = await supabase(fetcher, env, authorization, 'rpc/create_uploaded_asset', {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({
            p_asset_id: assetId,
            p_organization_id: organizationId,
            p_r2_key: r2Key,
            p_original_filename: filename,
            p_content_type: validation.contentType,
            p_byte_size: length,
            p_course_id: courseId || null,
          }),
        });
        if (!stored.ok) {
          await deleteObjectQuietly(env, r2Key);
          return json({ error: 'metadata_failed' }, 502, requestCors);
        }
        const asset = await stored.json() as { id: string; original_filename: string; content_type: string; byte_size: number; processing_status: string };
        try {
          await env.PROCESSING_QUEUE.send({ assetId, kind: 'file_validation' });
        } catch {
          // The metadata row remains queued, but do not report this as a
          // successful upload when the durable processing trigger failed.
          return json({ error: 'processing_enqueue_failed', assetId }, 503, requestCors);
        }
        return json({ asset: { ...asset, processingStatus: asset.processing_status } }, 201, requestCors);
      }

      const match = /^\/v1\/assets\/([0-9a-f-]{36})$/.exec(url.pathname);
      if (request.method === 'GET' && match) {
        const assetResponse = await supabase(fetcher, env, authorization, 'rpc/authorize_asset_delivery', {
          method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ p_asset_id: match[1] }),
        });
        if (!assetResponse.ok) return json({ error: 'asset_lookup_failed' }, 502, requestCors);
        const [asset] = await assetResponse.json() as Array<{ r2_key: string; original_filename: string; content_type: string }>;
        if (!asset) return json({ error: 'not_found' }, 404, requestCors);
        const object = await env.ASSETS.get(asset.r2_key);
        if (!object) return json({ error: 'not_found' }, 404, requestCors);
        return new Response(object.body, { headers: { ...requestCors, 'content-type': asset.content_type, 'content-disposition': `inline; filename="${asset.original_filename.replaceAll('"', '')}"`, 'cache-control': 'private, no-store, max-age=0', 'x-content-type-options': 'nosniff', 'x-frame-options': 'DENY', 'referrer-policy': 'no-referrer' } });
      }
      return json({ error: 'not_found' }, 404, requestCors);
    },
  } satisfies ExportedHandler<AssetWorkerEnv>;
}

export default createAssetWorker();
