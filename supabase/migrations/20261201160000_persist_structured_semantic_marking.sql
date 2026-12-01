create or replace function public.record_semantic_marking_result(p_job_id uuid)
returns public.marking_results language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare job public.ai_jobs; result public.marking_results; context jsonb; max_marks numeric(8,2); marks numeric(8,2); ai_confidence numeric(4,3);
begin
  select * into job from public.ai_jobs where id=p_job_id for update;
  if not found or job.job_type <> 'semantic_marking' or job.status not in ('succeeded','review_required') then raise exception 'Completed semantic marking job not found'; end if;
  context := job.trusted_context;
  select coalesce(sum((item->>'maximum_marks')::numeric),0) into max_marks from jsonb_array_elements(context->'criteria') item;
  marks := (job.result->>'awarded_marks')::numeric;
  ai_confidence := (job.result->>'confidence')::numeric;
  if marks is null or marks<0 or marks>max_marks or ai_confidence is null or ai_confidence<0 or ai_confidence>1 or jsonb_typeof(job.result->'matched_criteria') <> 'array' or jsonb_typeof(job.result->'missing_criteria') <> 'array' then raise exception 'Invalid structured marking result'; end if;
  insert into public.marking_results(attempt_id,worksheet_version_question_id,marking_scheme_version_id,status,maximum_marks,awarded_marks,matched_criteria,missing_criteria,student_feedback,teacher_justification,confidence,model_name,prompt_version)
  values((context->>'attempt_id')::uuid,(context->>'worksheet_version_question_id')::uuid,(context->>'marking_scheme_version_id')::uuid,'ai_review_required',max_marks,marks,job.result->'matched_criteria',job.result->'missing_criteria',left(job.result->>'feedback',4000),left(job.result->>'review_reason',8000),ai_confidence,(select model_name from public.ai_usage_records where job_id=job.id),job.prompt_version)
  on conflict(attempt_id,worksheet_version_question_id) do nothing returning * into result;
  if result.id is null then select * into result from public.marking_results where attempt_id=(context->>'attempt_id')::uuid and worksheet_version_question_id=(context->>'worksheet_version_question_id')::uuid; end if;
  return result;
end;
$$;
revoke execute on function public.record_semantic_marking_result(uuid) from public, anon, authenticated;
grant execute on function public.record_semantic_marking_result(uuid) to service_role;
