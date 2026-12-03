begin;
set local search_path=assessment,public;

create table job_postings (
 id uuid primary key default gen_random_uuid(), role_id uuid not null references roles,
 summary text not null check(length(trim(summary)) between 1 and 6000),
 version_id uuid not null references assessment_versions,
 owner_id uuid not null references staff_memberships, hr_id uuid not null references staff_memberships,
 is_test boolean not null default false,
 created_at timestamptz not null default now()
);
alter table applications add column posting_id uuid references job_postings;
create index applications_posting_idx on applications(posting_id);

create table interview_panel (
 application_id uuid not null references applications,
 reviewer_id uuid not null references staff_memberships,
 duty text not null check(duty in ('hr','interviewer')),
 primary key(application_id,reviewer_id,duty)
);
create index interview_panel_reviewer_idx on interview_panel(reviewer_id,application_id);
create table interview_feedback (
 application_id uuid not null, reviewer_id uuid not null, duty text not null,
 attempt_id uuid not null references attempts,
 recommendation text not null check(recommendation in ('yes','no')),
 notes text not null check(length(trim(notes)) between 1 and 5000),
 recorded_at timestamptz not null default clock_timestamp(),
 primary key(application_id,reviewer_id,duty,attempt_id),
 foreign key(application_id,reviewer_id,duty) references interview_panel
);
create table candidate_intake (
 attempt_id uuid primary key references attempts,
 full_name text not null, phone text not null, location text not null,
 experience text not null, notice_period text not null,
 dob date not null, gender text not null, marital_status text not null, licence text not null,
 references_json jsonb not null, created_at timestamptz not null default now()
);
create table candidate_disc (
 attempt_id uuid primary key references attempts,
 d numeric not null check(d between 0 and 100), i numeric not null check(i between 0 and 100),
 s numeric not null check(s between 0 and 100), c numeric not null check(c between 0 and 100),
 created_at timestamptz not null default now()
);
-- Small private attachments stay behind the same per-attempt authorization as their records.
create table candidate_files (
 attempt_id uuid not null references attempts,
 kind text not null check(kind in ('resume','disc')),
 mime text not null check(mime in ('application/pdf','image/png','image/jpeg','image/webp')),
 bytes bytea not null check(octet_length(bytes) between 16 and 1200000),
 primary key(attempt_id,kind)
);
alter table job_postings enable row level security;
alter table interview_panel enable row level security;
alter table interview_feedback enable row level security;
alter table candidate_intake enable row level security;
alter table candidate_disc enable row level security;
alter table candidate_files enable row level security;
grant select,insert on job_postings,interview_panel,interview_feedback,candidate_intake,candidate_disc,candidate_files to service_role;
grant update on interview_feedback,candidate_files to service_role;

alter function public.assessment_candidate(text,text,jsonb) rename to assessment_candidate_core;
alter function public.assessment_candidate_core(text,text,jsonb) set schema assessment;

create function public.assessment_candidate(action text, credential text, body jsonb)
returns jsonb language plpgsql security invoker
set search_path=assessment,pg_catalog as $$
declare
 result jsonb;
 attempt attempts;
 application applications;
 candidate candidates;
 item jsonb;
 raw_file bytea;
 file_kind text;
 file_mime text;
 file_header text;
 field_name text;
 stage text;
begin
 if action='redeem' then
   result:=assessment.assessment_candidate_core(action,credential,body);
   if result ? 'error' then return result; end if;
   credential:=body->>'session_hash';
   action:='state';
 end if;
 select t.* into attempt from attempts t join invites v on v.id=t.invite_id
  where t.session_hash=credential and v.revoked_at is null
    and t.started_at>clock_timestamp()-interval '7 days' for update of t;
 if attempt.id is null then
  return jsonb_build_object('status',401,'error','Open your invitation link to continue.');
 end if;
 select a.* into application from applications a join invites v on v.application_id=a.id where v.id=attempt.invite_id;
 if application.posting_id is null or attempt.submitted_at is not null then
  return assessment.assessment_candidate_core(action,credential,body);
 end if;
 stage:=case when not exists(select 1 from candidate_intake where attempt_id=attempt.id) then 'profile'
   when not exists(select 1 from candidate_disc where attempt_id=attempt.id) then 'external-disc' else 'aptitude' end;

 if action='upload' then
   file_kind:=body->>'kind'; file_mime:=body->>'mime';
   if not ((file_kind='resume' and stage='profile' and file_mime='application/pdf') or
     (file_kind='disc' and stage='external-disc' and file_mime in ('image/png','image/jpeg','image/webp')))
     or length(coalesce(body->>'data','')) not between 24 and 1600000 then
     return jsonb_build_object('status',400,'error','Upload a supported file no larger than 1.2 MB.');
   end if;
   raw_file:=decode(body->>'data','base64');
   file_header:=encode(substring(raw_file from 1 for 12),'hex');
   if (file_mime='application/pdf' and file_header not like '255044462d%')
     or (file_mime='image/png' and file_header not like '89504e470d0a1a0a%')
     or (file_mime='image/jpeg' and file_header not like 'ffd8ff%')
     or (file_mime='image/webp' and file_header not like '52494646________57454250') then
     return jsonb_build_object('status',400,'error','The file content does not match the selected file type.');
   end if;
   insert into candidate_files(attempt_id,kind,mime,bytes) values(attempt.id,file_kind,file_mime,raw_file)
    on conflict(attempt_id,kind) do update set mime=excluded.mime,bytes=excluded.bytes;
   return jsonb_build_object('saved',true);
 end if;

 if action='save-profile' and stage='profile' then
   foreach field_name in array array['name','phone','location','experience','notice','dob'] loop
     if length(trim(coalesce(body->>field_name,''))) not between 1 and 1500 then
       return jsonb_build_object('status',400,'error','Complete the required candidate details.');
     end if;
   end loop;
   if body->>'phone' !~ '^[+0-9 ()-]{7,30}$'
    or body->>'dob' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
    or (body->>'dob')::date not between current_date-interval '120 years' and current_date
    or body->>'gender' not in ('woman','man','self-described','prefer not to say')
    or body->>'marital' not in ('married','not married','prefer not to say')
    or body->>'licence' not in ('yes','no','prefer not to say')
    or not exists(select 1 from candidate_files where attempt_id=attempt.id and kind='resume') then
     return jsonb_build_object('status',400,'error','Check the candidate details and attach a PDF résumé.');
   end if;
   if jsonb_typeof(body->'references') is distinct from 'array' then
    return jsonb_build_object('status',400,'error','Add three manager references.');
   end if;
   if jsonb_array_length(body->'references')<>3 or body->'referenceConsent' is distinct from 'true'::jsonb then
    return jsonb_build_object('status',400,'error','Add three manager references and confirm permission to share their numbers.');
   end if;
   for item in select value from jsonb_array_elements(body->'references') loop
    if length(trim(coalesce(item->>'name',''))) not between 1 and 150 or coalesce(item->>'mobile','') !~ '^[+0-9 ()-]{7,30}$' then
      return jsonb_build_object('status',400,'error','Enter each manager’s name and mobile number.');
    end if;
   end loop;
   insert into candidate_intake(attempt_id,full_name,phone,location,experience,notice_period,dob,gender,marital_status,licence,references_json)
    values(attempt.id,trim(body->>'name'),trim(body->>'phone'),trim(body->>'location'),trim(body->>'experience'),
      trim(body->>'notice'),(body->>'dob')::date,body->>'gender',body->>'marital',body->>'licence',body->'references');
   stage:='external-disc';
 elsif action='save-disc' and stage='external-disc' then
   foreach field_name in array array['d','i','s','c'] loop
    if coalesce(body->>field_name,'') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$'
      or (body->>field_name)::numeric not between 0 and 100 then
     return jsonb_build_object('status',400,'error','Enter each displayed DISC score between 0 and 100.');
    end if;
   end loop;
   if not exists(select 1 from candidate_files where attempt_id=attempt.id and kind='disc') then
    return jsonb_build_object('status',400,'error','Upload your DISC results screenshot first.');
   end if;
   insert into candidate_disc values(attempt.id,(body->>'d')::numeric,(body->>'i')::numeric,
     (body->>'s')::numeric,(body->>'c')::numeric);
   return assessment.assessment_candidate_core('state',credential,'{}');
 end if;
 if stage='aptitude' then
   if action in ('save-profile','save-disc') then action:='state'; end if;
   return assessment.assessment_candidate_core(action,credential,body);
 end if;
 if action not in ('state','save-profile','save-disc') then
  return jsonb_build_object('status',409,'error','Complete your details and DISC before starting Aptitude.');
 end if;
 select * into candidate from candidates where id=application.candidate_id;
 return jsonb_build_object('state',stage,'name',candidate.name,'email',candidate.email,
   'uploaded',exists(select 1 from candidate_files where attempt_id=attempt.id and
     kind=case when stage='profile' then 'resume' else 'disc' end));
end $$;
revoke all on function public.assessment_candidate(text,text,jsonb) from public,anon,authenticated;
grant execute on function public.assessment_candidate(text,text,jsonb) to service_role;

commit;
