-- Secure content ingestion foundation.
--
-- Uploading an original is deliberately not publication. Originals remain
-- private in R2 while a separate processor validates and derives safe views.

create type public.asset_processing_status as enum (
  'queued',
  'validating',
  'quarantined',
  'processing',
  'ready',
  'failed',
  'archived'
);

create type public.asset_processing_job_type as enum (
  'file_validation',
  'document_extract',
  'preview_render',
  'ocr'
);

create type public.asset_processing_job_status as enum (
  'queued',
  'processing',
  'succeeded',
  'failed',
  'cancelled'
);

alter table public.assets
  add column processing_status public.asset_processing_status not null default 'queued',
  add column processing_error text check (processing_error is null or char_length(processing_error) <= 2000),
  add column processed_at timestamptz,
  add column archived_at timestamptz;

create index assets_organization_processing_idx
  on public.assets (organization_id, processing_status, created_at desc);

create table public.asset_processing_jobs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  asset_id uuid not null references public.assets(id) on delete cascade,
  job_type public.asset_processing_job_type not null,
  status public.asset_processing_job_status not null default 'queued',
  attempt_count smallint not null default 0 check (attempt_count between 0 and 20),
  requested_by_uid text not null references public.profiles(firebase_uid) on delete restrict,
  available_at timestamptz not null default now(),
  locked_at timestamptz,
  completed_at timestamptz,
  error_code text check (error_code is null or char_length(error_code) <= 80),
  error_detail text check (error_detail is null or char_length(error_detail) <= 2000),
  input jsonb not null default '{}'::jsonb check (jsonb_typeof(input) = 'object'),
  result jsonb not null default '{}'::jsonb check (jsonb_typeof(result) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (asset_id, job_type)
);

create index asset_processing_jobs_dispatch_idx
  on public.asset_processing_jobs (status, available_at, created_at)
  where status = 'queued';
create index asset_processing_jobs_asset_idx
  on public.asset_processing_jobs (asset_id, created_at desc);

create table public.asset_derivatives (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  asset_id uuid not null references public.assets(id) on delete cascade,
  processing_job_id uuid references public.asset_processing_jobs(id) on delete set null,
  derivative_type text not null check (derivative_type in ('thumbnail', 'page_image', 'text_extract', 'sanitized_svg', 'audio_transcript', 'video_poster')),
  r2_key text not null unique check (r2_key !~ '^/' and char_length(r2_key) between 1 and 1024),
  content_type text not null check (char_length(content_type) between 1 and 255),
  byte_size bigint not null check (byte_size > 0 and byte_size <= 1073741824),
  page_number integer check (page_number is null or page_number > 0),
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata) = 'object'),
  created_at timestamptz not null default now(),
  unique nulls not distinct (asset_id, derivative_type, page_number)
);

create index asset_derivatives_asset_idx on public.asset_derivatives (asset_id, derivative_type, page_number);

create table public.content_asset_links (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  asset_id uuid not null unique references public.assets(id) on delete restrict,
  course_id uuid references public.courses(id) on delete cascade,
  lesson_id uuid references public.lessons(id) on delete cascade,
  display_name text check (display_name is null or char_length(display_name) between 1 and 240),
  position integer not null default 1 check (position > 0),
  created_at timestamptz not null default now(),
  check (num_nonnulls(course_id, lesson_id) = 1)
);

create index content_asset_links_course_idx on public.content_asset_links (course_id, position) where course_id is not null;
create index content_asset_links_lesson_idx on public.content_asset_links (lesson_id, position) where lesson_id is not null;

create trigger asset_processing_jobs_set_updated_at
  before update on public.asset_processing_jobs
  for each row execute function public.set_updated_at();

alter table public.asset_processing_jobs enable row level security;
alter table public.asset_derivatives enable row level security;
alter table public.content_asset_links enable row level security;

create policy "Firebase identities are limited to Gaabe" on public.asset_processing_jobs
  as restrictive to anon, authenticated
  using ((select public.is_gaabe_firebase_jwt()))
  with check ((select public.is_gaabe_firebase_jwt()));

create policy "Firebase identities are limited to Gaabe" on public.asset_derivatives
  as restrictive to anon, authenticated
  using ((select public.is_gaabe_firebase_jwt()))
  with check ((select public.is_gaabe_firebase_jwt()));

create policy "Firebase identities are limited to Gaabe" on public.content_asset_links
  as restrictive to anon, authenticated
  using ((select public.is_gaabe_firebase_jwt()))
  with check ((select public.is_gaabe_firebase_jwt()));

create policy "Staff read organization processing jobs" on public.asset_processing_jobs
  for select to anon, authenticated
  using (private.is_staff_for_organization(organization_id));

create policy "Staff read organization derivatives" on public.asset_derivatives
  for select to anon, authenticated
  using (private.is_staff_for_organization(organization_id));

create policy "Staff read organization content links" on public.content_asset_links
  for select to anon, authenticated
  using (private.is_staff_for_organization(organization_id));

-- The upload Worker calls this function after R2 has accepted the object. It
-- writes metadata, its validation job and audit event in one transaction.
-- Processors use the service role and are the only actors allowed to update
-- processing state or create derivatives.
create function public.create_uploaded_asset(
  p_asset_id uuid,
  p_organization_id uuid,
  p_r2_key text,
  p_original_filename text,
  p_content_type text,
  p_byte_size bigint,
  p_course_id uuid default null
) returns public.assets
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  inserted_asset public.assets;
begin
  if not public.is_gaabe_firebase_jwt()
     or not private.is_staff_for_organization(p_organization_id) then
    raise exception 'Not authorized to upload organization content';
  end if;

  if p_asset_id is null
     or p_r2_key <> ('organizations/' || p_organization_id::text || '/assets/' || p_asset_id::text)
     or p_original_filename is null or char_length(p_original_filename) not between 1 and 255
     or p_content_type is null or char_length(p_content_type) not between 1 and 255
     or p_byte_size is null or p_byte_size not between 1 and 26214400 then
    raise exception 'Invalid uploaded asset metadata';
  end if;

  if p_course_id is not null and not exists (
    select 1 from public.courses
    where id = p_course_id and organization_id = p_organization_id
  ) then
    raise exception 'Course is not in the organization';
  end if;

  insert into public.assets (
    id, organization_id, owner_uid, r2_key, original_filename,
    content_type, byte_size, visibility, processing_status
  ) values (
    p_asset_id, p_organization_id, public.current_firebase_uid(), p_r2_key,
    p_original_filename, p_content_type, p_byte_size, 'private', 'queued'
  ) returning * into inserted_asset;

  insert into public.asset_processing_jobs (
    organization_id, asset_id, job_type, requested_by_uid, input
  ) values (
    p_organization_id, p_asset_id, 'file_validation', public.current_firebase_uid(),
    jsonb_build_object('source', 'asset-worker')
  );

  if p_course_id is not null then
    insert into public.content_asset_links (organization_id, asset_id, course_id, display_name)
    values (p_organization_id, p_asset_id, p_course_id, p_original_filename);
  end if;

  insert into public.audit_events (actor_uid, action, entity_type, entity_id, metadata)
  values (
    public.current_firebase_uid(), 'asset.uploaded', 'asset', p_asset_id::text,
    jsonb_build_object('organization_id', p_organization_id, 'content_type', p_content_type, 'byte_size', p_byte_size)
  );

  return inserted_asset;
end;
$$;

revoke all on function public.create_uploaded_asset(uuid, uuid, text, text, text, bigint, uuid) from public;
grant execute on function public.create_uploaded_asset(uuid, uuid, text, text, text, bigint, uuid) to anon, authenticated;

-- All client writes now use the validated transactional entrypoint above.
revoke insert on public.assets from anon, authenticated;
grant select on public.asset_processing_jobs, public.asset_derivatives to anon, authenticated;
grant select on public.content_asset_links to anon, authenticated;

-- Do not publish a course whose linked originals are still unvalidated. This
-- deliberately permits courses without attachments; a teacher may publish a
-- text-only lesson. Derived previews are added only by the processing service.
create or replace function public.approve_course_review(p_course_id uuid, p_review_note text default '')
returns void language plpgsql security invoker set search_path = public, private
as $$
begin
  if not private.is_owner_for_organization((select organization_id from public.courses where id = p_course_id)) then
    raise exception 'Only an organization owner can approve course content';
  end if;
  if exists (
    select 1
    from public.content_asset_links link
    join public.assets asset on asset.id = link.asset_id
    where link.course_id = p_course_id
      and asset.processing_status <> 'ready'
  ) then
    raise exception 'Course has material that is not ready for publication';
  end if;
  update public.course_review_requests
  set status = 'approved', review_note = left(coalesce(p_review_note, ''), 4000), reviewed_by_uid = public.current_firebase_uid(), reviewed_at = now()
  where course_id = p_course_id and status = 'pending';
  if not found then raise exception 'No pending review request exists for this course'; end if;
  update public.courses set status = 'published', published_at = now() where id = p_course_id;
end;
$$;
