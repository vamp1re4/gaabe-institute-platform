create or replace function public.update_marking_scheme_settings(
  p_marking_scheme_version_id uuid,
  p_strictness text,
  p_marking_language text,
  p_marking_options jsonb,
  p_teacher_instructions text
) returns public.marking_scheme_versions
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare scheme public.marking_scheme_versions;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  if p_strictness not in ('very_lenient','lenient','balanced','strict','custom') or p_marking_language not in ('auto','en','dv','mixed') or jsonb_typeof(p_marking_options) <> 'object' or char_length(p_teacher_instructions) > 12000 then raise exception 'Invalid marking settings'; end if;
  select s.* into scheme from public.marking_scheme_versions s join public.worksheet_versions v on v.id=s.worksheet_version_id join public.worksheets w on w.id=v.worksheet_id where s.id=p_marking_scheme_version_id and private.is_staff_for_lesson(w.lesson_id) for update;
  if not found then raise exception 'Forbidden'; end if;
  if scheme.status <> 'approved' then raise exception 'Only approved marking schemes can be configured for AI marking'; end if;
  update public.marking_scheme_versions set strictness=p_strictness, marking_language=p_marking_language, marking_options=p_marking_options, teacher_instructions=p_teacher_instructions where id=scheme.id returning * into scheme;
  insert into public.audit_events(actor_uid,action,entity_type,entity_id,metadata) values(public.current_firebase_uid(),'ai_marking_settings_updated','marking_scheme_version',scheme.id::text,jsonb_build_object('strictness',p_strictness,'language',p_marking_language));
  return scheme;
end;
$$;
revoke all on function public.update_marking_scheme_settings(uuid,text,text,jsonb,text) from public;
grant execute on function public.update_marking_scheme_settings(uuid,text,text,jsonb,text) to authenticated;
