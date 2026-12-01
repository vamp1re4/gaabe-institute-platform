create type public.ai_marking_batch_status as enum ('queued', 'processing', 'completed', 'failed', 'cancelled');

create table public.ai_marking_batches (
  id uuid primary key default gen_random_uuid(),
  marking_scheme_version_id uuid not null references public.marking_scheme_versions(id) on delete restrict,
  requested_by_uid text not null references public.profiles(firebase_uid) on delete restrict,
  status public.ai_marking_batch_status not null default 'queued',
  total_answers integer not null default 0 check (total_answers >= 0),
  completed_answers integer not null default 0 check (completed_answers between 0 and total_answers),
  failed_answers integer not null default 0 check (failed_answers >= 0),
  created_at timestamptz not null default now(), completed_at timestamptz
);
create table public.ai_marking_calibration_samples (
  id uuid primary key default gen_random_uuid(),
  marking_scheme_version_id uuid not null references public.marking_scheme_versions(id) on delete cascade,
  attempt_id uuid not null references public.worksheet_attempts(id) on delete cascade,
  teacher_score numeric(8,2) not null check (teacher_score >= 0),
  ai_score numeric(8,2),
  notes text check (notes is null or char_length(notes) <= 4000),
  created_by_uid text not null references public.profiles(firebase_uid) on delete restrict,
  created_at timestamptz not null default now(),
  unique (marking_scheme_version_id, attempt_id)
);
alter table public.ai_marking_batches enable row level security;
alter table public.ai_marking_calibration_samples enable row level security;
create policy "Staff read AI batches" on public.ai_marking_batches for select to authenticated using (exists (select 1 from public.marking_scheme_versions s join public.worksheet_versions v on v.id=s.worksheet_version_id join public.worksheets w on w.id=v.worksheet_id where s.id=marking_scheme_version_id and private.is_staff_for_lesson(w.lesson_id)));
create policy "Staff read calibration" on public.ai_marking_calibration_samples for select to authenticated using (exists (select 1 from public.marking_scheme_versions s join public.worksheet_versions v on v.id=s.worksheet_version_id join public.worksheets w on w.id=v.worksheet_id where s.id=marking_scheme_version_id and private.is_staff_for_lesson(w.lesson_id)));
grant select on public.ai_marking_batches, public.ai_marking_calibration_samples to authenticated;
