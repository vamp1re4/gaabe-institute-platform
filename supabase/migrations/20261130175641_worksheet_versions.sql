-- Worksheet versions are immutable once published. Student attempts will point
-- to the exact version and question records they saw, rather than mutable
-- authoring tables. The existing worksheet tables remain in place while the
-- production editor is introduced incrementally.

create type public.worksheet_version_status as enum (
  'draft',
  'under_review',
  'published',
  'archived'
);

create table public.worksheet_versions (
  id uuid primary key default gen_random_uuid(),
  worksheet_id uuid not null references public.worksheets(id) on delete cascade,
  version_number integer not null check (version_number > 0),
  status public.worksheet_version_status not null default 'draft',
  title text not null check (char_length(title) between 1 and 240),
  instructions jsonb not null default '{}'::jsonb check (jsonb_typeof(instructions) = 'object'),
  maximum_marks numeric(8,2) not null default 0 check (maximum_marks >= 0),
  created_by_uid text not null references public.profiles(firebase_uid) on delete restrict,
  published_by_uid text references public.profiles(firebase_uid) on delete restrict,
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (worksheet_id, version_number),
  check ((status = 'published') = (published_at is not null))
);

create table public.worksheet_version_questions (
  id uuid primary key default gen_random_uuid(),
  worksheet_version_id uuid not null references public.worksheet_versions(id) on delete cascade,
  source_question_id uuid references public.worksheet_questions(id) on delete set null,
  position integer not null check (position > 0),
  question_type text not null check (question_type in ('multiple_choice', 'multiple_selection', 'true_false', 'short_answer', 'long_answer', 'numeric', 'matching', 'ordering', 'fill_blank', 'dropdown', 'drawing')),
  prompt jsonb not null check (jsonb_typeof(prompt) = 'object'),
  configuration jsonb not null default '{}'::jsonb check (jsonb_typeof(configuration) = 'object'),
  maximum_marks numeric(8,2) not null default 1 check (maximum_marks >= 0),
  required boolean not null default true,
  created_at timestamptz not null default now(),
  unique (worksheet_version_id, position)
);

create index worksheet_versions_worksheet_status_idx
  on public.worksheet_versions (worksheet_id, status, version_number desc);
create index worksheet_version_questions_version_idx
  on public.worksheet_version_questions (worksheet_version_id, position);

create trigger worksheet_versions_set_updated_at
  before update on public.worksheet_versions
  for each row execute function public.set_updated_at();

alter table public.worksheet_versions enable row level security;
alter table public.worksheet_version_questions enable row level security;

create policy "Firebase identities are limited to Gaabe" on public.worksheet_versions
  as restrictive to anon, authenticated
  using ((select public.is_gaabe_firebase_jwt()))
  with check ((select public.is_gaabe_firebase_jwt()));

create policy "Firebase identities are limited to Gaabe" on public.worksheet_version_questions
  as restrictive to anon, authenticated
  using ((select public.is_gaabe_firebase_jwt()))
  with check ((select public.is_gaabe_firebase_jwt()));

create policy "Staff read worksheet versions" on public.worksheet_versions
  for select to anon, authenticated
  using (private.is_staff_for_lesson((select lesson_id from public.worksheets where id = worksheet_id)))
;

create policy "Staff create worksheet versions" on public.worksheet_versions
  for insert to anon, authenticated
  with check (
    private.is_staff_for_lesson((select lesson_id from public.worksheets where id = worksheet_id))
    and created_by_uid = public.current_firebase_uid()
  );

create policy "Staff update worksheet versions" on public.worksheet_versions
  for update to anon, authenticated
  using (private.is_staff_for_lesson((select lesson_id from public.worksheets where id = worksheet_id)))
  with check (private.is_staff_for_lesson((select lesson_id from public.worksheets where id = worksheet_id)));

create policy "Staff delete worksheet drafts" on public.worksheet_versions
  for delete to anon, authenticated
  using (private.is_staff_for_lesson((select lesson_id from public.worksheets where id = worksheet_id)));

create policy "Staff manage worksheet version questions" on public.worksheet_version_questions
  for all to anon, authenticated
  using (exists (
    select 1 from public.worksheet_versions version
    join public.worksheets worksheet on worksheet.id = version.worksheet_id
    where version.id = worksheet_version_id
      and private.is_staff_for_lesson(worksheet.lesson_id)
  ))
  with check (exists (
    select 1 from public.worksheet_versions version
    join public.worksheets worksheet on worksheet.id = version.worksheet_id
    where version.id = worksheet_version_id
      and private.is_staff_for_lesson(worksheet.lesson_id)
  ));

grant select, insert, update, delete on public.worksheet_versions, public.worksheet_version_questions to anon, authenticated;

-- Once published, a version and its questions must not be changed. Teachers
-- create a new draft version instead, preserving every prior student attempt.
create function private.prevent_published_worksheet_version_mutation()
returns trigger language plpgsql security definer set search_path = public, private, pg_temp
as $$
begin
  if tg_op = 'DELETE' then
    if old.status = 'published' then
      raise exception 'Published worksheet versions cannot be deleted';
    end if;
    return old;
  end if;
  if tg_op = 'UPDATE' and old.created_by_uid is distinct from new.created_by_uid then
    raise exception 'Worksheet version author cannot be changed';
  end if;
  if tg_op = 'UPDATE' and old.status = 'published' and new is distinct from old then
    raise exception 'Published worksheet versions cannot be changed';
  end if;
  if tg_op = 'UPDATE' and new.status = 'published' and old.status <> 'published'
     and not private.is_owner_for_organization((
       select course.organization_id
       from public.worksheets worksheet
       join public.lessons lesson on lesson.id = worksheet.lesson_id
       join public.course_modules module on module.id = lesson.module_id
       join public.courses course on course.id = module.course_id
       where worksheet.id = old.worksheet_id
     )) then
    raise exception 'Only an organization owner can publish a worksheet version';
  end if;
  return new;
end;
$$;

revoke execute on function private.prevent_published_worksheet_version_mutation() from public;

create trigger worksheet_versions_are_immutable_after_publication
  before update or delete on public.worksheet_versions
  for each row execute function private.prevent_published_worksheet_version_mutation();

create function private.prevent_published_question_mutation()
returns trigger language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare worksheet_is_published boolean;
begin
  select status = 'published' into worksheet_is_published
  from public.worksheet_versions
  where id = coalesce(new.worksheet_version_id, old.worksheet_version_id);
  if worksheet_is_published then
    raise exception 'Questions in published worksheet versions cannot be changed';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

revoke execute on function private.prevent_published_question_mutation() from public;

create trigger worksheet_version_questions_are_immutable_after_publication
  before insert or update or delete on public.worksheet_version_questions
  for each row execute function private.prevent_published_question_mutation();
