begin;

create schema assessment;
revoke all on schema assessment from public, anon, authenticated;
grant usage on schema assessment to service_role;
set local search_path = assessment, public;

create table roles (
  id uuid primary key default gen_random_uuid(), name text not null unique
);
create table candidates (
  id uuid primary key default gen_random_uuid(),
  email text not null unique check (email = lower(email)), name text not null
);
create table staff_memberships (
  user_id uuid primary key references auth.users(id),
  role text not null check (role in ('admin','recruiter','reviewer')),
  active boolean not null default true
);
create table applications (
  id uuid primary key default gen_random_uuid(),
  role_id uuid not null references roles, candidate_id uuid not null references candidates,
  reviewer_id uuid references staff_memberships, is_test boolean not null default false,
  created_at timestamptz not null default now()
);
create table assessments (
  id uuid primary key default gen_random_uuid(), name text not null,
  is_test boolean not null default false, unique (name, is_test)
);
create table assessment_versions (
  id uuid primary key default gen_random_uuid(),
  assessment_id uuid not null references assessments,
  version int not null check (version > 0), published_at timestamptz,
  unique (assessment_id, version)
);
create table sections (
  id uuid primary key default gen_random_uuid(),
  version_id uuid not null references assessment_versions,
  position int not null, title text not null, instructions text not null default '',
  seconds int not null check (seconds between 30 and 7200),
  kind text not null check (kind in ('objective','disc')),
  unique (version_id, position)
);
create table questions (
  id uuid primary key default gen_random_uuid(), section_id uuid not null references sections,
  position int not null, prompt text not null,
  options text[] not null check (cardinality(options) between 2 and 8),
  unique (section_id, position)
);
create table scoring_keys (
  question_id uuid primary key references questions on delete cascade,
  correct_index int, traits text[],
  check ((correct_index is null) <> (traits is null))
);
create table invites (
  id uuid primary key default gen_random_uuid(), application_id uuid not null references applications,
  version_id uuid not null references assessment_versions,
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  issued_by uuid not null references staff_memberships,
  expires_at timestamptz not null, redeemed_at timestamptz, revoked_at timestamptz,
  retake_reason text, created_at timestamptz not null default now()
);
create table attempts (
  id uuid primary key default gen_random_uuid(), invite_id uuid not null unique references invites,
  session_hash text not null unique check (session_hash ~ '^[0-9a-f]{64}$'),
  started_at timestamptz not null default now(), submitted_at timestamptz
);
create table attempt_sections (
  attempt_id uuid not null references attempts, section_id uuid not null references sections,
  opened_at timestamptz not null default clock_timestamp(), deadline timestamptz not null,
  closed_at timestamptz, primary key (attempt_id, section_id)
);
create table responses (
  attempt_id uuid not null references attempts, question_id uuid not null references questions,
  answer_index int not null check (answer_index >= 0),
  updated_at timestamptz not null default clock_timestamp(), primary key (attempt_id, question_id)
);
create table attempt_results (
  attempt_id uuid not null references attempts, revision int not null,
  correct int not null, possible int not null, disc jsonb not null,
  scored_at timestamptz not null default now(), primary key (attempt_id, revision)
);
create table section_results (
  attempt_id uuid not null, revision int not null, section_id uuid not null references sections,
  correct int, possible int, disc jsonb,
  primary key (attempt_id, revision, section_id),
  foreign key (attempt_id, revision) references attempt_results
);
create table application_reviews (
  id uuid primary key default gen_random_uuid(), application_id uuid not null references applications,
  attempt_id uuid not null, revision int not null,
  foreign key (attempt_id, revision) references attempt_results,
  reviewer_id uuid not null references staff_memberships,
  decision text not null check (decision in ('advance','hold','decline')),
  rationale text not null check (length(trim(rationale)) > 0),
  created_at timestamptz not null default now()
);
create table audit_events (
  id bigint generated always as identity primary key, actor uuid references staff_memberships,
  action text not null, subject uuid, created_at timestamptz not null default now()
);

create index applications_reviewer_idx on applications(reviewer_id, created_at desc);
create index applications_candidate_idx on applications(candidate_id);
create index applications_role_idx on applications(role_id);
create index invites_application_idx on invites(application_id, created_at desc);
create index reviews_application_idx on application_reviews(application_id, created_at desc);

do $$
declare item record;
begin
  for item in select tablename from pg_tables where schemaname = 'assessment' loop
    execute format('alter table assessment.%I enable row level security', item.tablename);
  end loop;
end $$;

-- The app uses fixed question and option positions, frozen on publication.
create function guard_content() returns trigger language plpgsql
set search_path = assessment, pg_catalog as $$
declare payload jsonb; version_key uuid;
begin
  payload := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
  if tg_table_name = 'assessment_versions' then
    if old.published_at is not null then raise exception 'Published version is frozen'; end if;
  else
    case tg_table_name
      when 'sections' then version_key := (payload->>'version_id')::uuid;
      when 'questions' then
        select version_id into version_key from sections where id = (payload->>'section_id')::uuid;
      when 'scoring_keys' then
        select s.version_id into version_key from questions q join sections s on s.id=q.section_id
          where q.id=(payload->>'question_id')::uuid;
    end case;
    if exists (select 1 from assessment_versions where id=version_key and published_at is not null)
    then raise exception 'Published version is frozen'; end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;
create trigger freeze_version before update or delete on assessment_versions for each row execute function guard_content();
create trigger freeze_sections before insert or update or delete on sections for each row execute function guard_content();
create trigger freeze_questions before insert or update or delete on questions for each row execute function guard_content();
create trigger freeze_keys before insert or update or delete on scoring_keys for each row execute function guard_content();

commit;
