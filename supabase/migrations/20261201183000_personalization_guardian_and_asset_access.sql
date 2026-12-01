create table public.learning_recommendations (
 id uuid primary key default gen_random_uuid(), learner_uid text not null references public.profiles(firebase_uid) on delete cascade, organization_id uuid not null references public.organizations(id) on delete cascade,
 title text not null check(char_length(title) between 1 and 240), body text not null check(char_length(body) between 1 and 4000), locale text not null default 'en' check(locale in('en','dv','mixed')),
 status text not null default 'draft' check(status in('draft','published','archived')), created_by_uid text not null references public.profiles(firebase_uid), published_at timestamptz, created_at timestamptz not null default now(),
 check((status='published')=(published_at is not null))
);
alter table public.learning_recommendations enable row level security;
create policy "Firebase only recommendations" on public.learning_recommendations as restrictive to authenticated using(public.is_gaabe_firebase_jwt());
create policy "Learners read published own recommendations" on public.learning_recommendations for select to authenticated using(learner_uid=public.current_firebase_uid() and status='published');
create policy "Staff read recommendations" on public.learning_recommendations for select to authenticated using(private.is_staff_for_organization(organization_id));
grant select on public.learning_recommendations to authenticated;

create table public.asset_access_events (id bigint generated always as identity primary key, asset_id uuid not null references public.assets(id) on delete cascade, actor_uid text not null references public.profiles(firebase_uid), accessed_at timestamptz not null default now());
alter table public.asset_access_events enable row level security;

create or replace function public.create_learning_recommendation(p_learner_uid text,p_title text,p_body text,p_locale text default 'en') returns public.learning_recommendations language plpgsql security definer set search_path=public,private,pg_temp as $$
declare row public.learning_recommendations; org_id uuid;
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 select organization_id into org_id from public.organization_members where firebase_uid=p_learner_uid and role='student' limit 1; if org_id is null or not private.is_staff_for_organization(org_id) then raise exception 'Forbidden'; end if;
 insert into public.learning_recommendations(learner_uid,organization_id,title,body,locale,created_by_uid) values(p_learner_uid,org_id,trim(p_title),trim(p_body),p_locale,public.current_firebase_uid()) returning * into row; return row;
end; $$;
create or replace function public.publish_learning_recommendation(p_id uuid) returns void language plpgsql security definer set search_path=public,private,pg_temp as $$
begin
 if not public.is_gaabe_firebase_jwt() or not exists(select 1 from public.learning_recommendations where id=p_id and private.is_staff_for_organization(organization_id)) then raise exception 'Forbidden'; end if;
 update public.learning_recommendations set status='published',published_at=now() where id=p_id and status='draft';
end; $$;
create or replace function public.link_guardian_to_learner(p_guardian_email text,p_learner_uid text,p_evidence_reference text) returns void language plpgsql security definer set search_path=public,private,pg_temp as $$
declare guardian text; org_id uuid;
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null or char_length(trim(p_evidence_reference))<3 then raise exception 'Consent evidence is required'; end if;
 select organization_id into org_id from public.organization_members where firebase_uid=p_learner_uid and role='student' limit 1; if org_id is null or not private.is_staff_for_organization(org_id) then raise exception 'Forbidden'; end if;
 select firebase_uid into guardian from public.profiles where lower(email)=lower(trim(p_guardian_email)); if guardian is null then raise exception 'Guardian must create an account before linking'; end if;
 insert into public.guardian_consents(learner_uid,guardian_uid,consent_type,evidence_reference) values(p_learner_uid,guardian,'learning_data',left(trim(p_evidence_reference),512)) on conflict(learner_uid,guardian_uid,consent_type) do update set revoked_at=null,evidence_reference=excluded.evidence_reference,granted_at=now();
end; $$;
create or replace function public.authorize_asset_delivery(p_asset_id uuid) returns table(r2_key text,original_filename text,content_type text) language plpgsql security definer set search_path=public,private,pg_temp as $$
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 if not exists(select 1 from public.assets a left join public.content_asset_links l on l.asset_id=a.id left join public.enrollments e on e.course_id=l.course_id and e.learner_uid=public.current_firebase_uid() and e.status='active' where a.id=p_asset_id and a.processing_status='ready' and (private.is_staff_for_organization(a.organization_id) or e.learner_uid is not null)) then raise exception 'Forbidden'; end if;
 insert into public.asset_access_events(asset_id,actor_uid) values(p_asset_id,public.current_firebase_uid());
 return query select a.r2_key,a.original_filename,a.content_type from public.assets a where a.id=p_asset_id;
end; $$;
revoke all on function public.create_learning_recommendation(text,text,text,text),public.publish_learning_recommendation(uuid),public.link_guardian_to_learner(text,text,text),public.authorize_asset_delivery(uuid) from public;
grant execute on function public.create_learning_recommendation(text,text,text,text),public.publish_learning_recommendation(uuid),public.link_guardian_to_learner(text,text,text),public.authorize_asset_delivery(uuid) to authenticated;
