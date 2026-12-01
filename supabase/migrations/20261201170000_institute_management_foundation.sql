-- Institute-management foundation. These records are organization-scoped and
-- do not change the existing course/enrollment model.
create table public.academic_years (
  id uuid primary key default gen_random_uuid(), organization_id uuid not null references public.organizations(id) on delete cascade,
  name text not null check(char_length(name) between 1 and 80), starts_on date not null, ends_on date not null,
  status text not null default 'draft' check(status in ('draft','active','archived')),
  created_by_uid text not null references public.profiles(firebase_uid), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  check(ends_on >= starts_on), unique(organization_id,name)
);
create table public.classrooms (
  id uuid primary key default gen_random_uuid(), organization_id uuid not null references public.organizations(id) on delete cascade,
  academic_year_id uuid not null references public.academic_years(id) on delete restrict,
  name text not null check(char_length(name) between 1 and 120), grade_label text not null check(char_length(grade_label) between 1 and 80),
  subject_label text check(subject_label is null or char_length(subject_label)<=120), status text not null default 'active' check(status in ('active','archived')),
  created_by_uid text not null references public.profiles(firebase_uid), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique(academic_year_id,name)
);
create table public.classroom_teachers (
  classroom_id uuid not null references public.classrooms(id) on delete cascade, teacher_uid text not null references public.profiles(firebase_uid) on delete restrict,
  assigned_by_uid text not null references public.profiles(firebase_uid), created_at timestamptz not null default now(), primary key(classroom_id,teacher_uid)
);
create table public.classroom_students (
  classroom_id uuid not null references public.classrooms(id) on delete cascade, learner_uid text not null references public.profiles(firebase_uid) on delete restrict,
  status text not null default 'active' check(status in ('active','paused','completed','cancelled')), enrolled_at timestamptz not null default now(), ended_at timestamptz,
  enrolled_by_uid text not null references public.profiles(firebase_uid), primary key(classroom_id,learner_uid), check((status in ('active','paused')) = (ended_at is null))
);
create table public.attendance_sessions (
  id uuid primary key default gen_random_uuid(), classroom_id uuid not null references public.classrooms(id) on delete cascade, session_date date not null,
  title text not null default 'Class session' check(char_length(title) between 1 and 240), recorded_by_uid text not null references public.profiles(firebase_uid), created_at timestamptz not null default now(),
  unique(classroom_id,session_date)
);
create table public.attendance_records (
  attendance_session_id uuid not null references public.attendance_sessions(id) on delete cascade, learner_uid text not null references public.profiles(firebase_uid),
  status text not null check(status in ('present','late','absent','excused')), note text check(note is null or char_length(note)<=1000), recorded_at timestamptz not null default now(),
  primary key(attendance_session_id,learner_uid)
);
create table public.institute_announcements (
  id uuid primary key default gen_random_uuid(), organization_id uuid not null references public.organizations(id) on delete cascade, classroom_id uuid references public.classrooms(id) on delete cascade,
  title text not null check(char_length(title) between 1 and 240), body text not null check(char_length(body) between 1 and 8000), locale text not null default 'en' check(locale in ('en','dv','mixed')),
  status text not null default 'draft' check(status in ('draft','published','archived')), published_at timestamptz, created_by_uid text not null references public.profiles(firebase_uid), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  check((status='published') = (published_at is not null))
);
create index classrooms_org_year_idx on public.classrooms(organization_id,academic_year_id,status);
create index classroom_students_learner_idx on public.classroom_students(learner_uid,status);
create index attendance_sessions_class_date_idx on public.attendance_sessions(classroom_id,session_date desc);
create index announcements_org_published_idx on public.institute_announcements(organization_id,status,published_at desc);
create trigger academic_years_updated before update on public.academic_years for each row execute function public.set_updated_at();
create trigger classrooms_updated before update on public.classrooms for each row execute function public.set_updated_at();
create trigger announcements_updated before update on public.institute_announcements for each row execute function public.set_updated_at();

alter table public.academic_years enable row level security;
alter table public.classrooms enable row level security;
alter table public.classroom_teachers enable row level security;
alter table public.classroom_students enable row level security;
alter table public.attendance_sessions enable row level security;
alter table public.attendance_records enable row level security;
alter table public.institute_announcements enable row level security;
create policy "Firebase only academic years" on public.academic_years as restrictive to authenticated using(public.is_gaabe_firebase_jwt());
create policy "Firebase only classrooms" on public.classrooms as restrictive to authenticated using(public.is_gaabe_firebase_jwt());
create policy "Firebase only classroom teachers" on public.classroom_teachers as restrictive to authenticated using(public.is_gaabe_firebase_jwt());
create policy "Firebase only classroom students" on public.classroom_students as restrictive to authenticated using(public.is_gaabe_firebase_jwt());
create policy "Firebase only attendance sessions" on public.attendance_sessions as restrictive to authenticated using(public.is_gaabe_firebase_jwt());
create policy "Firebase only attendance records" on public.attendance_records as restrictive to authenticated using(public.is_gaabe_firebase_jwt());
create policy "Firebase only announcements" on public.institute_announcements as restrictive to authenticated using(public.is_gaabe_firebase_jwt());
create policy "Staff read academic years" on public.academic_years for select to authenticated using(private.is_staff_for_organization(organization_id));
create policy "Staff read classrooms" on public.classrooms for select to authenticated using(private.is_staff_for_organization(organization_id));
create policy "Staff read class membership" on public.classroom_students for select to authenticated using(exists(select 1 from public.classrooms c where c.id=classroom_id and private.is_staff_for_organization(c.organization_id)) or learner_uid=public.current_firebase_uid());
create policy "Staff read class teachers" on public.classroom_teachers for select to authenticated using(exists(select 1 from public.classrooms c where c.id=classroom_id and private.is_staff_for_organization(c.organization_id)));
create policy "Staff read attendance sessions" on public.attendance_sessions for select to authenticated using(exists(select 1 from public.classrooms c where c.id=classroom_id and private.is_staff_for_organization(c.organization_id)));
create policy "Learners read own attendance" on public.attendance_records for select to authenticated using((learner_uid=public.current_firebase_uid()) or exists(select 1 from public.attendance_sessions s join public.classrooms c on c.id=s.classroom_id where s.id=attendance_session_id and private.is_staff_for_organization(c.organization_id)));
create policy "Audience read published announcements" on public.institute_announcements for select to authenticated using((status='published' and (classroom_id is null or exists(select 1 from public.classroom_students cs where cs.classroom_id=institute_announcements.classroom_id and cs.learner_uid=public.current_firebase_uid() and cs.status='active'))) or private.is_staff_for_organization(organization_id));
grant select on public.academic_years,public.classrooms,public.classroom_teachers,public.classroom_students,public.attendance_sessions,public.attendance_records,public.institute_announcements to authenticated;

create or replace function public.create_academic_year(p_name text,p_starts_on date,p_ends_on date)
returns public.academic_years language plpgsql security definer set search_path=public,private,pg_temp as $$
declare row public.academic_years; org_id uuid;
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 select organization_id into org_id from public.organization_members where firebase_uid=public.current_firebase_uid() and role in ('owner','admin') limit 1;
 if org_id is null then raise exception 'Forbidden'; end if;
 insert into public.academic_years(organization_id,name,starts_on,ends_on,created_by_uid) values(org_id,trim(p_name),p_starts_on,p_ends_on,public.current_firebase_uid()) returning * into row;
 return row;
end; $$;
create or replace function public.create_classroom(p_academic_year_id uuid,p_name text,p_grade_label text,p_subject_label text default null)
returns public.classrooms language plpgsql security definer set search_path=public,private,pg_temp as $$
declare row public.classrooms; org_id uuid;
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 select organization_id into org_id from public.academic_years where id=p_academic_year_id;
 if org_id is null or not private.is_staff_for_organization(org_id) then raise exception 'Forbidden'; end if;
 insert into public.classrooms(organization_id,academic_year_id,name,grade_label,subject_label,created_by_uid) values(org_id,p_academic_year_id,trim(p_name),trim(p_grade_label),nullif(trim(p_subject_label),''),public.current_firebase_uid()) returning * into row;
 insert into public.classroom_teachers(classroom_id,teacher_uid,assigned_by_uid) values(row.id,public.current_firebase_uid(),public.current_firebase_uid());
 return row;
end; $$;
create or replace function public.enroll_classroom_student(p_classroom_id uuid,p_learner_uid text)
returns void language plpgsql security definer set search_path=public,private,pg_temp as $$
declare org_id uuid;
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 select organization_id into org_id from public.classrooms where id=p_classroom_id; if org_id is null or not private.is_staff_for_organization(org_id) then raise exception 'Forbidden'; end if;
 insert into public.classroom_students(classroom_id,learner_uid,enrolled_by_uid) values(p_classroom_id,p_learner_uid,public.current_firebase_uid()) on conflict(classroom_id,learner_uid) do update set status='active',ended_at=null,enrolled_by_uid=excluded.enrolled_by_uid;
end; $$;
create or replace function public.record_classroom_attendance(p_classroom_id uuid,p_session_date date,p_records jsonb,p_title text default 'Class session')
returns uuid language plpgsql security definer set search_path=public,private,pg_temp as $$
declare session_id uuid; item jsonb; org_id uuid;
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 if jsonb_typeof(p_records)<>'array' or jsonb_array_length(p_records)>500 then raise exception 'Invalid attendance records'; end if;
 select organization_id into org_id from public.classrooms where id=p_classroom_id; if org_id is null or not private.is_staff_for_organization(org_id) then raise exception 'Forbidden'; end if;
 insert into public.attendance_sessions(classroom_id,session_date,title,recorded_by_uid) values(p_classroom_id,p_session_date,left(trim(p_title),240),public.current_firebase_uid()) on conflict(classroom_id,session_date) do update set title=excluded.title,recorded_by_uid=excluded.recorded_by_uid returning id into session_id;
 for item in select value from jsonb_array_elements(p_records) loop
   if not exists(select 1 from public.classroom_students where classroom_id=p_classroom_id and learner_uid=item->>'learner_uid' and status='active') or item->>'status' not in ('present','late','absent','excused') then raise exception 'Invalid classroom attendance record'; end if;
   insert into public.attendance_records(attendance_session_id,learner_uid,status,note) values(session_id,item->>'learner_uid',item->>'status',left(item->>'note',1000)) on conflict(attendance_session_id,learner_uid) do update set status=excluded.status,note=excluded.note,recorded_at=now();
 end loop;
 return session_id;
end; $$;
create or replace function public.publish_institute_announcement(p_organization_id uuid,p_classroom_id uuid,p_title text,p_body text,p_locale text)
returns public.institute_announcements language plpgsql security definer set search_path=public,private,pg_temp as $$
declare row public.institute_announcements;
begin
 if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
 if not private.is_staff_for_organization(p_organization_id) or (p_classroom_id is not null and not exists(select 1 from public.classrooms where id=p_classroom_id and organization_id=p_organization_id)) or p_locale not in ('en','dv','mixed') then raise exception 'Forbidden or invalid announcement'; end if;
 insert into public.institute_announcements(organization_id,classroom_id,title,body,locale,status,published_at,created_by_uid) values(p_organization_id,p_classroom_id,trim(p_title),trim(p_body),p_locale,'published',now(),public.current_firebase_uid()) returning * into row;
 return row;
end; $$;
revoke all on function public.create_academic_year(text,date,date),public.create_classroom(uuid,text,text,text),public.enroll_classroom_student(uuid,text),public.record_classroom_attendance(uuid,date,jsonb,text),public.publish_institute_announcement(uuid,uuid,text,text,text) from public;
grant execute on function public.create_academic_year(text,date,date),public.create_classroom(uuid,text,text,text),public.enroll_classroom_student(uuid,text),public.record_classroom_attendance(uuid,date,jsonb,text),public.publish_institute_announcement(uuid,uuid,text,text,text) to authenticated;
