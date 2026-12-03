begin;
create table assessment.pending_interviewers(
 application_id uuid not null references assessment.applications,
 email text not null,
 assigned_by uuid not null references assessment.staff_memberships,
 linked_at timestamptz,
 primary key(application_id,email)
);
alter table assessment.pending_interviewers enable row level security;
grant select,insert,update on assessment.pending_interviewers to service_role;
create index pending_interviewers_email on assessment.pending_interviewers(email) where linked_at is null;

alter function public.assessment_staff(uuid,text,jsonb) rename to assessment_hiring_staff;
alter function public.assessment_hiring_staff(uuid,text,jsonb) set schema assessment;
create function public.assessment_staff(actor uuid, action text, body jsonb)
returns jsonb language plpgsql security invoker set search_path=assessment,pg_catalog as $$
declare
 result jsonb;
 app_id uuid;
 attempt_key uuid;
 configured_email text;
 target uuid;
 row_data record;
 enriched jsonb;
 attachment jsonb;
begin
 if action not in ('google_claim','job-detail','job-file','job-assign-email') then
  return assessment.assessment_hiring_staff(actor,action,body);
 end if;
 if action='google_claim' then
  result:=assessment.assessment_hiring_staff(actor,action,body);
  if result ? 'error' then return result; end if;
  select lower(email) into configured_email from auth.users where id=actor;
  for row_data in select p.application_id from pending_interviewers p
    where p.email=configured_email and linked_at is null for update loop
   insert into interview_panel values(row_data.application_id,actor,'interviewer') on conflict do nothing;
   update pending_interviewers set linked_at=clock_timestamp()
    where application_id=row_data.application_id and email=configured_email;
   insert into audit_events(actor,action,subject) values(actor,'interview.assignment_linked',row_data.application_id);
  end loop;
  return assessment.assessment_hiring_staff(actor,'queue',body);
 end if;
 if action='job-file' and body->>'kind' is distinct from 'disc' then
  return assessment.assessment_hiring_staff(actor,action,body);
 end if;
 result:=assessment.assessment_hiring_staff(actor,'job-detail',body);
 if result ? 'error' then return result; end if;
 app_id:=(result->>'id')::uuid;
 if action='job-assign-email' then
  if result->'canManage' is distinct from 'true'::jsonb then
   return jsonb_build_object('status',403,'error','Only hiring initiators can assign interviewers.');
  end if;
  configured_email:=lower(trim(coalesce(body->>'email','')));
  if configured_email !~ '^[a-z0-9._%+-]+@clientfirst[.]capital$' then
   return jsonb_build_object('status',400,'error','Enter a primary Client First Workspace email.');
  end if;
  select u.id into target from auth.users u join staff_memberships m on m.user_id=u.id and m.active
   where lower(u.email)=configured_email;
  if target is not null then
   return assessment.assessment_hiring_staff(actor,'job-assign',body||jsonb_build_object('reviewer',target));
  end if;
  insert into pending_interviewers(application_id,email,assigned_by) values(app_id,configured_email,actor)
   on conflict(application_id,email) do update set linked_at=null,assigned_by=excluded.assigned_by;
  insert into audit_events(actor,action,subject) values(actor,'interview.assignment_pending',app_id);
  return jsonb_build_object('pending',true);
 end if;
 if action='job-file' then
  if result->'canManage'='true'::jsonb then return assessment.assessment_hiring_staff(actor,action,body); end if;
  select t.id into attempt_key from attempts t join invites v on v.id=t.invite_id
   where v.application_id=app_id and t.id::text=body->>'attempt' and t.submitted_at is not null;
  select jsonb_build_object('file',encode(bytes,'base64'),'mime',mime) into attachment
    from candidate_files where attempt_id=attempt_key and kind='disc';
  if attachment is null then return jsonb_build_object('status',404,'error','Screenshot unavailable.'); end if;
  insert into audit_events(actor,action,subject) values(actor,'attachment.downloaded',attempt_key);
  return attachment;
 end if;
 select coalesce(jsonb_agg(entry||jsonb_build_object(
   'disc',case when entry->>'submitted' is not null then
     (select jsonb_build_object('d',d.d,'i',d.i,'s',d.s,'c',d.c) from candidate_disc d
      where d.attempt_id::text=entry->>'id') else entry->'disc' end,
   'focusEvents',case when entry->>'submitted' is not null then
    (select jsonb_build_object(
      'tabHidden',count(*) filter(where e.kind='tab_hidden'),
      'fullscreenExit',count(*) filter(where e.kind='fullscreen_exit'))
     from exam_events e where e.attempt_id::text=entry->>'id') end
 ) order by ord),'[]') into enriched
 from jsonb_array_elements(result->'attempts') with ordinality as rows(entry,ord);
 result:=result||jsonb_build_object('attempts',enriched);
 if result->'canManage'='true'::jsonb then
  select coalesce(jsonb_agg(email order by email),'[]') into enriched from pending_interviewers
    where application_id=app_id and linked_at is null;
  result:=result||jsonb_build_object('pendingInterviewers',enriched);
 end if;
 return result;
end $$;
revoke all on function public.assessment_staff(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.assessment_staff(uuid,text,jsonb) to service_role;
commit;
