create or replace function public.list_staff_learners()
returns table(firebase_uid text, display_name text, email text) language plpgsql security definer set search_path=public,private,pg_temp as $$
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 return query select p.firebase_uid,coalesce(p.display_name,'Learner'),p.email from public.organization_members m join public.profiles p on p.firebase_uid=m.firebase_uid where m.role='student' and private.is_staff_for_organization(m.organization_id) order by p.display_name nulls last;
end; $$;
revoke all on function public.list_staff_learners() from public;
grant execute on function public.list_staff_learners() to authenticated;
