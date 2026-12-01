-- Complete the durable workflow behind batch marking, calibration, moderation,
-- and learner-safe published results. All mutations validate the Firebase JWT
-- and organization ownership inside SECURITY DEFINER functions.

alter table public.marking_scheme_versions
  add column if not exists marking_language text not null default 'auto'
    check (marking_language in ('auto', 'en', 'dv', 'mixed')),
  add column if not exists marking_options jsonb not null default '{}'::jsonb
    check (jsonb_typeof(marking_options) = 'object');

create table if not exists public.ai_marking_batch_items (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.ai_marking_batches(id) on delete cascade,
  attempt_id uuid not null references public.worksheet_attempts(id) on delete restrict,
  worksheet_version_question_id uuid not null references public.worksheet_version_questions(id) on delete restrict,
  ai_job_id uuid unique references public.ai_jobs(id) on delete set null,
  status text not null default 'queued' check (status in ('queued','processing','completed','failed','cancelled')),
  error_code text check (error_code is null or char_length(error_code) <= 80),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (batch_id, attempt_id, worksheet_version_question_id)
);
create index if not exists ai_marking_batch_items_batch_status_idx on public.ai_marking_batch_items(batch_id, status);
create index if not exists ai_marking_batch_items_job_idx on public.ai_marking_batch_items(ai_job_id) where ai_job_id is not null;
alter table public.ai_marking_batch_items enable row level security;
create policy "Staff read AI batch items" on public.ai_marking_batch_items for select to authenticated using (
  exists (
    select 1 from public.ai_marking_batches b
    join public.marking_scheme_versions s on s.id = b.marking_scheme_version_id
    join public.worksheet_versions v on v.id = s.worksheet_version_id
    join public.worksheets w on w.id = v.worksheet_id
    where b.id = batch_id and private.is_staff_for_lesson(w.lesson_id)
  )
);
grant select on public.ai_marking_batch_items to authenticated;

create or replace function public.enqueue_semantic_marking_job(
  p_attempt_id uuid, p_worksheet_version_question_id uuid, p_marking_scheme_version_id uuid
) returns uuid
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare job_id uuid := gen_random_uuid(); scheme public.marking_scheme_versions;
declare answer jsonb; organization_id uuid; attempt public.worksheet_attempts;
declare criteria jsonb; language_hint text;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  select * into scheme from public.marking_scheme_versions where id = p_marking_scheme_version_id and status = 'approved';
  if not found then raise exception 'Approved marking scheme not found'; end if;
  select a.* into attempt from public.worksheet_attempts a where a.id = p_attempt_id;
  if not found or attempt.submitted_at is null or attempt.worksheet_version_id is distinct from scheme.worksheet_version_id then raise exception 'Submitted attempt does not match marking scheme'; end if;
  select c.organization_id into organization_id from public.worksheet_versions v join public.worksheets w on w.id=v.worksheet_id join public.lessons l on l.id=w.lesson_id join public.course_modules m on m.id=l.module_id join public.courses c on c.id=m.course_id where v.id=scheme.worksheet_version_id;
  if not private.is_staff_for_organization(organization_id) then raise exception 'Forbidden'; end if;
  if not exists (select 1 from public.worksheet_version_questions q where q.id=p_worksheet_version_question_id and q.worksheet_version_id=scheme.worksheet_version_id) then raise exception 'Question does not belong to marking scheme version'; end if;
  select response into answer from public.worksheet_attempt_answers where attempt_id=p_attempt_id and worksheet_version_question_id=p_worksheet_version_question_id;
  if not found then raise exception 'Student answer not found'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('maximum_marks', maximum_marks, 'criterion', criterion, 'accepted_alternatives', accepted_alternatives, 'deterministic_answer', deterministic_answer) order by position), '[]'::jsonb) into criteria from public.marking_criteria where marking_scheme_version_id=scheme.id and worksheet_version_question_id=p_worksheet_version_question_id;
  if jsonb_array_length(criteria)=0 then raise exception 'Question is not in approved marking scheme'; end if;
  -- Auto deliberately tells the model that either Dhivehi or English may occur;
  -- script detection is unreliable for mixed Arabic/Thaana/numerical answers.
  language_hint := coalesce(nullif(scheme.marking_language, 'auto'), 'mixed');
  insert into public.ai_jobs (id, organization_id, requested_by_uid, job_type, model_alias, prompt_version, trusted_context, untrusted_input)
  values (job_id, organization_id, public.current_firebase_uid(), 'semantic_marking', 'semantic_marking', 'marking.v2',
    jsonb_build_object('marking_scheme_version_id', scheme.id, 'attempt_id', p_attempt_id, 'worksheet_version_question_id', p_worksheet_version_question_id, 'criteria', criteria, 'strictness', scheme.strictness, 'marking_language', language_hint, 'marking_options', scheme.marking_options, 'teacher_instructions', scheme.teacher_instructions),
    jsonb_build_object('student_answer', answer));
  return job_id;
end;
$$;

create or replace function public.create_ai_marking_batch(p_marking_scheme_version_id uuid, p_attempt_ids uuid[])
returns jsonb language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare batch_id uuid := gen_random_uuid(); scheme public.marking_scheme_versions; organization_id uuid;
declare item record; item_id uuid; job_id uuid; jobs jsonb := '[]'::jsonb; total integer := 0;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  if coalesce(array_length(p_attempt_ids,1),0) = 0 or array_length(p_attempt_ids,1) > 100 then raise exception 'Select between 1 and 100 submitted attempts'; end if;
  select * into scheme from public.marking_scheme_versions where id=p_marking_scheme_version_id and status='approved';
  if not found then raise exception 'Approved marking scheme not found'; end if;
  select c.organization_id into organization_id from public.worksheet_versions v join public.worksheets w on w.id=v.worksheet_id join public.lessons l on l.id=w.lesson_id join public.course_modules m on m.id=l.module_id join public.courses c on c.id=m.course_id where v.id=scheme.worksheet_version_id;
  if not private.is_staff_for_organization(organization_id) then raise exception 'Forbidden'; end if;
  if exists (select 1 from public.worksheet_attempts a where a.id=any(p_attempt_ids) and (a.submitted_at is null or a.worksheet_version_id is distinct from scheme.worksheet_version_id)) then raise exception 'Each selection must be a submitted attempt for this worksheet version'; end if;
  if (select count(*) from public.worksheet_attempts where id=any(p_attempt_ids)) <> cardinality(p_attempt_ids) then raise exception 'One or more attempts were not found'; end if;
  insert into public.ai_marking_batches(id, marking_scheme_version_id, requested_by_uid, status) values(batch_id, scheme.id, public.current_firebase_uid(), 'processing');
  for item in
    select distinct a.id as attempt_id, q.id as question_id
    from public.worksheet_attempts a
    join public.worksheet_attempt_answers ans on ans.attempt_id=a.id
    join public.marking_criteria mc on mc.worksheet_version_question_id=ans.worksheet_version_question_id and mc.marking_scheme_version_id=scheme.id
    join public.worksheet_version_questions q on q.id=ans.worksheet_version_question_id
    where a.id=any(p_attempt_ids)
    order by a.id,q.position
  loop
    insert into public.ai_marking_batch_items(batch_id,attempt_id,worksheet_version_question_id) values(batch_id,item.attempt_id,item.question_id) returning id into item_id;
    job_id := public.enqueue_semantic_marking_job(item.attempt_id,item.question_id,scheme.id);
    update public.ai_jobs set trusted_context = trusted_context || jsonb_build_object('batch_id',batch_id,'batch_item_id',item_id) where id=job_id;
    update public.ai_marking_batch_items set ai_job_id=job_id where id=item_id;
    jobs := jobs || jsonb_build_array(job_id); total := total+1;
  end loop;
  if total=0 then delete from public.ai_marking_batches where id=batch_id; raise exception 'No answer fields matched the approved marking scheme'; end if;
  update public.ai_marking_batches set total_answers=total where id=batch_id;
  insert into public.audit_events(actor_uid,action,entity_type,entity_id,metadata) values(public.current_firebase_uid(),'ai_marking_batch_created','ai_marking_batch',batch_id::text,jsonb_build_object('jobs',total));
  return jsonb_build_object('batch_id',batch_id,'job_ids',jobs,'total_answers',total);
end;
$$;

create or replace function public.sync_ai_marking_batch_item(p_job_id uuid)
returns void language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare job public.ai_jobs; item public.ai_marking_batch_items; complete_count integer; failed_count integer;
begin
  select * into job from public.ai_jobs where id=p_job_id; if not found then raise exception 'AI job not found'; end if;
  select * into item from public.ai_marking_batch_items where ai_job_id=p_job_id for update; if not found then return; end if;
  update public.ai_marking_batch_items set status=case when job.status in ('succeeded','review_required') then 'completed' when job.status='failed' then 'failed' when job.status='processing' then 'processing' else 'queued' end, error_code=case when job.status='failed' then job.error_code else null end where id=item.id;
  select count(*) filter (where status='completed'), count(*) filter (where status='failed') into complete_count,failed_count from public.ai_marking_batch_items where batch_id=item.batch_id;
  update public.ai_marking_batches set completed_answers=complete_count, failed_answers=failed_count, status=case when complete_count+failed_count=total_answers and failed_count>0 then 'failed' when complete_count+failed_count=total_answers then 'completed' else 'processing' end, completed_at=case when complete_count+failed_count=total_answers then now() else null end where id=item.batch_id;
end;
$$;

create or replace function public.add_ai_marking_calibration_sample(p_marking_scheme_version_id uuid, p_attempt_id uuid, p_teacher_score numeric, p_notes text default null)
returns uuid language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare sample_id uuid; maximum numeric;
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 if not exists (select 1 from public.marking_scheme_versions s join public.worksheet_versions v on v.id=s.worksheet_version_id join public.worksheets w on w.id=v.worksheet_id join public.worksheet_attempts a on a.id=p_attempt_id and a.worksheet_version_id=s.worksheet_version_id and a.submitted_at is not null where s.id=p_marking_scheme_version_id and private.is_staff_for_lesson(w.lesson_id)) then raise exception 'Forbidden or mismatched submitted attempt'; end if;
 select coalesce(sum(maximum_marks),0) into maximum from public.marking_criteria where marking_scheme_version_id=p_marking_scheme_version_id;
 if p_teacher_score < 0 or p_teacher_score > maximum then raise exception 'Teacher score is outside approved maximum'; end if;
 insert into public.ai_marking_calibration_samples(marking_scheme_version_id,attempt_id,teacher_score,ai_score,notes,created_by_uid)
 values(p_marking_scheme_version_id,p_attempt_id,p_teacher_score,(select sum(awarded_marks) from public.marking_results where attempt_id=p_attempt_id and marking_scheme_version_id=p_marking_scheme_version_id),left(p_notes,4000),public.current_firebase_uid())
 on conflict(marking_scheme_version_id,attempt_id) do update set teacher_score=excluded.teacher_score,ai_score=excluded.ai_score,notes=excluded.notes
 returning id into sample_id;
 insert into public.audit_events(actor_uid,action,entity_type,entity_id,metadata) values(public.current_firebase_uid(),'ai_calibration_saved','ai_marking_calibration',sample_id::text,jsonb_build_object('marking_scheme_version_id',p_marking_scheme_version_id));
 return sample_id;
end;
$$;

create or replace function public.get_ai_marking_calibration_metrics(p_marking_scheme_version_id uuid)
returns table(sample_count bigint, compared_count bigint, mean_absolute_error numeric, over_mark_count bigint, under_mark_count bigint)
language plpgsql security definer set search_path = public, private, pg_temp
as $$
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 if not exists (select 1 from public.marking_scheme_versions s join public.worksheet_versions v on v.id=s.worksheet_version_id join public.worksheets w on w.id=v.worksheet_id where s.id=p_marking_scheme_version_id and private.is_staff_for_lesson(w.lesson_id)) then raise exception 'Forbidden'; end if;
 return query select count(*),count(*) filter(where ai_score is not null),coalesce(avg(abs(ai_score-teacher_score)) filter(where ai_score is not null),0),count(*) filter(where ai_score>teacher_score),count(*) filter(where ai_score<teacher_score) from public.ai_marking_calibration_samples where marking_scheme_version_id=p_marking_scheme_version_id;
end;
$$;

create or replace function public.get_my_published_marking_results()
returns table(id uuid, attempt_id uuid, question_id uuid, awarded_marks numeric, maximum_marks numeric, feedback text, published_at timestamptz, question_position integer)
language plpgsql security definer set search_path = public, private, pg_temp
as $$
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 return query select r.id,r.attempt_id,r.worksheet_version_question_id,r.awarded_marks,r.maximum_marks,r.student_feedback,r.published_at,q.position
 from public.marking_results r join public.worksheet_attempts a on a.id=r.attempt_id join public.worksheet_version_questions q on q.id=r.worksheet_version_question_id
 where a.learner_uid=public.current_firebase_uid() and r.status='published' order by r.published_at desc,q.position;
end;
$$;

revoke all on function public.enqueue_semantic_marking_job(uuid,uuid,uuid) from public;
revoke all on function public.create_ai_marking_batch(uuid,uuid[]) from public;
revoke all on function public.sync_ai_marking_batch_item(uuid) from public;
revoke all on function public.add_ai_marking_calibration_sample(uuid,uuid,numeric,text) from public;
revoke all on function public.get_ai_marking_calibration_metrics(uuid) from public;
revoke all on function public.get_my_published_marking_results() from public;
grant execute on function public.enqueue_semantic_marking_job(uuid,uuid,uuid) to authenticated;
grant execute on function public.create_ai_marking_batch(uuid,uuid[]) to authenticated;
grant execute on function public.add_ai_marking_calibration_sample(uuid,uuid,numeric,text) to authenticated;
grant execute on function public.get_ai_marking_calibration_metrics(uuid) to authenticated;
grant execute on function public.get_my_published_marking_results() to authenticated;
grant execute on function public.sync_ai_marking_batch_item(uuid) to service_role;
