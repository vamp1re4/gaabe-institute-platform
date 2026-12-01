-- Guardian access is consent-backed and read-only. A guardian never selects an
-- arbitrary learner ID from the browser; every function derives scope from the
-- authenticated Firebase subject.
create or replace function public.get_my_guardian_children()
returns table(learner_uid text, learner_name text, preferred_locale text)
language plpgsql security definer set search_path=public,private,pg_temp as $$
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 return query select p.firebase_uid,coalesce(p.display_name,'Learner'),p.preferred_locale from public.guardian_consents gc join public.profiles p on p.firebase_uid=gc.learner_uid where gc.guardian_uid=public.current_firebase_uid() and gc.consent_type='learning_data' and gc.revoked_at is null order by p.display_name nulls last;
end; $$;

create or replace function public.get_guardian_child_summary(p_learner_uid text)
returns jsonb language plpgsql security definer set search_path=public,private,pg_temp as $$
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 if not exists(select 1 from public.guardian_consents where guardian_uid=public.current_firebase_uid() and learner_uid=p_learner_uid and consent_type='learning_data' and revoked_at is null) then raise exception 'Forbidden'; end if;
 return jsonb_build_object(
   'recent_results',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'awarded_marks',r.awarded_marks,'maximum_marks',r.maximum_marks,'feedback',r.student_feedback,'published_at',r.published_at) order by r.published_at desc) from (select mr.* from public.marking_results mr join public.worksheet_attempts a on a.id=mr.attempt_id where a.learner_uid=p_learner_uid and mr.status='published' order by mr.published_at desc limit 10) r),'[]'::jsonb),
   'attendance',coalesce((select jsonb_agg(jsonb_build_object('date',s.session_date,'status',ar.status) order by s.session_date desc) from (select ar.* from public.attendance_records ar join public.attendance_sessions s on s.id=ar.attendance_session_id where ar.learner_uid=p_learner_uid order by s.session_date desc limit 10) ar join public.attendance_sessions s on s.id=ar.attendance_session_id),'[]'::jsonb),
   'announcements',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'title',a.title,'body',a.body,'locale',a.locale,'published_at',a.published_at) order by a.published_at desc) from (select ia.* from public.institute_announcements ia where ia.status='published' and (ia.classroom_id is null or exists(select 1 from public.classroom_students cs where cs.classroom_id=ia.classroom_id and cs.learner_uid=p_learner_uid and cs.status='active')) order by ia.published_at desc limit 10) a),'[]'::jsonb)
 );
end; $$;

revoke all on function public.get_my_guardian_children(),public.get_guardian_child_summary(text) from public;
grant execute on function public.get_my_guardian_children(),public.get_guardian_child_summary(text) to authenticated;
