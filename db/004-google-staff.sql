begin;

create table assessment.google_admin_allowlist (
  email text primary key check (email = lower(email)),
  linked_user_id uuid unique references auth.users(id),
  linked_at timestamptz,
  check ((linked_user_id is null) = (linked_at is null))
);
alter table assessment.google_admin_allowlist enable row level security;
grant select,update(linked_user_id,linked_at) on assessment.google_admin_allowlist to service_role;
grant select(id,email,email_confirmed_at) on auth.users to service_role;
grant select(user_id,provider,identity_data) on auth.identities to service_role;

alter function public.assessment_staff(uuid,text,jsonb) rename to assessment_staff_core;
alter function public.assessment_staff_core(uuid,text,jsonb) set schema assessment;

create function public.assessment_staff(actor uuid, action text, body jsonb)
returns jsonb language plpgsql security invoker
set search_path = assessment, pg_catalog as $$
declare
  configured_admin google_admin_allowlist;
  auth_method text := body->>'verified_auth_method';
begin
  if action = 'google_claim' then
    if auth_method is distinct from 'google' then
      return jsonb_build_object('status',403,'error','Google sign-in is required.');
    end if;
    select a.* into configured_admin from google_admin_allowlist a
      join auth.users u on u.id=actor and u.email_confirmed_at is not null and lower(u.email)=a.email
      where exists(select 1 from auth.identities i where i.user_id=actor and i.provider='google'
        and lower(i.identity_data->>'email')=a.email and i.identity_data->>'email_verified'='true')
      for update of a;
    if configured_admin.email is not null then
      if configured_admin.linked_user_id is not null and configured_admin.linked_user_id<>actor then
        return jsonb_build_object('status',403,'error','This admin email was already linked to another account.');
      end if;
      if configured_admin.linked_user_id is null then
        insert into staff_memberships(user_id,role,active) values (actor,'admin',true)
          on conflict(user_id) do nothing;
        update google_admin_allowlist set linked_user_id=actor,linked_at=clock_timestamp()
          where email=configured_admin.email;
        insert into audit_events(actor,action,subject) values(actor,'staff.google_admin_linked',actor);
      end if;
    end if;
    action := 'queue';
  end if;

  if auth_method is distinct from 'google' and exists (
    select 1 from google_admin_allowlist a join auth.users u on u.id=actor
      where a.linked_user_id=actor or a.email=lower(u.email)
  ) then
    return jsonb_build_object('status',403,'error','Use Google sign-in for this account.');
  end if;
  return assessment.assessment_staff_core(actor,action,body-'verified_auth_method');
end $$;

revoke all on function public.assessment_staff(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.assessment_staff(uuid,text,jsonb) to service_role;

commit;
