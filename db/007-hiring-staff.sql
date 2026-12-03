begin;
alter function public.assessment_staff(uuid,text,jsonb) rename to assessment_workspace_staff;
alter function public.assessment_workspace_staff(uuid,text,jsonb) set schema assessment;

create function public.assessment_staff(actor uuid, action text, body jsonb)
returns jsonb language plpgsql security invoker
set search_path=assessment,pg_catalog as $$
declare
 authentication jsonb;
 result jsonb;
 extra jsonb;
 app applications;
 posting job_postings;
 attempt attempts;
 actor_role text;
 initiator boolean;
 selected_role uuid;
 candidate_key uuid;
 version_key uuid;
 reviewer_key uuid;
 file_kind text;
 choice text;
 duty_type text;
begin
 if action not in ('jobs','job-create','job-apply','job-detail','job-assign','job-feedback','job-file','panel-staff',
   'job-versions','invite','queue','google_claim') then
  if action='create' and body->'test' is distinct from 'true'::jsonb then
   return jsonb_build_object('status',409,'error','Start a live application from a job posting.');
  end if;
  return assessment.assessment_workspace_staff(actor,action,body);
 end if;
 authentication:=assessment.assessment_workspace_staff(actor,
    case when action='google_claim' then 'google_claim' else 'queue' end,body);
 if authentication ? 'error' then return authentication; end if;
 actor_role:=authentication->>'role';
 initiator:=actor_role in ('admin','recruiter') and exists(
  select 1 from google_initiators g join auth.users u on u.id=actor
   where g.linked_user_id=actor and lower(u.email)=g.email);

 if action in ('google_claim','queue') then
  if actor_role='reviewer' then
   select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'posting',a.posting_id,'name',c.name,
     'email',c.email,'role',r.name,'is_test',a.is_test,'created_at',a.created_at,'status',
     case when exists(select 1 from invites v join attempts t on t.invite_id=v.id
       where v.application_id=a.id and t.submitted_at is not null) then 'submitted' else 'assigned' end)
      order by a.created_at desc),'[]') into extra
    from applications a join candidates c on c.id=a.candidate_id join roles r on r.id=a.role_id
     where a.posting_id is not null and exists(select 1 from interview_panel p
       where p.application_id=a.id and p.reviewer_id=actor);
   return authentication||jsonb_build_object('applications',authentication->'applications'||extra);
  end if;
  select coalesce(jsonb_agg(e||jsonb_build_object('posting',a.posting_id)),'[]') into extra
   from jsonb_array_elements(authentication->'applications') e
   join applications a on a.id::text=e->>'id';
  return authentication||jsonb_build_object('applications',extra);
 end if;

 if action='jobs' and initiator then
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'title',r.name,'summary',p.summary,
    'test',p.is_test) order by p.created_at desc),'[]') into result
  from job_postings p join roles r on r.id=p.role_id;
  return jsonb_build_object('jobs',result);
 end if;
 if action='job-versions' and initiator then
  select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'name',a.name,'version',v.version,'test',a.is_test)
    order by a.name,v.version desc),'[]') into result
  from assessments a join assessment_versions v on v.assessment_id=a.id where v.published_at is not null
   and exists(select 1 from sections s where s.version_id=v.id and s.kind='objective')
   and not exists(select 1 from sections s where s.version_id=v.id and s.kind<>'objective');
  return jsonb_build_object('items',result);
 end if;
 if action='panel-staff' and initiator then
  select coalesce(jsonb_agg(jsonb_build_object('id',m.user_id,'email',u.email) order by u.email),'[]') into result
    from staff_memberships m join auth.users u on u.id=m.user_id where m.active;
  return jsonb_build_object('items',result);
 end if;
 if action='job-create' and initiator then
  if length(trim(coalesce(body->>'title',''))) not between 1 and 150
    or length(trim(coalesce(body->>'summary',''))) not between 1 and 6000 then
    return jsonb_build_object('status',400,'error','Enter a job title and description.');
  end if;
  select v.id into version_key from assessment_versions v join assessments a on a.id=v.assessment_id
    where v.id::text=body->>'version' and v.published_at is not null
      and a.is_test=coalesce((body->>'test')::boolean,false)
      and exists(select 1 from sections s where s.version_id=v.id and s.kind='objective')
      and not exists(select 1 from sections s where s.version_id=v.id and s.kind<>'objective');
  if version_key is null then return jsonb_build_object('status',400,'error','Choose a published, aptitude-only assessment.'); end if;
  insert into roles(name) values(trim(body->>'title'))
    on conflict(name) do update set name=excluded.name returning id into selected_role;
  if coalesce((body->>'test')::boolean,false) then
   reviewer_key:=actor;
  else
   select g.linked_user_id into reviewer_key from google_initiators g
    join staff_memberships m on m.user_id=g.linked_user_id and m.active
    where g.email='careers@clientfirst.capital';
   if reviewer_key is null then
    return jsonb_build_object('status',409,'error','The HR owner needs to sign in once before a live posting can be opened.');
   end if;
  end if;
  insert into job_postings(role_id,summary,version_id,owner_id,hr_id,is_test)
   values(selected_role,trim(body->>'summary'),version_key,actor,reviewer_key,coalesce((body->>'test')::boolean,false)) returning * into posting;
  insert into audit_events(actor,action,subject) values(actor,'job.created',posting.id);
  return jsonb_build_object('id',posting.id);
 end if;
 if action='job-apply' and initiator then
  select * into posting from job_postings where id::text=body->>'job';
  if posting.id is null or length(trim(coalesce(body->>'name',''))) not between 1 and 150
    or coalesce(body->>'email','') !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    return jsonb_build_object('status',400,'error','Choose a posting and enter the candidate name and email.');
  end if;
  insert into candidates(name,email) values(trim(body->>'name'),lower(trim(body->>'email')))
    on conflict(email) do update set email=excluded.email returning id into candidate_key;
  insert into applications(role_id,candidate_id,posting_id,is_test)
    values(posting.role_id,candidate_key,posting.id,posting.is_test) returning * into app;
  insert into interview_panel values(app.id,posting.hr_id,'hr');
  insert into audit_events(actor,action,subject) values(actor,'application.created',app.id);
  return jsonb_build_object('id',app.id);
 end if;
 if action='invite' and initiator then
  select p.* into posting from applications a join job_postings p on p.id=a.posting_id
   where a.id::text=body->>'application';
  if posting.id is not null then body:=body||jsonb_build_object('version',posting.version_id); end if;
  return assessment.assessment_workspace_staff(actor,action,body);
 end if;

 select a.* into app from applications a where a.id::text=body->>'application' and a.posting_id is not null
    and (initiator or exists(select 1 from interview_panel p where p.application_id=a.id and p.reviewer_id=actor))
    for update of a;
 if app.id is null then return jsonb_build_object('status',404,'error','Application unavailable.'); end if;
 if action='job-assign' and initiator then
   select user_id into reviewer_key from staff_memberships where active and user_id::text=body->>'reviewer';
   if reviewer_key is null then return jsonb_build_object('status',400,'error','Choose an active staff member.'); end if;
   insert into interview_panel values(app.id,reviewer_key,'interviewer') on conflict do nothing;
   insert into audit_events(actor,action,subject) values(actor,'interview.assigned',app.id);
   return jsonb_build_object('id',app.id);
 end if;
 if action='job-detail' then
  select jsonb_build_object('id',a.id,'name',c.name,'email',c.email,'title',r.name,'summary',p.summary,
   'test',a.is_test,'canManage',initiator,'duties',coalesce((select jsonb_agg(ip.duty order by ip.duty)
    from interview_panel ip where ip.application_id=a.id and ip.reviewer_id=actor),'[]'),
   'panel',coalesce((select jsonb_agg(jsonb_build_object('email',u.email,'duty',ip.duty) order by ip.duty,u.email)
    from interview_panel ip join auth.users u on u.id=ip.reviewer_id
    where ip.application_id=a.id and (initiator or ip.reviewer_id=actor)),'[]'),
   'attempts',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'submitted',t.submitted_at,
    'started',t.started_at,'invite',v.id,'revoked',v.revoked_at,'expires',v.expires_at,
    'score',(select jsonb_build_object('correct',ar.correct,'possible',ar.possible) from attempt_results ar
      where ar.attempt_id=t.id order by ar.revision desc limit 1),
    'profile',(select jsonb_build_object('name',ci.full_name,'location',ci.location,'experience',ci.experience,
      'notice',ci.notice_period,'licence',ci.licence)||
      case when initiator then jsonb_build_object('phone',ci.phone,'dob',ci.dob,'marital',ci.marital_status,
      'gender',ci.gender,'references',ci.references_json) else '{}'::jsonb end
      from candidate_intake ci where ci.attempt_id=t.id and (initiator or t.submitted_at is not null)),
    'disc',case when initiator then (select to_jsonb(cd)-'attempt_id'-'created_at' from candidate_disc cd
      where cd.attempt_id=t.id) end,
    'resume',exists(select 1 from candidate_files f where f.attempt_id=t.id and f.kind='resume')
      and (initiator or t.submitted_at is not null),
    'feedback',coalesce((select jsonb_agg(jsonb_build_object('email',u.email,'duty',f.duty,
      'notes',f.notes,'recommendation',f.recommendation,'at',f.recorded_at) order by f.duty,f.recorded_at)
      from interview_feedback f join auth.users u on u.id=f.reviewer_id
      where f.attempt_id=t.id and f.application_id=a.id and (initiator or f.reviewer_id=actor)),'[]'))
      order by v.created_at desc)
    from invites v left join attempts t on t.invite_id=v.id where v.application_id=a.id),'[]'))
    into result from applications a join candidates c on c.id=a.candidate_id join roles r on r.id=a.role_id
      join job_postings p on p.id=a.posting_id where a.id=app.id;
  return result;
 end if;
 select t.* into attempt from attempts t join invites v on v.id=t.invite_id
  where t.id::text=body->>'attempt' and v.application_id=app.id and (initiator or t.submitted_at is not null);
 if attempt.id is null then return jsonb_build_object('status',404,'error','Attempt unavailable.'); end if;
 if action='job-file' then
  file_kind:=body->>'kind';
  if file_kind='disc' and not initiator then
    return jsonb_build_object('status',403,'error','DISC evidence is limited to hiring initiators.');
  end if;
  select jsonb_build_object('file',encode(f.bytes,'base64'),'mime',f.mime) into result
    from candidate_files f where f.attempt_id=attempt.id and f.kind=file_kind;
  if result is null then return jsonb_build_object('status',404,'error','Attachment unavailable.'); end if;
  insert into audit_events(actor,action,subject) values(actor,'attachment.downloaded',attempt.id);
  return result;
 end if;
 if action='job-feedback' and attempt.submitted_at is not null then
  choice:=body->>'recommendation'; duty_type:=body->>'duty';
  if choice not in ('yes','no') or length(trim(coalesce(body->>'notes',''))) not between 1 and 5000
   or not exists(select 1 from interview_panel ip where ip.application_id=app.id and ip.reviewer_id=actor and ip.duty=duty_type)
  then return jsonb_build_object('status',403,'error','An assigned role, written feedback and a Yes or No are required.'); end if;
  insert into interview_feedback(application_id,reviewer_id,duty,attempt_id,recommendation,notes)
    values(app.id,actor,duty_type,attempt.id,choice,trim(body->>'notes'))
    on conflict(application_id,reviewer_id,duty,attempt_id) do update set
      recommendation=excluded.recommendation,notes=excluded.notes,recorded_at=clock_timestamp();
  insert into audit_events(actor,action,subject) values(actor,'interview.feedback_saved',attempt.id);
  return jsonb_build_object('saved',true);
 end if;
 return jsonb_build_object('status',403,'error','This action is unavailable for your role.');
end $$;
revoke all on function public.assessment_staff(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.assessment_staff(uuid,text,jsonb) to service_role;
commit;
