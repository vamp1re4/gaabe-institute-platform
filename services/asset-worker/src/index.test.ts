import { describe, expect, it, vi } from 'vitest';
import { createAssetWorker, type AssetWorkerEnv } from './index';

const env: AssetWorkerEnv = {
  ASSETS: {
    put: vi.fn(),
    get: vi.fn(),
    delete: vi.fn(),
  } as unknown as R2Bucket,
  PROCESSING_QUEUE: { send: vi.fn().mockResolvedValue(undefined) } as unknown as Queue<{ assetId: string; kind: 'file_validation' }>,
  SUPABASE_URL: 'https://example.supabase.co',
  SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_example',
  ALLOWED_ORIGINS: 'https://admindemo.techtasks.store',
};

function upload(filename: string, contentType: string, body = 'lesson') {
  return new Request('https://assets.example.test/v1/assets', {
    method: 'POST',
    headers: {
      origin: 'https://admindemo.techtasks.store',
      authorization: 'Bearer firebase-token',
      'x-organization-id': '00000000-0000-4000-8000-000000000001',
      'x-filename': filename,
      'content-type': contentType,
      'content-length': String(body.length),
    },
    body,
  });
}

describe('asset worker', () => {
  it('rejects an unsupported file before checking membership or writing R2', async () => {
    const fetcher = vi.fn();
    const worker = createAssetWorker(fetcher);
    const response = await worker.fetch(upload('lesson.exe', 'application/octet-stream'), env);
    expect(response.status).toBe(400);
    expect(await response.json()).toEqual({ error: 'unsupported_file_type' });
    expect(fetcher).not.toHaveBeenCalled();
    expect(env.ASSETS.put).not.toHaveBeenCalled();
  });

  it('rejects a declared MIME type that disagrees with the file extension', async () => {
    const fetcher = vi.fn();
    const worker = createAssetWorker(fetcher);
    const response = await worker.fetch(upload('lesson.pdf', 'image/png'), env);
    expect(response.status).toBe(400);
    expect(await response.json()).toEqual({ error: 'content_type_mismatch' });
    expect(fetcher).not.toHaveBeenCalled();
  });

  it('stores a valid upload privately and creates metadata through the transactional RPC', async () => {
    const fetcher = vi.fn()
      .mockResolvedValueOnce(new Response(JSON.stringify([{ role: 'teacher' }]), { status: 200 }))
      .mockResolvedValueOnce(new Response(JSON.stringify({ id: 'asset-1', original_filename: 'lesson.pdf', content_type: 'application/pdf', byte_size: 6, processing_status: 'queued' }), { status: 200 }));
    const worker = createAssetWorker(fetcher);
    const response = await worker.fetch(upload('lesson.pdf', 'application/pdf'), env);
    expect(response.status).toBe(201);
    expect(env.ASSETS.put).toHaveBeenCalledOnce();
    expect(env.PROCESSING_QUEUE.send).toHaveBeenCalledWith({ assetId: expect.any(String), kind: 'file_validation' });
    expect(String(fetcher.mock.calls[1]?.[0])).toContain('/rest/v1/rpc/create_uploaded_asset');
    expect(await response.json()).toMatchObject({ asset: { id: 'asset-1', processingStatus: 'queued' } });
  });

  it('does not report success when the durable processing trigger cannot be written', async () => {
    const fetcher = vi.fn()
      .mockResolvedValueOnce(new Response(JSON.stringify([{ role: 'teacher' }]), { status: 200 }))
      .mockResolvedValueOnce(new Response(JSON.stringify({ id: 'asset-1', original_filename: 'lesson.pdf', content_type: 'application/pdf', byte_size: 6, processing_status: 'queued' }), { status: 200 }));
    const failedQueue = { send: vi.fn().mockRejectedValue(new Error('unavailable')) } as unknown as Queue<{ assetId: string; kind: 'file_validation' }>;
    const worker = createAssetWorker(fetcher);
    const response = await worker.fetch(upload('lesson.pdf', 'application/pdf'), { ...env, PROCESSING_QUEUE: failedQueue });
    expect(response.status).toBe(503);
    expect(await response.json()).toMatchObject({ error: 'processing_enqueue_failed' });
  });

  it('removes the private object when metadata creation fails', async () => {
    const fetcher = vi.fn()
      .mockResolvedValueOnce(new Response(JSON.stringify([{ role: 'teacher' }]), { status: 200 }))
      .mockResolvedValueOnce(new Response('denied', { status: 403 }));
    const worker = createAssetWorker(fetcher);
    const response = await worker.fetch(upload('lesson.pdf', 'application/pdf'), env);
    expect(response.status).toBe(502);
    expect(env.ASSETS.delete).toHaveBeenCalledOnce();
  });

  it('does not return an original asset before processing completes', async () => {
    const fetcher = vi.fn().mockResolvedValue(new Response(JSON.stringify([{ r2_key: 'organizations/org/assets/asset', original_filename: 'lesson.pdf', content_type: 'application/pdf', processing_status: 'queued' }]), { status: 200 }));
    const worker = createAssetWorker(fetcher);
    const response = await worker.fetch(new Request('https://assets.example.test/v1/assets/00000000-0000-4000-8000-000000000002', { headers: { authorization: 'Bearer firebase-token' } }), env);
    expect(response.status).toBe(409);
    expect(await response.json()).toEqual({ error: 'asset_not_ready' });
    expect(env.ASSETS.get).not.toHaveBeenCalled();
  });
});
