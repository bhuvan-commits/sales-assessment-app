begin;

alter table assessment.applications
 add column interview_status text check (interview_status in ('interviewing','hr_review','closed')),
 add column interview_status_at timestamptz,
 add column interview_close_reason text check (length(interview_close_reason) between 1 and 5000);
create index applications_hr_review_idx
 on assessment.applications(posting_id,interview_status_at desc)
 where interview_status='hr_review';

alter function public.assessment_staff(uuid,text,jsonb) rename to assessment_posting_staff;
alter function public.assessment_posting_staff(uuid,text,jsonb) set schema assessment;

create function public.assessment_staff(actor uuid, action text, body jsonb)
returns jsonb language plpgsql security invoker set search_path=assessment,pg_catalog as $$
declare
 response jsonb;
 app_id uuid;
 owner_id uuid;
 workflow_status text;
 reason text;
 previous_assignment_count bigint;
 new_assignment_count bigint;
 first_interviewer_feedback boolean;
begin
 if action='job-handoffs' then
  response:=assessment_workspace_staff(actor,'queue',body);
  if response ? 'error' then return response; end if;
  return jsonb_build_object('items',coalesce((
   select jsonb_agg(jsonb_build_object('id',a.id,'name',c.name,'role',r.name,
     'test',a.is_test,'updated',a.interview_status_at) order by a.interview_status_at desc,a.id)
   from job_postings p join applications a on a.posting_id=p.id
    join candidates c on c.id=a.candidate_id join roles r on r.id=a.role_id
   where p.hr_id=actor and a.interview_status='hr_review'
  ),'[]'::jsonb));
 end if;

 if action in ('queue','google_claim') then
  response:=assessment_posting_staff(actor,action,body);
  if response ? 'error' then return response; end if;
  return response||jsonb_build_object('applications',coalesce((
   select jsonb_agg(item||jsonb_build_object('interviewStatus',a.interview_status) order by ord)
   from jsonb_array_elements(response->'applications') with ordinality as entries(item,ord)
   left join applications a on a.id=(item->>'id')::uuid
  ),'[]'::jsonb));
 end if;

 if action not in ('job-detail','job-close','job-feedback','job-assign','job-assign-email','invite','revoke') then
  return assessment_posting_staff(actor,action,body);
 end if;

 select a.id,p.hr_id,a.interview_status into app_id,owner_id,workflow_status
 from applications a join job_postings p on p.id=a.posting_id
 where a.id::text=body->>'application';
 if app_id is null and action<>'job-close' then
  return assessment_posting_staff(actor,action,body);
 end if;

 if action='job-detail' then
  response:=assessment_posting_staff(actor,action,body);
  if response ? 'error' then return response; end if;
  return response||jsonb_build_object(
   'interviewStatus',workflow_status,
   'canClose',owner_id=actor and workflow_status='hr_review',
   'closeReason',case when response->>'canManage'='true'
     then (select a.interview_close_reason from applications a where a.id=app_id) end
  );
 end if;

 -- Lock the application before reading the state that a concurrent reviewer may change.
 select a.interview_status into workflow_status from applications a where a.id=app_id for update;
 if action='job-close' or workflow_status='closed' then
  response:=assessment_posting_staff(actor,'job-detail',body);
  if response ? 'error' then return response; end if;
  if action<>'job-close' then
   return jsonb_build_object('status',409,'error','This hiring process is closed.');
  end if;
  if owner_id is distinct from actor or response->>'canManage' is distinct from 'true' then
   return jsonb_build_object('status',403,'error','Only the assigned HR owner can close this process.');
  end if;
  if workflow_status='closed' then return jsonb_build_object('closed',true); end if;
  if workflow_status is distinct from 'hr_review' then
   return jsonb_build_object('status',409,'error','Wait for interviewer feedback before closing this process.');
  end if;
  reason:=trim(coalesce(body->>'reason',''));
  if length(reason) not between 1 and 5000 then
   return jsonb_build_object('status',400,'error','Enter a reason for closing the process.');
  end if;
  update applications set interview_status='closed',interview_status_at=clock_timestamp(),interview_close_reason=reason
    where id=app_id;
  update invites i set revoked_at=clock_timestamp() where i.application_id=app_id and i.revoked_at is null
    and not exists(select 1 from attempts t where t.invite_id=i.id and t.submitted_at is not null);
  insert into audit_events(actor,action,subject) values(actor,'interview.process_closed',app_id);
  return jsonb_build_object('closed',true);
 end if;

 if action='job-feedback' and body->>'duty'='interviewer' then
  first_interviewer_feedback:=not exists(
   select 1 from interview_feedback f where f.application_id=app_id and f.reviewer_id=actor
    and f.duty='interviewer' and f.attempt_id::text=body->>'attempt'
  );
 elsif action in ('job-assign','job-assign-email') then
  select (select count(*) from interview_panel p where p.application_id=app_id and p.duty='interviewer')
       + (select count(*) from pending_interviewers p where p.application_id=app_id)
   into previous_assignment_count;
 end if;

 response:=assessment_posting_staff(actor,action,body);
 if response ? 'error' then return response; end if;
 if first_interviewer_feedback and response->>'saved'='true' then
  update applications set interview_status='hr_review',interview_status_at=clock_timestamp() where id=app_id;
  insert into audit_events(actor,action,subject) values(actor,'interview.returned_to_hr',app_id);
  return response||jsonb_build_object('returnedToHr',true);
 elsif previous_assignment_count is not null then
  select (select count(*) from interview_panel p where p.application_id=app_id and p.duty='interviewer')
       + (select count(*) from pending_interviewers p where p.application_id=app_id)
   into new_assignment_count;
  if new_assignment_count>previous_assignment_count and exists(
    select 1 from invites i join attempts t on t.invite_id=i.id
    where i.application_id=app_id and t.submitted_at is not null
  ) then
   update applications set interview_status='interviewing',interview_status_at=clock_timestamp() where id=app_id;
  end if;
 end if;
 return response;
end $$;
revoke all on function public.assessment_staff(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.assessment_staff(uuid,text,jsonb) to service_role;

commit;
