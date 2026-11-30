-- Production worksheet runtime. Legacy worksheet rows remain readable for the
-- demo, but new student work is pinned to immutable published versions and is
-- only written through the optimistic-concurrency RPCs below.

alter table public.worksheet_attempts
  add column worksheet_version_id uuid references public.worksheet_versions(id) on delete restrict,
  add column last_saved_at timestamptz,
  add column submission_receipt_id uuid;

create unique index worksheet_attempts_one_open_version_attempt_idx
  on public.worksheet_attempts (worksheet_version_id, learner_uid)
  where worksheet_version_id is not null and submitted_at is null;

create index worksheet_attempts_version_learner_idx
  on public.worksheet_attempts (worksheet_version_id, learner_uid, updated_at desc);

create table public.worksheet_attempt_answers (
  attempt_id uuid not null references public.worksheet_attempts(id) on delete cascade,
  worksheet_version_question_id uuid not null references public.worksheet_version_questions(id) on delete restrict,
  response jsonb not null,
  revision integer not null default 1 check (revision > 0),
  saved_at timestamptz not null default now(),
  primary key (attempt_id, worksheet_version_question_id)
);

create index worksheet_attempt_answers_question_idx
  on public.worksheet_attempt_answers (worksheet_version_question_id);

alter table public.worksheet_attempt_answers enable row level security;

create policy "Firebase identities are limited to Gaabe" on public.worksheet_attempt_answers
  as restrictive to anon, authenticated
  using ((select public.is_gaabe_firebase_jwt()))
  with check ((select public.is_gaabe_firebase_jwt()));

create policy "Learners read their own versioned answers" on public.worksheet_attempt_answers
  for select to authenticated
  using (exists (
    select 1 from public.worksheet_attempts attempt
    where attempt.id = attempt_id and attempt.learner_uid = public.current_firebase_uid()
  ));

create policy "Staff read versioned answers for their worksheets" on public.worksheet_attempt_answers
  for select to authenticated
  using (exists (
    select 1 from public.worksheet_attempts attempt
    join public.worksheet_versions version on version.id = attempt.worksheet_version_id
    join public.worksheets worksheet on worksheet.id = version.worksheet_id
    where attempt.id = attempt_id and private.is_staff_for_lesson(worksheet.lesson_id)
  ));

grant select on public.worksheet_attempt_answers to authenticated;

-- A published revision may be superseded, but neither its body nor questions
-- may change. Archiving lets an owner publish a replacement draft safely.
create or replace function private.prevent_published_worksheet_version_mutation()
returns trigger language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare organization_id uuid;
begin
  select course.organization_id into organization_id
  from public.worksheets worksheet
  join public.lessons lesson on lesson.id = worksheet.lesson_id
  join public.course_modules module on module.id = lesson.module_id
  join public.courses course on course.id = module.course_id
  where worksheet.id = coalesce(new.worksheet_id, old.worksheet_id);

  if tg_op = 'DELETE' and old.status = 'published' then
    raise exception 'Published worksheet versions cannot be deleted';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if old.created_by_uid is distinct from new.created_by_uid then
    raise exception 'Worksheet version author cannot be changed';
  end if;
  if old.status = 'published' then
    if new.status = 'archived'
       and new.worksheet_id = old.worksheet_id
       and new.version_number = old.version_number
       and new.title = old.title
       and new.instructions = old.instructions
       and new.maximum_marks = old.maximum_marks
       and new.created_by_uid = old.created_by_uid
       and new.published_by_uid = old.published_by_uid
       and new.published_at = old.published_at
       and private.is_owner_for_organization(organization_id) then
      return new;
    end if;
    raise exception 'Published worksheet versions cannot be changed';
  end if;
  if new.status = 'published' and old.status <> 'published'
     and not private.is_owner_for_organization(organization_id) then
    raise exception 'Only an organization owner can publish a worksheet version';
  end if;
  return new;
end;
$$;

create unique index worksheet_versions_one_published_idx
  on public.worksheet_versions (worksheet_id) where status = 'published';

create policy "Learners read visible published worksheet versions" on public.worksheet_versions
  for select to authenticated
  using (
    status = 'published'
    and exists (
      select 1 from public.worksheets worksheet
      join public.lessons lesson on lesson.id = worksheet.lesson_id
      join public.course_modules module on module.id = lesson.module_id
      where worksheet.id = public.worksheet_versions.worksheet_id and public.is_course_visible(module.course_id)
    )
  );

create policy "Learners read visible published worksheet version questions" on public.worksheet_version_questions
  for select to authenticated
  using (exists (
    select 1 from public.worksheet_versions version
    join public.worksheets worksheet on worksheet.id = version.worksheet_id
    join public.lessons lesson on lesson.id = worksheet.lesson_id
    join public.course_modules module on module.id = lesson.module_id
    where version.id = worksheet_version_id
      and version.status = 'published'
      and public.is_course_visible(module.course_id)
  ));

create function public.create_worksheet_draft(
  p_worksheet_id uuid,
  p_title text,
  p_instructions jsonb default '{}'::jsonb
) returns public.worksheet_versions
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare result public.worksheet_versions;
declare next_version integer;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then
    raise exception 'Unauthenticated';
  end if;
  if jsonb_typeof(p_instructions) <> 'object' or char_length(trim(p_title)) not between 1 and 240 then
    raise exception 'Invalid worksheet draft';
  end if;
  if not private.is_staff_for_worksheet(p_worksheet_id) then raise exception 'Forbidden'; end if;

  perform 1 from public.worksheets where id = p_worksheet_id for update;
  if not found then raise exception 'Worksheet not found'; end if;
  select coalesce(max(version_number), 0) + 1 into next_version
  from public.worksheet_versions where worksheet_id = p_worksheet_id;
  insert into public.worksheet_versions (worksheet_id, version_number, title, instructions, created_by_uid)
  values (p_worksheet_id, next_version, trim(p_title), p_instructions, public.current_firebase_uid())
  returning * into result;
  return result;
end;
$$;

create function public.replace_worksheet_draft_questions(
  p_worksheet_version_id uuid,
  p_expected_updated_at timestamptz,
  p_questions jsonb
) returns public.worksheet_versions
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare version public.worksheet_versions;
declare recomputed_marks numeric(8,2);
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  if jsonb_typeof(p_questions) <> 'array' then raise exception 'Questions must be an array'; end if;
  if jsonb_array_length(p_questions) > 100 then raise exception 'Too many questions'; end if;

  select * into version from public.worksheet_versions
  where id = p_worksheet_version_id for update;
  if not found then raise exception 'Worksheet version not found'; end if;
  if version.status <> 'draft' then raise exception 'Only draft worksheets can be edited'; end if;
  if version.updated_at is distinct from p_expected_updated_at then raise exception 'Draft has changed; reload before saving'; end if;
  if not private.is_staff_for_worksheet(version.worksheet_id) then raise exception 'Forbidden'; end if;

  if exists (
    select 1 from jsonb_to_recordset(p_questions) as item(position integer, question_type text, prompt jsonb, configuration jsonb, maximum_marks numeric, required boolean)
    where position is null or position < 1
      or question_type not in ('multiple_choice', 'multiple_selection', 'true_false', 'short_answer', 'long_answer', 'numeric', 'matching', 'ordering', 'fill_blank', 'dropdown', 'drawing')
      or jsonb_typeof(prompt) <> 'object'
      or jsonb_typeof(coalesce(configuration, '{}'::jsonb)) <> 'object'
      or maximum_marks is null or maximum_marks < 0
  ) then raise exception 'Invalid question payload'; end if;
  if (select count(*) from jsonb_to_recordset(p_questions) as item(position integer))
     <> (select count(distinct position) from jsonb_to_recordset(p_questions) as item(position integer)) then
    raise exception 'Question positions must be unique';
  end if;

  delete from public.worksheet_version_questions where worksheet_version_id = version.id;
  insert into public.worksheet_version_questions (worksheet_version_id, position, question_type, prompt, configuration, maximum_marks, required)
  select version.id, item.position, item.question_type, item.prompt,
         coalesce(item.configuration, '{}'::jsonb), item.maximum_marks, coalesce(item.required, true)
  from jsonb_to_recordset(p_questions) as item(
    position integer, question_type text, prompt jsonb, configuration jsonb, maximum_marks numeric, required boolean
  );
  select coalesce(sum(maximum_marks), 0) into recomputed_marks
  from public.worksheet_version_questions where worksheet_version_id = version.id;
  update public.worksheet_versions set maximum_marks = recomputed_marks where id = version.id returning * into version;
  return version;
end;
$$;

create function public.publish_worksheet_draft(p_worksheet_version_id uuid)
returns public.worksheet_versions
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare version public.worksheet_versions;
declare existing public.worksheet_versions;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  select * into version from public.worksheet_versions where id = p_worksheet_version_id for update;
  if not found or version.status <> 'draft' then raise exception 'Draft worksheet version not found'; end if;
  if not private.is_staff_for_worksheet(version.worksheet_id) then raise exception 'Forbidden'; end if;
  if not exists (select 1 from public.worksheet_version_questions where worksheet_version_id = version.id) then raise exception 'A worksheet must have at least one question'; end if;

  select * into existing from public.worksheet_versions
  where worksheet_id = version.worksheet_id and status = 'published' for update;
  if found then update public.worksheet_versions set status = 'archived' where id = existing.id; end if;
  update public.worksheet_versions
  set status = 'published', published_at = now(), published_by_uid = public.current_firebase_uid()
  where id = version.id returning * into version;
  update public.worksheets set published = true where id = version.worksheet_id;
  insert into public.audit_events (actor_uid, action, entity_type, entity_id, metadata)
  values (public.current_firebase_uid(), 'worksheet_version_published', 'worksheet_version', version.id::text, jsonb_build_object('worksheet_id', version.worksheet_id, 'version_number', version.version_number));
  return version;
end;
$$;

create function public.begin_worksheet_attempt(p_worksheet_version_id uuid)
returns public.worksheet_attempts
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare attempt public.worksheet_attempts;
declare version public.worksheet_versions;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  select version.* into version from public.worksheet_versions version
  join public.worksheets worksheet on worksheet.id = version.worksheet_id
  join public.lessons lesson on lesson.id = worksheet.lesson_id
  join public.course_modules module on module.id = lesson.module_id
  where version.id = p_worksheet_version_id and version.status = 'published'
    and public.is_course_visible(module.course_id);
  if not found then raise exception 'Worksheet version is unavailable'; end if;

  select * into attempt from public.worksheet_attempts
  where worksheet_version_id = version.id and learner_uid = public.current_firebase_uid() and submitted_at is null
  limit 1;
  if found then return attempt; end if;
  insert into public.worksheet_attempts (worksheet_id, worksheet_version_id, learner_uid, last_saved_at)
  values (version.worksheet_id, version.id, public.current_firebase_uid(), now())
  returning * into attempt;
  return attempt;
end;
$$;

create function public.save_worksheet_answer(
  p_attempt_id uuid,
  p_worksheet_version_question_id uuid,
  p_response jsonb,
  p_expected_revision integer
) returns integer
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare current_revision integer;
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  if p_expected_revision < 0 or octet_length(p_response::text) > 20000 then raise exception 'Invalid answer payload'; end if;
  if not exists (
    select 1 from public.worksheet_attempts attempt
    join public.worksheet_version_questions question on question.worksheet_version_id = attempt.worksheet_version_id
    where attempt.id = p_attempt_id and attempt.learner_uid = public.current_firebase_uid()
      and attempt.submitted_at is null and question.id = p_worksheet_version_question_id
  ) then raise exception 'Answer is not writable'; end if;

  select revision into current_revision from public.worksheet_attempt_answers
  where attempt_id = p_attempt_id and worksheet_version_question_id = p_worksheet_version_question_id for update;
  if not found then
    if p_expected_revision <> 0 then raise exception 'Answer has changed; reload before saving'; end if;
    insert into public.worksheet_attempt_answers (attempt_id, worksheet_version_question_id, response)
    values (p_attempt_id, p_worksheet_version_question_id, p_response);
    update public.worksheet_attempts set last_saved_at = now() where id = p_attempt_id;
    return 1;
  end if;
  if current_revision <> p_expected_revision then raise exception 'Answer has changed; reload before saving'; end if;
  update public.worksheet_attempt_answers
  set response = p_response, revision = revision + 1, saved_at = now()
  where attempt_id = p_attempt_id and worksheet_version_question_id = p_worksheet_version_question_id
  returning revision into current_revision;
  update public.worksheet_attempts set last_saved_at = now() where id = p_attempt_id;
  return current_revision;
end;
$$;

create function public.submit_worksheet_attempt(p_attempt_id uuid)
returns table (submission_receipt_id uuid, submitted_at timestamptz)
language plpgsql security definer set search_path = public, private, pg_temp
as $$
declare receipt uuid := gen_random_uuid();
declare submitted timestamptz := now();
begin
  if not public.is_gaabe_firebase_jwt() or public.current_firebase_uid() is null then raise exception 'Unauthenticated'; end if;
  if not exists (
    select 1 from public.worksheet_attempts
    where id = p_attempt_id and learner_uid = public.current_firebase_uid() and submitted_at is null
  ) then raise exception 'Attempt is not submittable'; end if;
  if exists (
    select 1 from public.worksheet_attempts attempt
    join public.worksheet_version_questions question on question.worksheet_version_id = attempt.worksheet_version_id
    where attempt.id = p_attempt_id and question.required
      and not exists (
        select 1 from public.worksheet_attempt_answers answer
        where answer.attempt_id = attempt.id and answer.worksheet_version_question_id = question.id
      )
  ) then raise exception 'Complete required questions before submitting'; end if;
  update public.worksheet_attempts
  set submitted_at = submitted, submission_receipt_id = receipt, last_saved_at = submitted
  where id = p_attempt_id;
  insert into public.audit_events (actor_uid, action, entity_type, entity_id, metadata)
  values (public.current_firebase_uid(), 'worksheet_submitted', 'worksheet_attempt', p_attempt_id::text, jsonb_build_object('receipt_id', receipt));
  return query select receipt, submitted;
end;
$$;

revoke all on function public.create_worksheet_draft(uuid, text, jsonb) from public;
revoke all on function public.replace_worksheet_draft_questions(uuid, timestamptz, jsonb) from public;
revoke all on function public.publish_worksheet_draft(uuid) from public;
revoke all on function public.begin_worksheet_attempt(uuid) from public;
revoke all on function public.save_worksheet_answer(uuid, uuid, jsonb, integer) from public;
revoke all on function public.submit_worksheet_attempt(uuid) from public;
grant execute on function public.create_worksheet_draft(uuid, text, jsonb) to authenticated;
grant execute on function public.replace_worksheet_draft_questions(uuid, timestamptz, jsonb) to authenticated;
grant execute on function public.publish_worksheet_draft(uuid) to authenticated;
grant execute on function public.begin_worksheet_attempt(uuid) to authenticated;
grant execute on function public.save_worksheet_answer(uuid, uuid, jsonb, integer) to authenticated;
grant execute on function public.submit_worksheet_attempt(uuid) to authenticated;

revoke insert, update on public.worksheet_attempts from authenticated;
