begin;

alter table assessment.interview_panel add column active boolean not null default true;

-- Keep inactive panel entries as the authorship record for existing feedback.
create view assessment.active_interview_panel with (security_invoker=true) as
 select application_id,reviewer_id,duty from assessment.interview_panel where active;
revoke all on assessment.active_interview_panel from public,anon,authenticated;
grant select on assessment.active_interview_panel to service_role;
grant update (active) on assessment.interview_panel to service_role;

do $$
declare
 definition text;
 previous text;
begin
 definition:=pg_get_functiondef('assessment.assessment_hiring_staff(uuid,text,jsonb)'::regprocedure);
 previous:=definition;
 definition:=replace(definition,$old$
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
$old$,$new$
  select g.linked_user_id into reviewer_key from google_initiators g
   join staff_memberships m on m.user_id=g.linked_user_id and m.active
   where g.email='careers@clientfirst.capital';
  if reviewer_key is null then
   return jsonb_build_object('status',409,'error','The HR owner needs to sign in once before a posting can be opened.');
  end if;
$new$);
 if definition=previous then raise exception 'Unexpected test posting ownership rule'; end if;
 definition:=replace(definition,'from interview_panel ','from active_interview_panel ');
 definition:=replace(definition,'from staff_memberships m join auth.users u on u.id=m.user_id where m.active;',
  'from staff_memberships m join auth.users u on u.id=m.user_id where m.active and lower(u.email)<>''bhuvan@clientfirst.capital'';');
 definition:=replace(definition,$old$
   select user_id into reviewer_key from staff_memberships where active and user_id::text=body->>'reviewer';
$old$,$new$
   select m.user_id into reviewer_key from staff_memberships m join auth.users u on u.id=m.user_id
    where m.active and m.user_id::text=body->>'reviewer' and lower(u.email)<>'bhuvan@clientfirst.capital';
$new$);
 execute definition;

 definition:=pg_get_functiondef('assessment.assessment_staff_handoff(uuid,text,jsonb)'::regprocedure);
 execute replace(definition,'from interview_panel ','from active_interview_panel ');

 definition:=pg_get_functiondef('assessment.assessment_panel_staff(uuid,text,jsonb)'::regprocedure);
 execute replace(replace(definition,$old$where p.email=configured_email and linked_at is null$old$,
  $new$where p.email=configured_email and linked_at is null and configured_email<>'bhuvan@clientfirst.capital'$new$),
  $old$  select u.id into target from auth.users u join staff_memberships m on m.user_id=u.id and m.active
$old$,$new$  if configured_email='bhuvan@clientfirst.capital' then
   return jsonb_build_object('status',400,'error','This account is assigned to administration only.');
  end if;
  select u.id into target from auth.users u join staff_memberships m on m.user_id=u.id and m.active
$new$);

 definition:=pg_get_functiondef('assessment.assessment_staff_core(uuid,text,jsonb)'::regprocedure);
 execute replace(definition,$old$    select user_id into candidate_key from staff_memberships where active and role in ('reviewer','admin')
      and user_id::text=body->>'reviewer';$old$,$new$    select m.user_id into candidate_key from staff_memberships m join auth.users u on u.id=m.user_id
     where m.active and m.role in ('reviewer','admin') and m.user_id::text=body->>'reviewer'
      and lower(u.email)<>'bhuvan@clientfirst.capital';$new$);
end $$;

do $$
declare
 careers_id uuid;
begin
 select g.linked_user_id into careers_id from assessment.google_initiators g
  join assessment.staff_memberships m on m.user_id=g.linked_user_id and m.active
  where g.email='careers@clientfirst.capital';
 if exists(select 1 from assessment.job_postings where is_test) and careers_id is null then
  raise exception 'Careers must have an active staff account before transferring test postings';
 end if;

 update assessment.job_postings set hr_id=careers_id where is_test and hr_id is distinct from careers_id;

 insert into assessment.interview_panel(application_id,reviewer_id,duty)
 select a.id,careers_id,'hr' from assessment.applications a
  join assessment.job_postings p on p.id=a.posting_id where p.is_test
 on conflict(application_id,reviewer_id,duty) do update set active=true;

 update assessment.interview_panel ip set active=false
  from assessment.applications a,assessment.job_postings p,auth.users u
  where ip.application_id=a.id and a.posting_id=p.id and p.is_test and ip.duty='hr'
   and ip.reviewer_id=u.id and ip.reviewer_id<>careers_id and ip.active;

 update assessment.interview_panel ip set active=false from auth.users u
  where ip.reviewer_id=u.id and lower(u.email)='bhuvan@clientfirst.capital' and ip.active;
end $$;

commit;
