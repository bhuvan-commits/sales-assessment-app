begin;

alter table assessment.google_admin_allowlist rename to google_initiators;
alter table assessment.google_initiators add column assigned_role text not null default 'admin'
  check (assigned_role in ('admin','recruiter'));

create or replace function public.assessment_staff(actor uuid, action text, body jsonb)
returns jsonb language plpgsql security invoker
set search_path = assessment, pg_catalog as $$
declare
  initiator google_initiators;
  workspace_email text;
  new_role text;
begin
  if body->>'verified_auth_method' is distinct from 'google' then
    return jsonb_build_object('status',403,'error','Sign in with your Client First Google Workspace account.');
  end if;

  select lower(u.email) into workspace_email from auth.users u
    where u.id=actor and u.email_confirmed_at is not null and lower(u.email) like '%@clientfirst.capital'
      and exists(select 1 from auth.identities i
        where i.user_id=actor and i.provider='google' and lower(i.identity_data->>'email')=lower(u.email)
          and i.identity_data->>'email_verified'='true'
          and coalesce(i.identity_data#>>'{custom_claims,hd}',i.identity_data->>'hd')='clientfirst.capital');
  if workspace_email is null then
    return jsonb_build_object('status',403,'error','An active Client First Google Workspace account is required.');
  end if;

  if action='google_claim' then
    select * into initiator from google_initiators where email=workspace_email for update;
    if initiator.linked_user_id is not null and initiator.linked_user_id<>actor then
      return jsonb_build_object('status',403,'error','This initiator email was linked to a different account.');
    end if;
    new_role := coalesce(initiator.assigned_role,'reviewer');
    insert into staff_memberships(user_id,role,active) values(actor,new_role,true)
      on conflict(user_id) do update set role=excluded.role where staff_memberships.role<>excluded.role;
    if initiator.email is not null and initiator.linked_user_id is null then
      update google_initiators set linked_user_id=actor,linked_at=clock_timestamp() where email=workspace_email;
      insert into audit_events(actor,action,subject) values(actor,'staff.google_initiator_linked',actor);
    end if;
    action := 'queue';
  end if;

  if action in ('create','invite','revoke','assign') and not exists(
    select 1 from google_initiators i where i.email=workspace_email and i.linked_user_id=actor
  ) then
    return jsonb_build_object('status',403,'error','Only designated initiators can start or manage interview invitations.');
  end if;
  if action='access' then
    return jsonb_build_object('status',403,'error','Workspace SSO provisions reviewers. Initiator access is managed separately.');
  end if;
  return assessment.assessment_staff_core(actor,action,body-'verified_auth_method');
end $$;

commit;
