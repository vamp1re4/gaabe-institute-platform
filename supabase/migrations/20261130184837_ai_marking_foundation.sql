-- Teacher-approved marking data is versioned independently from the worksheet.
-- It is never readable by students and no grade is published by default.

create type public.marking_scheme_status as enum ('draft', 'approved', 'archived');
create type public.marking_result_status as enum ('pending', 'ai_review_required', 'marked', 'teacher_overridden', 'published');

create table public.marking_scheme_versions (
  id uuid primary key default gen_random_uuid(),
  worksheet_version_id uuid not null references public.worksheet_versions(id) on delete restrict,
  version_number integer not null check (version_number > 0),
  status public.marking_scheme_status not null default 'draft',
  strictness text not null default 'lenient' check (strictness in ('very_lenient', 'lenient', 'balanced', 'strict', 'custom')),
  teacher_instructions text not null default '' check (char_length(teacher_instructions) <= 12000),
  created_by_uid text not null references public.profiles(firebase_uid) on delete restrict,
  approved_by_uid text references public.profiles(firebase_uid) on delete restrict,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (worksheet_version_id, version_number),
  check ((status = 'approved') = (approved_at is not null))
);

create table public.marking_criteria (
  id uuid primary key default gen_random_uuid(),
  marking_scheme_version_id uuid not null references public.marking_scheme_versions(id) on delete cascade,
  worksheet_version_question_id uuid not null references public.worksheet_version_questions(id) on delete restrict,
  position integer not null check (position > 0),
  maximum_marks numeric(8,2) not null check (maximum_marks >= 0),
  criterion text not null check (char_length(criterion) between 1 and 4000),
  deterministic_answer jsonb,
  accepted_alternatives jsonb not null default '[]'::jsonb check (jsonb_typeof(accepted_alternatives) = 'array'),
  created_at timestamptz not null default now(),
  unique (marking_scheme_version_id, worksheet_version_question_id, position)
);

create table public.marking_results (
  id uuid primary key default gen_random_uuid(),
  attempt_id uuid not null,
  worksheet_version_question_id uuid not null,
  marking_scheme_version_id uuid not null references public.marking_scheme_versions(id) on delete restrict,
  status public.marking_result_status not null default 'pending',
  maximum_marks numeric(8,2) not null check (maximum_marks >= 0),
  awarded_marks numeric(8,2) check (awarded_marks is null or awarded_marks between 0 and maximum_marks),
  matched_criteria jsonb not null default '[]'::jsonb check (jsonb_typeof(matched_criteria) = 'array'),
  missing_criteria jsonb not null default '[]'::jsonb check (jsonb_typeof(missing_criteria) = 'array'),
  student_feedback text check (student_feedback is null or char_length(student_feedback) <= 4000),
  teacher_justification text check (teacher_justification is null or char_length(teacher_justification) <= 8000),
  confidence numeric(4,3) check (confidence is null or confidence between 0 and 1),
  model_name text,
  prompt_version text,
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((status = 'published') = (published_at is not null)),
  unique (attempt_id, worksheet_version_question_id),
  foreign key (attempt_id, worksheet_version_question_id)
    references public.worksheet_attempt_answers(attempt_id, worksheet_version_question_id) on delete cascade
);

create table public.teacher_mark_overrides (
  id uuid primary key default gen_random_uuid(),
  marking_result_id uuid not null references public.marking_results(id) on delete cascade,
  previous_awarded_marks numeric(8,2),
  awarded_marks numeric(8,2) not null check (awarded_marks >= 0),
  reason text not null check (char_length(reason) between 1 and 2000),
  overridden_by_uid text not null references public.profiles(firebase_uid) on delete restrict,
  created_at timestamptz not null default now()
);

create index marking_schemes_worksheet_idx on public.marking_scheme_versions (worksheet_version_id, status, version_number desc);
create index marking_results_scheme_idx on public.marking_results (marking_scheme_version_id, status);

create trigger marking_scheme_versions_set_updated_at before update on public.marking_scheme_versions for each row execute function public.set_updated_at();
create trigger marking_results_set_updated_at before update on public.marking_results for each row execute function public.set_updated_at();

alter table public.marking_scheme_versions enable row level security;
alter table public.marking_criteria enable row level security;
alter table public.marking_results enable row level security;
alter table public.teacher_mark_overrides enable row level security;

create policy "Firebase identities are limited to Gaabe" on public.marking_scheme_versions as restrictive to anon, authenticated using ((select public.is_gaabe_firebase_jwt())) with check ((select public.is_gaabe_firebase_jwt()));
create policy "Firebase identities are limited to Gaabe" on public.marking_criteria as restrictive to anon, authenticated using ((select public.is_gaabe_firebase_jwt())) with check ((select public.is_gaabe_firebase_jwt()));
create policy "Firebase identities are limited to Gaabe" on public.marking_results as restrictive to anon, authenticated using ((select public.is_gaabe_firebase_jwt())) with check ((select public.is_gaabe_firebase_jwt()));
create policy "Firebase identities are limited to Gaabe" on public.teacher_mark_overrides as restrictive to anon, authenticated using ((select public.is_gaabe_firebase_jwt())) with check ((select public.is_gaabe_firebase_jwt()));

create policy "Staff read marking schemes" on public.marking_scheme_versions for select to authenticated using (exists (select 1 from public.worksheet_versions version join public.worksheets worksheet on worksheet.id = version.worksheet_id where version.id = worksheet_version_id and private.is_staff_for_lesson(worksheet.lesson_id)));
create policy "Staff read marking criteria" on public.marking_criteria for select to authenticated using (exists (select 1 from public.marking_scheme_versions scheme join public.worksheet_versions version on version.id = scheme.worksheet_version_id join public.worksheets worksheet on worksheet.id = version.worksheet_id where scheme.id = marking_scheme_version_id and private.is_staff_for_lesson(worksheet.lesson_id)));
create policy "Staff read marking results" on public.marking_results for select to authenticated using (exists (select 1 from public.marking_scheme_versions scheme join public.worksheet_versions version on version.id = scheme.worksheet_version_id join public.worksheets worksheet on worksheet.id = version.worksheet_id where scheme.id = marking_scheme_version_id and private.is_staff_for_lesson(worksheet.lesson_id)));
create policy "Learners read published own marking results" on public.marking_results for select to authenticated using (status = 'published' and exists (select 1 from public.worksheet_attempts attempt where attempt.id = marking_results.attempt_id and attempt.learner_uid = public.current_firebase_uid()));

grant select on public.marking_scheme_versions, public.marking_criteria, public.marking_results, public.teacher_mark_overrides to authenticated;

create function public.apply_teacher_mark_override(p_marking_result_id uuid, p_awarded_marks numeric, p_reason text)
returns public.marking_results
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare result public.marking_results;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  select * into result from public.marking_results where id = p_marking_result_id for update;
  if not found or not exists (select 1 from public.marking_scheme_versions scheme join public.worksheet_versions version on version.id = scheme.worksheet_version_id join public.worksheets worksheet on worksheet.id = version.worksheet_id where scheme.id = result.marking_scheme_version_id and private.is_staff_for_lesson(worksheet.lesson_id)) then raise exception 'Forbidden'; end if;
  if p_awarded_marks < 0 or p_awarded_marks > result.maximum_marks or char_length(trim(p_reason)) not between 1 and 2000 then raise exception 'Invalid override'; end if;
  insert into public.teacher_mark_overrides (marking_result_id, previous_awarded_marks, awarded_marks, reason, overridden_by_uid) values (result.id, result.awarded_marks, p_awarded_marks, trim(p_reason), public.current_firebase_uid());
  update public.marking_results set awarded_marks = p_awarded_marks, status = 'teacher_overridden' where id = result.id returning * into result;
  return result;
end;
$$;

revoke all on function public.apply_teacher_mark_override(uuid, numeric, text) from public;
grant execute on function public.apply_teacher_mark_override(uuid, numeric, text) to authenticated;
