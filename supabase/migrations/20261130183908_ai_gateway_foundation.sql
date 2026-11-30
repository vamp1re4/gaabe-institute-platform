-- Central AI gateway records. No browser role can create, claim, or complete
-- jobs directly. Feature-specific APIs will enqueue only authorized jobs.

create type public.ai_job_type as enum (
  'document_analysis', 'worksheet_extraction', 'translation',
  'semantic_marking', 'report_generation'
);
create type public.ai_job_status as enum (
  'queued', 'processing', 'succeeded', 'review_required', 'failed', 'cancelled'
);

create table public.ai_usage_budgets (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  monthly_request_limit integer not null default 100 check (monthly_request_limit between 1 and 100000),
  requests_started_month integer not null default 0 check (requests_started_month >= 0),
  month_started_at timestamptz not null default date_trunc('month', now()),
  updated_at timestamptz not null default now()
);

create table public.ai_jobs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  requested_by_uid text not null references public.profiles(firebase_uid) on delete restrict,
  job_type public.ai_job_type not null,
  status public.ai_job_status not null default 'queued',
  model_alias text not null check (model_alias ~ '^[a-z][a-z0-9_-]{1,63}$'),
  prompt_version text not null check (prompt_version ~ '^[a-z0-9._-]{1,80}$'),
  trusted_context jsonb not null default '{}'::jsonb check (jsonb_typeof(trusted_context) = 'object'),
  untrusted_input jsonb not null default '{}'::jsonb check (jsonb_typeof(untrusted_input) = 'object'),
  result jsonb,
  error_code text check (error_code is null or char_length(error_code) <= 80),
  error_detail text check (error_detail is null or char_length(error_detail) <= 2000),
  attempt_count smallint not null default 0 check (attempt_count between 0 and 3),
  available_at timestamptz not null default now(),
  locked_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.ai_usage_records (
  id bigint generated always as identity primary key,
  job_id uuid not null unique references public.ai_jobs(id) on delete cascade,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  model_name text not null check (char_length(model_name) between 1 and 160),
  input_tokens integer check (input_tokens is null or input_tokens >= 0),
  output_tokens integer check (output_tokens is null or output_tokens >= 0),
  total_tokens integer check (total_tokens is null or total_tokens >= 0),
  recorded_at timestamptz not null default now()
);

create index ai_jobs_worker_claim_idx on public.ai_jobs (status, available_at, created_at);
create index ai_jobs_requester_idx on public.ai_jobs (requested_by_uid, created_at desc);
create index ai_usage_records_organization_idx on public.ai_usage_records (organization_id, recorded_at desc);

create trigger ai_usage_budgets_set_updated_at before update on public.ai_usage_budgets
  for each row execute function public.set_updated_at();
create trigger ai_jobs_set_updated_at before update on public.ai_jobs
  for each row execute function public.set_updated_at();

alter table public.ai_usage_budgets enable row level security;
alter table public.ai_jobs enable row level security;
alter table public.ai_usage_records enable row level security;

create policy "Firebase identities are limited to Gaabe" on public.ai_usage_budgets
  as restrictive to anon, authenticated
  using ((select public.is_gaabe_firebase_jwt())) with check ((select public.is_gaabe_firebase_jwt()));
create policy "Firebase identities are limited to Gaabe" on public.ai_jobs
  as restrictive to anon, authenticated
  using ((select public.is_gaabe_firebase_jwt())) with check ((select public.is_gaabe_firebase_jwt()));
create policy "Firebase identities are limited to Gaabe" on public.ai_usage_records
  as restrictive to anon, authenticated
  using ((select public.is_gaabe_firebase_jwt())) with check ((select public.is_gaabe_firebase_jwt()));

create policy "Staff read their organization AI jobs" on public.ai_jobs for select to authenticated
  using (exists (
    select 1 from public.organization_members member
    where member.organization_id = ai_jobs.organization_id
      and member.firebase_uid = public.current_firebase_uid()
      and member.role in ('owner', 'admin', 'teacher')
  ));
create policy "Owners read their organization AI usage" on public.ai_usage_records for select to authenticated
  using (private.is_owner_for_organization(organization_id));
create policy "Owners read AI budget" on public.ai_usage_budgets for select to authenticated
  using (private.is_owner_for_organization(organization_id));

grant select on public.ai_jobs, public.ai_usage_records, public.ai_usage_budgets to authenticated;

create function public.claim_ai_job(p_job_id uuid)
returns table (
  job_id uuid, organization_id uuid, job_type public.ai_job_type, model_alias text,
  prompt_version text, trusted_context jsonb, untrusted_input jsonb, attempt_count smallint
)
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare budget public.ai_usage_budgets;
begin
  select * into budget from public.ai_usage_budgets
  where organization_id = (select organization_id from public.ai_jobs where id = p_job_id)
  for update;
  if not found then
    insert into public.ai_usage_budgets (organization_id)
    select organization_id from public.ai_jobs where id = p_job_id
    on conflict (organization_id) do nothing;
    select * into budget from public.ai_usage_budgets
    where organization_id = (select organization_id from public.ai_jobs where id = p_job_id) for update;
  end if;
  if budget.month_started_at < date_trunc('month', now()) then
    update public.ai_usage_budgets set month_started_at = date_trunc('month', now()), requests_started_month = 0
    where organization_id = budget.organization_id returning * into budget;
  end if;
  if budget.requests_started_month >= budget.monthly_request_limit then raise exception 'AI monthly request budget exceeded'; end if;

  return query
  with candidate as (
    select id from public.ai_jobs
    where id = p_job_id and status = 'queued' and available_at <= now()
    for update skip locked
  ), claimed as (
    update public.ai_jobs job set status = 'processing', locked_at = now(), attempt_count = attempt_count + 1
    from candidate where job.id = candidate.id
    returning job.*
  )
  select id, organization_id, job_type, model_alias, prompt_version, trusted_context, untrusted_input, attempt_count
  from claimed;
  if found then
    update public.ai_usage_budgets set requests_started_month = requests_started_month + 1
    where organization_id = budget.organization_id;
  end if;
end;
$$;

create function public.complete_ai_job(
  p_job_id uuid, p_outcome text, p_result jsonb default null,
  p_model_name text default null, p_input_tokens integer default null,
  p_output_tokens integer default null, p_error_code text default null, p_error_detail text default null
) returns void
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare job public.ai_jobs;
begin
  if p_outcome not in ('succeeded', 'review_required', 'failed', 'retryable_failure') then raise exception 'Invalid AI job outcome'; end if;
  select * into job from public.ai_jobs where id = p_job_id for update;
  if not found or job.status <> 'processing' then raise exception 'AI job is not processing'; end if;
  if p_outcome in ('succeeded', 'review_required') then
    if p_result is null or jsonb_typeof(p_result) <> 'object' or p_model_name is null then raise exception 'Missing validated AI result'; end if;
    update public.ai_jobs set status = p_outcome::public.ai_job_status, result = p_result, locked_at = null,
      completed_at = now(), error_code = null, error_detail = null where id = job.id;
    insert into public.ai_usage_records (job_id, organization_id, model_name, input_tokens, output_tokens, total_tokens)
    values (job.id, job.organization_id, p_model_name, p_input_tokens, p_output_tokens, coalesce(p_input_tokens, 0) + coalesce(p_output_tokens, 0));
  elsif p_outcome = 'retryable_failure' and job.attempt_count < 3 then
    update public.ai_jobs set status = 'queued', locked_at = null, available_at = now() + interval '5 minutes',
      error_code = left(coalesce(p_error_code, 'provider_temporary_failure'), 80),
      error_detail = left(coalesce(p_error_detail, 'Temporary AI provider failure'), 2000) where id = job.id;
  else
    update public.ai_jobs set status = 'failed', locked_at = null, completed_at = now(),
      error_code = left(coalesce(p_error_code, 'ai_job_failed'), 80),
      error_detail = left(coalesce(p_error_detail, 'AI job failed'), 2000) where id = job.id;
  end if;
end;
$$;

revoke all on function public.claim_ai_job(uuid) from public;
revoke all on function public.complete_ai_job(uuid, text, jsonb, text, integer, integer, text, text) from public;
grant execute on function public.claim_ai_job(uuid) to service_role;
grant execute on function public.complete_ai_job(uuid, text, jsonb, text, integer, integer, text, text) to service_role;
