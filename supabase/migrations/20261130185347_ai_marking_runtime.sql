-- Authorized AI enqueue and semantic-mark recording. The caller supplies no
-- rubric or marks: both are assembled from teacher-approved server records.

create function public.enqueue_semantic_marking_job(
  p_attempt_id uuid, p_worksheet_version_question_id uuid, p_marking_scheme_version_id uuid
) returns uuid
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare job_id uuid := gen_random_uuid();
declare scheme public.marking_scheme_versions;
declare answer jsonb;
declare organization_id uuid;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  select * into scheme from public.marking_scheme_versions where id = p_marking_scheme_version_id and status = 'approved';
  if not found then raise exception 'Approved marking scheme not found'; end if;
  select course.organization_id into organization_id from public.worksheet_versions version join public.worksheets worksheet on worksheet.id = version.worksheet_id join public.lessons lesson on lesson.id = worksheet.lesson_id join public.course_modules module on module.id = lesson.module_id join public.courses course on course.id = module.course_id where version.id = scheme.worksheet_version_id;
  if not private.is_staff_for_organization(organization_id) then raise exception 'Forbidden'; end if;
  select response into answer from public.worksheet_attempt_answers where attempt_id = p_attempt_id and worksheet_version_question_id = p_worksheet_version_question_id;
  if not found then raise exception 'Student answer not found'; end if;
  if not exists (select 1 from public.marking_criteria where marking_scheme_version_id = scheme.id and worksheet_version_question_id = p_worksheet_version_question_id) then raise exception 'Question is not in marking scheme'; end if;
  insert into public.ai_jobs (id, organization_id, requested_by_uid, job_type, model_alias, prompt_version, trusted_context, untrusted_input)
  values (job_id, organization_id, public.current_firebase_uid(), 'semantic_marking', 'semantic_marking', 'marking.v1',
    jsonb_build_object('marking_scheme_version_id', scheme.id, 'attempt_id', p_attempt_id, 'worksheet_version_question_id', p_worksheet_version_question_id, 'criteria', (select coalesce(jsonb_agg(jsonb_build_object('maximum_marks', maximum_marks, 'criterion', criterion, 'accepted_alternatives', accepted_alternatives)), '[]'::jsonb) from public.marking_criteria where marking_scheme_version_id = scheme.id and worksheet_version_question_id = p_worksheet_version_question_id)),
    jsonb_build_object('student_answer', answer));
  return job_id;
end;
$$;

create function public.record_semantic_marking_result(p_job_id uuid)
returns public.marking_results
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare job public.ai_jobs; declare result public.marking_results; declare context jsonb; declare max_marks numeric(8,2); declare marks numeric(8,2);
begin
  select * into job from public.ai_jobs where id = p_job_id for update;
  if not found or job.job_type <> 'semantic_marking' or job.status not in ('succeeded', 'review_required') then raise exception 'Completed semantic marking job not found'; end if;
  context := job.trusted_context; max_marks := coalesce((select sum((item->>'maximum_marks')::numeric) from jsonb_array_elements(context->'criteria') item), 0); marks := (job.result->>'awarded_marks')::numeric;
  if marks < 0 or marks > max_marks then raise exception 'Invalid awarded marks'; end if;
  insert into public.marking_results (attempt_id, worksheet_version_question_id, marking_scheme_version_id, status, maximum_marks, awarded_marks, student_feedback, teacher_justification, confidence, model_name, prompt_version)
  values ((context->>'attempt_id')::uuid, (context->>'worksheet_version_question_id')::uuid, (context->>'marking_scheme_version_id')::uuid, case when job.status = 'review_required' then 'ai_review_required' else 'marked' end, max_marks, marks, job.result->>'feedback', null, null, null, job.prompt_version)
  on conflict (attempt_id, worksheet_version_question_id) do update set status = excluded.status, awarded_marks = excluded.awarded_marks, student_feedback = excluded.student_feedback, updated_at = now()
  returning * into result;
  return result;
end;
$$;

create function public.publish_marking_result(p_marking_result_id uuid)
returns public.marking_results
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare result public.marking_results;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  select * into result from public.marking_results where id = p_marking_result_id for update;
  if not found or not exists (select 1 from public.marking_scheme_versions scheme join public.worksheet_versions version on version.id = scheme.worksheet_version_id join public.worksheets worksheet on worksheet.id = version.worksheet_id where scheme.id = result.marking_scheme_version_id and private.is_staff_for_lesson(worksheet.lesson_id)) then raise exception 'Forbidden'; end if;
  if result.status not in ('marked', 'teacher_overridden') then raise exception 'Result requires teacher review'; end if;
  update public.marking_results set status = 'published', published_at = now() where id = result.id returning * into result;
  return result;
end;
$$;

revoke all on function public.enqueue_semantic_marking_job(uuid, uuid, uuid) from public;
revoke all on function public.record_semantic_marking_result(uuid) from public;
revoke all on function public.publish_marking_result(uuid) from public;
grant execute on function public.enqueue_semantic_marking_job(uuid, uuid, uuid) to authenticated;
grant execute on function public.record_semantic_marking_result(uuid) to service_role;
grant execute on function public.publish_marking_result(uuid) to authenticated;
