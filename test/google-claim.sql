begin;
insert into auth.users(id,email,email_confirmed_at) values
  ('d7e319bb-0004-4000-8000-000000000001','assessment-google-fixture-admin@clientfirst.capital',now()),
  ('d7e319bb-0004-4000-8000-000000000002','assessment-google-fixture-reviewer@clientfirst.capital',now()),
  ('d7e319bb-0004-4000-8000-000000000003','assessment-google-fixture-no-domain@clientfirst.capital',now()),
  ('d7e319bb-0004-4000-8000-000000000004','assessment-google-fixture-recruiter@clientfirst.capital',now());
insert into auth.identities(user_id,provider,provider_id,identity_data) values
  ('d7e319bb-0004-4000-8000-000000000001','google','assessment-google-fixture-1',
    '{"email":"assessment-google-fixture-admin@clientfirst.capital","email_verified":true,"custom_claims":{"hd":"clientfirst.capital"}}'),
  ('d7e319bb-0004-4000-8000-000000000002','google','assessment-google-fixture-2',
    '{"email":"assessment-google-fixture-reviewer@clientfirst.capital","email_verified":true,"custom_claims":{"hd":"clientfirst.capital"}}'),
  ('d7e319bb-0004-4000-8000-000000000003','google','assessment-google-fixture-3',
    '{"email":"assessment-google-fixture-no-domain@clientfirst.capital","email_verified":true}'),
  ('d7e319bb-0004-4000-8000-000000000004','google','assessment-google-fixture-4',
    '{"email":"assessment-google-fixture-recruiter@clientfirst.capital","email_verified":true,"custom_claims":{"hd":"clientfirst.capital"}}');
insert into assessment.google_initiators(email,assigned_role) values
  ('assessment-google-fixture-admin@clientfirst.capital','admin'),
  ('assessment-google-fixture-recruiter@clientfirst.capital','recruiter');
set local role service_role;
do $$
declare
  allowed constant uuid := 'd7e319bb-0004-4000-8000-000000000001';
  reviewer constant uuid := 'd7e319bb-0004-4000-8000-000000000002';
  no_domain constant uuid := 'd7e319bb-0004-4000-8000-000000000003';
  recruiter constant uuid := 'd7e319bb-0004-4000-8000-000000000004';
  google constant jsonb := '{"verified_auth_method":"google"}';
  password constant jsonb := '{"verified_auth_method":"password"}';
begin
  assert not has_function_privilege('authenticated','public.assessment_staff(uuid,text,jsonb)','EXECUTE');
  assert not has_schema_privilege('authenticated','assessment','USAGE');
  assert public.assessment_staff(allowed,'google_claim',password)->>'status'='403';
  assert public.assessment_staff(no_domain,'google_claim',google)->>'status'='403';
  assert public.assessment_staff(reviewer,'google_claim',google)->>'role'='reviewer';
  assert public.assessment_staff(reviewer,'create',google)->>'status'='403';
  assert public.assessment_staff(reviewer,'invite',google)->>'status'='403';
  assert public.assessment_staff(recruiter,'google_claim',google)->>'role'='recruiter';
  assert public.assessment_staff(recruiter,'create',google||
    '{"name":"Workspace dummy candidate","email":"workspace-candidate@example.invalid","role":"Dummy Sales","test":true}'
    )->>'id' is not null;
  assert public.assessment_staff(allowed,'google_claim',google)->>'role'='admin';
  assert public.assessment_staff(allowed,'google_claim',google)->>'role'='admin';
  assert public.assessment_staff(allowed,'queue',password)->>'status'='403';
  update assessment.staff_memberships set active=false where user_id=allowed;
  assert public.assessment_staff(allowed,'google_claim',google)->>'status'='403';
end $$;
rollback;
select 'Workspace SSO role and initiation checks passed' as result;
