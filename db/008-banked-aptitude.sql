begin;
set local search_path=assessment,public;

create table exam_banks (
 version_id uuid primary key references assessment_versions
);
create table exam_question_tags (
 question_id uuid primary key references questions,
 subject text not null check(subject in ('math','reasoning','english')),
 difficulty text not null check(difficulty in ('easy','medium','hard'))
);
create table exam_sessions (
 attempt_id uuid primary key references attempts,
 section_id uuid not null references sections,
 deadline timestamptz not null, closed_at timestamptz
);
create table exam_questions (
 attempt_id uuid not null references exam_sessions,
 question_id uuid not null references questions,
 position int not null check(position between 1 and 15),
 primary key(attempt_id,question_id), unique(attempt_id,position)
);
create table exam_events (
 attempt_id uuid not null references exam_sessions,
 kind text not null check(kind in ('tab_hidden','fullscreen_exit')),
 recorded_at timestamptz not null default clock_timestamp(),
 primary key(attempt_id,recorded_at,kind)
);
alter table exam_banks enable row level security;
alter table exam_question_tags enable row level security;
alter table exam_sessions enable row level security;
alter table exam_questions enable row level security;
alter table exam_events enable row level security;
grant select on exam_banks,exam_question_tags,exam_sessions,exam_questions,exam_events to service_role;
grant insert,update on exam_sessions to service_role;
grant insert on exam_questions,exam_events to service_role;

create function assessment.intake_field_errors(action text, form jsonb) returns jsonb
language plpgsql security invoker set search_path=pg_catalog as $$
declare
 errors jsonb:='{}';
 field text;
 number_text text;
 date_text text;
 n int;
 ref jsonb;
 new_date date;
 today date:=(clock_timestamp() at time zone 'Asia/Dubai')::date;
begin
 if action='save-profile' then
  foreach field in array array['name','location','experience','notice'] loop
   if length(trim(coalesce(form->>field,''))) not between 1 and (case when field='experience' then 1500 else 150 end) then
    errors:=errors||jsonb_build_object(field,'Complete this field within its length limit.');
   end if;
  end loop;
  date_text:=coalesce(form->>'dob','');
  if date_text ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
   begin new_date:=date_text::date; exception when datetime_field_overflow or invalid_datetime_format then new_date:=null; end;
  end if;
  if new_date is null or new_date>today or new_date<today-interval '120 years' then
   errors:=errors||jsonb_build_object('dob','Enter a valid date of birth. It cannot be in the future.');
  end if;
  number_text:=coalesce(form->>'phone','');
  if number_text !~ '^\+?[0-9]{7,15}$' then
   errors:=errors||jsonb_build_object('phone','Enter 7 to 15 digits, optionally starting with +.');
  end if;
  foreach field in array array['gender','marital','licence'] loop
   if (field='gender' and coalesce(form->>field,'') not in ('woman','man','self-described','prefer not to say'))
    or (field='marital' and coalesce(form->>field,'') not in ('married','not married','prefer not to say'))
    or (field='licence' and coalesce(form->>field,'') not in ('yes','no','prefer not to say')) then
     errors:=errors||jsonb_build_object(field,'Select an option.');
   end if;
  end loop;
  for n in 0..2 loop
   ref:=form->'references'->n;
   if length(trim(coalesce(ref->>'name',''))) not between 1 and 150 then
    errors:=errors||jsonb_build_object('refName'||(n+1),'Enter this manager’s full name.');
   end if;
   if coalesce(ref->>'mobile','') !~ '^\+?[0-9]{7,15}$' then
    errors:=errors||jsonb_build_object('refMobile'||(n+1),'Enter 7 to 15 digits, optionally starting with +.');
   end if;
  end loop;
  if form->'referenceConsent' is distinct from 'true'::jsonb then
   errors:=errors||jsonb_build_object('referenceConsent','Confirm permission to share these contacts.');
  end if;
 elsif action='save-disc' then
   foreach field in array array['d','i','s','c'] loop
    if coalesce(form->>field,'') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$'
      or (form->>field)::numeric not between 0 and 100 then
     errors:=errors||jsonb_build_object(field,'Enter a score from 0 to 100.');
    end if;
   end loop;
 end if;
 return errors;
end $$;
revoke all on function assessment.intake_field_errors(text,jsonb) from public;
grant execute on function assessment.intake_field_errors(text,jsonb) to service_role;

create function assessment.run_banked_exam(action text, attempt_key uuid, version_key uuid, data jsonb)
returns jsonb language plpgsql security invoker set search_path=assessment,pg_catalog as $$
declare
 s sections;
 timer exam_sessions;
 stored attempts;
 result jsonb;
 key_id uuid;
 choice int;
 event_kind text;
 now_time timestamptz;
begin
 select * into stored from attempts where id=attempt_key for update;
 if stored.submitted_at is not null then
  return jsonb_build_object('state','submitted','receipt',attempt_key,'submittedAt',stored.submitted_at);
 end if;
 select * into s from sections where version_id=version_key order by position limit 1;
 select * into timer from exam_sessions where attempt_id=attempt_key;
 now_time:=clock_timestamp();

 if action='begin' and timer.attempt_id is null then
  if s.id::text is distinct from data->>'section' then return jsonb_build_object('status',409,'error','Refresh the assessment.'); end if;
  insert into exam_sessions values(attempt_key,s.id,now_time+make_interval(secs=>s.seconds),null)
    returning * into timer;
  insert into exam_questions(attempt_id,question_id,position)
  with ranked as (
   select q.id,t.subject,t.difficulty,
    row_number() over(partition by t.subject,t.difficulty order by random()) as tier_rank
   from questions q join exam_question_tags t on t.question_id=q.id where q.section_id=s.id
  ), pick as (
   select id from ranked where tier_rank<=case difficulty when 'hard' then 1 else 2 end
  )
  select attempt_key,id,row_number() over(order by random()) from pick;
  if (select count(*) from exam_questions where attempt_id=attempt_key)<>15 then
   raise exception 'Question bank has insufficient questions for the configured mix';
  end if;
 end if;
 if timer.attempt_id is null then
  if action not in ('state','begin') then
   return jsonb_build_object('status',409,'error','Start Aptitude before answering.');
  end if;
  return jsonb_build_object('state','between','section',s.id,'title',s.title,'instructions',s.instructions,
   'seconds',s.seconds,'monitored',true);
 end if;
 if timer.closed_at is null and (now_time>=timer.deadline or action='close') then
  update exam_sessions set closed_at=least(now_time,timer.deadline) where attempt_id=attempt_key returning * into timer;
 end if;
 if action='answer' then
   if timer.closed_at is not null then return jsonb_build_object('status',409,'error','The section is closed.'); end if;
   select q.id into key_id from exam_questions x join questions q on q.id=x.question_id
    where x.attempt_id=attempt_key and q.id::text=data->>'question'
     and jsonb_typeof(data->'answer')='number' and data->>'answer' ~ '^[0-7]$'
     and (data->>'answer')::int<cardinality(q.options);
   if key_id is null then return jsonb_build_object('status',400,'error','Choose a valid answer.'); end if;
   choice:=(data->>'answer')::int;
   insert into responses(attempt_id,question_id,answer_index) values(attempt_key,key_id,choice)
    on conflict(attempt_id,question_id) do update set answer_index=excluded.answer_index,updated_at=clock_timestamp();
   return jsonb_build_object('saved',true);
 elsif action='exam-event' then
   event_kind:=data->>'kind';
   if timer.closed_at is null and event_kind in ('tab_hidden','fullscreen_exit')
    and (select count(*) from exam_events where attempt_id=attempt_key)<100
    and not exists(select 1 from exam_events where attempt_id=attempt_key and kind=event_kind
      and recorded_at>now_time-interval '2 seconds') then
     insert into exam_events values(attempt_key,event_kind,now_time);
   end if;
   return jsonb_build_object('saved',true);
 elsif action='submit' and timer.closed_at is not null then
   insert into attempt_results(attempt_id,revision,correct,possible,disc)
    select attempt_key,1,count(*) filter(where r.answer_index=k.correct_index),count(*),'{}'
    from exam_questions x join scoring_keys k on k.question_id=x.question_id
     left join responses r on r.attempt_id=x.attempt_id and r.question_id=x.question_id
     where x.attempt_id=attempt_key;
   insert into section_results(attempt_id,revision,section_id,correct,possible)
    select attempt_key,1,s.id,correct,possible from attempt_results where attempt_id=attempt_key and revision=1;
   update attempts set submitted_at=clock_timestamp() where id=attempt_key returning * into stored;
   return jsonb_build_object('state','submitted','receipt',attempt_key,'submittedAt',stored.submitted_at);
 elsif action='submit' then return jsonb_build_object('status',409,'error','Finish Aptitude before submitting.');
 end if;
 if timer.closed_at is not null then return jsonb_build_object('state','ready'); end if;
 select jsonb_agg(jsonb_build_object('id',q.id,'prompt',q.prompt,'options',q.options,'answer',r.answer_index)
   order by x.position) into result
  from exam_questions x join questions q on q.id=x.question_id
   left join responses r on r.attempt_id=x.attempt_id and r.question_id=x.question_id where x.attempt_id=attempt_key;
 return jsonb_build_object('state','active','section',s.id,'title',s.title,'instructions',s.instructions,
  'due',timer.deadline,'serverTime',clock_timestamp(),'questions',result,'monitored',true);
end $$;
revoke all on function assessment.run_banked_exam(text,uuid,uuid,jsonb) from public;
grant execute on function assessment.run_banked_exam(text,uuid,uuid,jsonb) to service_role;

alter function public.assessment_candidate(text,text,jsonb) rename to assessment_candidate_intake;
alter function public.assessment_candidate_intake(text,text,jsonb) set schema assessment;
create function public.assessment_candidate(action text, credential text, body jsonb)
returns jsonb language plpgsql security invoker set search_path=assessment,pg_catalog as $$
declare
 t attempts;
 v uuid;
 effective_credential text;
 result jsonb;
 errors jsonb;
 file_kind text;
begin
 effective_credential:=case when action='redeem' then body->>'session_hash' else credential end;
 if action in ('save-profile','save-disc') then
   errors:=assessment.intake_field_errors(action,body);
   if errors<>'{}' then return jsonb_build_object('status',422,'error','Check the highlighted fields.','fields',errors); end if;
   file_kind:=case when action='save-profile' then 'resume' else 'disc' end;
   if not exists(select 1 from attempts a join candidate_files f on f.attempt_id=a.id
      where a.session_hash=effective_credential and f.kind=file_kind) then
    return jsonb_build_object('status',422,'error','Add the required attachment.','fields',
     jsonb_build_object('attachment','Add the required file.'));
   end if;
 end if;
 if action in ('redeem','save-disc','save-profile','upload') then
   result:=assessment.assessment_candidate_intake(action,credential,body);
   if result ? 'error' or action in ('upload','save-profile') then return result; end if;
   action:='state';
 end if;
 select a.* into t from attempts a join invites i on i.id=a.invite_id
  where a.session_hash=effective_credential and i.revoked_at is null
  and a.started_at>clock_timestamp()-interval '7 days' for update of a;
 if t.id is not null and exists(select 1 from candidate_disc d where d.attempt_id=t.id)
    and exists(select 1 from candidate_intake ci where ci.attempt_id=t.id) then
   select i.version_id into v from invites i join exam_banks b on b.version_id=i.version_id where i.id=t.invite_id;
   if v is not null then return assessment.run_banked_exam(action,t.id,v,body); end if;
 end if;
 return coalesce(result,assessment.assessment_candidate_intake(action,effective_credential,body));
end $$;
revoke all on function public.assessment_candidate(text,text,jsonb) from public,anon,authenticated;
grant execute on function public.assessment_candidate(text,text,jsonb) to service_role;
commit;
