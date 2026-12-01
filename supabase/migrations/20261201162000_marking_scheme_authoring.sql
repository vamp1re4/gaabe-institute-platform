create or replace function public.create_marking_scheme_draft(
  p_worksheet_version_id uuid, p_marking_language text default 'auto', p_teacher_instructions text default ''
) returns public.marking_scheme_versions
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare scheme public.marking_scheme_versions; next_version integer;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  if p_marking_language not in ('auto','en','dv','mixed') or char_length(p_teacher_instructions)>12000 then raise exception 'Invalid marking scheme settings'; end if;
  if not exists(select 1 from public.worksheet_versions v join public.worksheets w on w.id=v.worksheet_id where v.id=p_worksheet_version_id and private.is_staff_for_lesson(w.lesson_id)) then raise exception 'Forbidden'; end if;
  select coalesce(max(version_number),0)+1 into next_version from public.marking_scheme_versions where worksheet_version_id=p_worksheet_version_id;
  insert into public.marking_scheme_versions(worksheet_version_id,version_number,status,strictness,marking_language,teacher_instructions,created_by_uid)
  values(p_worksheet_version_id,next_version,'draft','lenient',p_marking_language,p_teacher_instructions,public.current_firebase_uid()) returning * into scheme;
  insert into public.audit_events(actor_uid,action,entity_type,entity_id,metadata) values(public.current_firebase_uid(),'marking_scheme_draft_created','marking_scheme_version',scheme.id::text,jsonb_build_object('worksheet_version_id',p_worksheet_version_id));
  return scheme;
end;
$$;

create or replace function public.replace_marking_criteria(p_marking_scheme_version_id uuid, p_criteria jsonb)
returns void language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare scheme public.marking_scheme_versions; item jsonb; question_id uuid; marks numeric; position_value integer; question_maximum numeric;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  if jsonb_typeof(p_criteria) <> 'array' or jsonb_array_length(p_criteria)=0 or jsonb_array_length(p_criteria)>300 then raise exception 'Provide between 1 and 300 criteria'; end if;
  select s.* into scheme from public.marking_scheme_versions s join public.worksheet_versions v on v.id=s.worksheet_version_id join public.worksheets w on w.id=v.worksheet_id where s.id=p_marking_scheme_version_id and private.is_staff_for_lesson(w.lesson_id) for update;
  if not found or scheme.status <> 'draft' then raise exception 'Only staff-owned draft schemes can be edited'; end if;
  create temporary table _new_marking_criteria(question_id uuid,position_value integer,maximum_marks numeric,criterion text,accepted_alternatives jsonb,deterministic_answer jsonb) on commit drop;
  for item in select value from jsonb_array_elements(p_criteria) loop
    question_id := (item->>'question_id')::uuid; position_value := (item->>'position')::integer; marks := (item->>'maximum_marks')::numeric;
    if question_id is null or position_value is null or position_value<1 or marks is null or marks<0 or char_length(coalesce(item->>'criterion','')) not between 1 and 4000 or jsonb_typeof(coalesce(item->'accepted_alternatives','[]'::jsonb)) <> 'array' then raise exception 'Invalid marking criterion'; end if;
    select maximum_marks into question_maximum from public.worksheet_version_questions where id=question_id and worksheet_version_id=scheme.worksheet_version_id;
    if question_maximum is null or marks>question_maximum then raise exception 'Criterion exceeds question maximum or belongs to another worksheet version'; end if;
    insert into _new_marking_criteria values(question_id,position_value,marks,item->>'criterion',coalesce(item->'accepted_alternatives','[]'::jsonb),item->'deterministic_answer');
  end loop;
  if exists(select 1 from _new_marking_criteria group by question_id having sum(maximum_marks) > (select q.maximum_marks from public.worksheet_version_questions q where q.id=_new_marking_criteria.question_id)) then raise exception 'Criteria total exceeds question maximum'; end if;
  delete from public.marking_criteria where marking_scheme_version_id=scheme.id;
  insert into public.marking_criteria(marking_scheme_version_id,worksheet_version_question_id,position,maximum_marks,criterion,accepted_alternatives,deterministic_answer)
  select scheme.id,question_id,position_value,maximum_marks,criterion,accepted_alternatives,deterministic_answer from _new_marking_criteria;
  insert into public.audit_events(actor_uid,action,entity_type,entity_id,metadata) values(public.current_firebase_uid(),'marking_criteria_replaced','marking_scheme_version',scheme.id::text,jsonb_build_object('count',jsonb_array_length(p_criteria)));
end;
$$;

create or replace function public.approve_marking_scheme(p_marking_scheme_version_id uuid)
returns public.marking_scheme_versions language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare scheme public.marking_scheme_versions;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  select s.* into scheme from public.marking_scheme_versions s join public.worksheet_versions v on v.id=s.worksheet_version_id join public.worksheets w on w.id=v.worksheet_id where s.id=p_marking_scheme_version_id and private.is_staff_for_lesson(w.lesson_id) for update;
  if not found or scheme.status <> 'draft' then raise exception 'Only a staff-owned draft scheme can be approved'; end if;
  if not exists(select 1 from public.marking_criteria where marking_scheme_version_id=scheme.id) then raise exception 'A scheme needs at least one criterion'; end if;
  update public.marking_scheme_versions set status='approved',approved_by_uid=public.current_firebase_uid(),approved_at=now() where id=scheme.id returning * into scheme;
  insert into public.audit_events(actor_uid,action,entity_type,entity_id,metadata) values(public.current_firebase_uid(),'marking_scheme_approved','marking_scheme_version',scheme.id::text,'{}'::jsonb);
  return scheme;
end;
$$;

revoke all on function public.create_marking_scheme_draft(uuid,text,text) from public;
revoke all on function public.replace_marking_criteria(uuid,jsonb) from public;
revoke all on function public.approve_marking_scheme(uuid) from public;
grant execute on function public.create_marking_scheme_draft(uuid,text,text) to authenticated;
grant execute on function public.replace_marking_criteria(uuid,jsonb) to authenticated;
grant execute on function public.approve_marking_scheme(uuid) to authenticated;
