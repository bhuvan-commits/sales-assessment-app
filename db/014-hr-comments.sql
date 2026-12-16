begin;

create table assessment.hr_comments (
 id uuid primary key default gen_random_uuid(),
 application_id uuid not null references assessment.applications,
 author_id uuid not null references assessment.staff_memberships,
 notes text not null check (char_length(notes) between 1 and 5000),
 recorded_at timestamptz not null default clock_timestamp()
);
create index hr_comments_application_idx on assessment.hr_comments(application_id,recorded_at,id);
alter table assessment.hr_comments enable row level security;
revoke all on assessment.hr_comments from public,anon,authenticated;
grant select,insert on assessment.hr_comments to service_role;

alter function public.assessment_staff(uuid,text,jsonb) rename to assessment_work_style_staff;
alter function public.assessment_work_style_staff(uuid,text,jsonb) set schema assessment;

create function public.assessment_staff(actor uuid, action text, body jsonb)
returns jsonb language plpgsql security invoker set search_path=assessment,pg_catalog as $$
declare
 result jsonb;
 app_id uuid;
 assigned_hr boolean;
 is_closed boolean;
 comment_text text;
 comments jsonb;
begin
 if action not in ('job-detail','job-hr-comment') then
  return assessment_work_style_staff(actor,action,body);
 end if;

 -- Reuse the existing Workspace and application checks, including the application row lock.
 result:=assessment_work_style_staff(actor,'job-detail',body);
 if result ? 'error' then return result; end if;
 app_id:=(result->>'id')::uuid;
 assigned_hr:=coalesce(result->'duties' ? 'hr',false);
 select a.interview_status is not distinct from 'closed' into is_closed
  from applications a where a.id=app_id;

 if action='job-hr-comment' then
  if not assigned_hr then
   return jsonb_build_object('status',403,'error','Only the assigned HR reviewer can post an HR comment.');
  end if;
  if is_closed then
   return jsonb_build_object('status',409,'error','This hiring process is closed.');
  end if;
  comment_text:=regexp_replace(coalesce(body->>'notes',''),'^[[:space:]]+|[[:space:]]+$','','g');
  if jsonb_typeof(body->'notes') is distinct from 'string' or char_length(comment_text) not between 1 and 5000 then
   return jsonb_build_object('status',400,'error','Enter an HR comment of up to 5,000 characters.');
  end if;
  insert into hr_comments(application_id,author_id,notes) values(app_id,actor,comment_text);
  insert into audit_events(actor,action,subject) values(actor,'interview.hr_comment_added',app_id);
  return jsonb_build_object('saved',true);
 end if;

 if assigned_hr or result->>'canManage'='true' then
  select coalesce(jsonb_agg(jsonb_build_object('email',u.email,'notes',c.notes,'at',c.recorded_at)
    order by c.recorded_at,c.id),'[]'::jsonb) into comments
   from hr_comments c join auth.users u on u.id=c.author_id where c.application_id=app_id;
  return result||jsonb_build_object('hrComments',comments,'canCommentAsHr',assigned_hr and not is_closed);
 end if;
 return result;
end $$;
revoke all on function public.assessment_staff(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.assessment_staff(uuid,text,jsonb) to service_role;

commit;
