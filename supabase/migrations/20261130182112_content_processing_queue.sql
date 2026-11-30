-- Queue consumer entrypoints. These functions are intentionally unavailable to
-- browser roles; only the content-processing Worker receives the service-role
-- secret when this migration is reviewed and deployed.

create function public.claim_asset_processing_job(p_asset_id uuid)
returns table (
  job_id uuid,
  asset_id uuid,
  organization_id uuid,
  r2_key text,
  original_filename text,
  content_type text,
  byte_size bigint,
  attempt_count smallint
)
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  return query
  with candidate as (
    select job.id
    from public.asset_processing_jobs job
    where job.asset_id = p_asset_id
      and job.job_type = 'file_validation'
      and job.status = 'queued'
      and job.available_at <= now()
    order by job.created_at
    for update skip locked
    limit 1
  ), claimed_job as (
    update public.asset_processing_jobs job
    set status = 'processing', locked_at = now(), attempt_count = job.attempt_count + 1
    from candidate
    where job.id = candidate.id
    returning job.id, job.asset_id, job.organization_id, job.attempt_count
  )
  select job.id, asset.id, job.organization_id, asset.r2_key, asset.original_filename,
         asset.content_type, asset.byte_size, job.attempt_count
  from claimed_job job
  join public.assets asset on asset.id = job.asset_id;
end;
$$;

create function public.complete_asset_validation(
  p_job_id uuid,
  p_outcome text,
  p_error_code text default null,
  p_error_detail text default null,
  p_result jsonb default '{}'::jsonb
) returns void
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare job public.asset_processing_jobs;
begin
  if p_outcome not in ('accepted', 'quarantined', 'retryable_failure') then
    raise exception 'Invalid asset validation outcome';
  end if;
  select * into job from public.asset_processing_jobs where id = p_job_id for update;
  if not found or job.job_type <> 'file_validation' or job.status <> 'processing' then
    raise exception 'Asset validation job is not claimable';
  end if;

  if p_outcome = 'accepted' then
    update public.asset_processing_jobs
    set status = 'succeeded', completed_at = now(), locked_at = null, result = p_result,
        error_code = null, error_detail = null
    where id = p_job_id;
    update public.assets
    set processing_status = 'processing', processing_error = null
    where id = job.asset_id;
  elsif p_outcome = 'quarantined' then
    update public.asset_processing_jobs
    set status = 'failed', completed_at = now(), locked_at = null,
        error_code = left(coalesce(p_error_code, 'validation_failed'), 80),
        error_detail = left(coalesce(p_error_detail, 'File validation failed'), 2000), result = p_result
    where id = p_job_id;
    update public.assets
    set processing_status = 'quarantined',
        processing_error = left(coalesce(p_error_detail, 'File validation failed'), 2000)
    where id = job.asset_id;
  else
    update public.asset_processing_jobs
    set status = 'queued', locked_at = null,
        error_code = left(coalesce(p_error_code, 'temporary_failure'), 80),
        error_detail = left(coalesce(p_error_detail, 'Temporary validation failure'), 2000),
        available_at = now() + interval '5 minutes'
    where id = p_job_id;
  end if;
end;
$$;

revoke all on function public.claim_asset_processing_job(uuid) from public;
revoke all on function public.complete_asset_validation(uuid, text, text, text, jsonb) from public;
grant execute on function public.claim_asset_processing_job(uuid) to service_role;
grant execute on function public.complete_asset_validation(uuid, text, text, text, jsonb) to service_role;
