-- Preserve a teacher's decision if a job is delivered more than once.
create or replace function public.record_semantic_marking_result(p_job_id uuid)
returns public.marking_results language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare job public.ai_jobs; result public.marking_results; context jsonb; max_marks numeric(8,2); marks numeric(8,2);
begin
  select * into job from public.ai_jobs where id = p_job_id for update;
  if not found or job.job_type <> 'semantic_marking' or job.status not in ('succeeded', 'review_required') then raise exception 'Completed semantic marking job not found'; end if;
  context := job.trusted_context;
  select coalesce(sum((item->>'maximum_marks')::numeric), 0) into max_marks from jsonb_array_elements(context->'criteria') item;
  marks := (job.result->>'awarded_marks')::numeric;
  if marks is null or marks < 0 or marks > max_marks then raise exception 'Invalid awarded marks'; end if;
  insert into public.marking_results (attempt_id, worksheet_version_question_id, marking_scheme_version_id, status, maximum_marks, awarded_marks, student_feedback, model_name, prompt_version)
  values ((context->>'attempt_id')::uuid, (context->>'worksheet_version_question_id')::uuid, (context->>'marking_scheme_version_id')::uuid, 'ai_review_required', max_marks, marks, job.result->>'feedback', (select model_name from public.ai_usage_records where job_id = job.id), job.prompt_version)
  on conflict (attempt_id, worksheet_version_question_id) do nothing returning * into result;
  if result.id is null then select * into result from public.marking_results where attempt_id = (context->>'attempt_id')::uuid and worksheet_version_question_id = (context->>'worksheet_version_question_id')::uuid; end if;
  return result;
end;
$$;
revoke execute on function public.record_semantic_marking_result(uuid) from public, anon, authenticated;
grant execute on function public.record_semantic_marking_result(uuid) to service_role;
