begin;
insert into auth.users(id,email,email_confirmed_at) values
  ('d7e319bb-0004-4000-8000-000000000001','assessment-google-admin@example.invalid',now()),
  ('d7e319bb-0004-4000-8000-000000000002','assessment-google-other@example.invalid',now()),
  ('d7e319bb-0004-4000-8000-000000000003','assessment-google-unverified@example.invalid',now());
insert into auth.identities(user_id,provider,provider_id,identity_data) values
  ('d7e319bb-0004-4000-8000-000000000001','google','assessment-google-fixture-1',
    '{"email":"assessment-google-admin@example.invalid","email_verified":true}'),
  ('d7e319bb-0004-4000-8000-000000000002','google','assessment-google-fixture-2',
    '{"email":"assessment-google-other@example.invalid","email_verified":true}'),
  ('d7e319bb-0004-4000-8000-000000000003','google','assessment-google-fixture-3',
    '{"email":"assessment-google-unverified@example.invalid","email_verified":false}');
insert into assessment.google_admin_allowlist(email) values
  ('assessment-google-admin@example.invalid'),('assessment-google-unverified@example.invalid');
set local role service_role;
do $$
declare
  allowed constant uuid := 'd7e319bb-0004-4000-8000-000000000001';
  unknown_user constant uuid := 'd7e319bb-0004-4000-8000-000000000002';
  unverified constant uuid := 'd7e319bb-0004-4000-8000-000000000003';
  google constant jsonb := '{"verified_auth_method":"google"}';
  password constant jsonb := '{"verified_auth_method":"password"}';
begin
  assert not has_function_privilege('authenticated','public.assessment_staff(uuid,text,jsonb)','EXECUTE');
  assert not has_schema_privilege('authenticated','assessment','USAGE');
  assert public.assessment_staff(allowed,'google_claim',password)->>'status'='403';
  assert public.assessment_staff(unknown_user,'google_claim',google)->>'status'='403';
  assert public.assessment_staff(unverified,'google_claim',google)->>'status'='403';
  assert public.assessment_staff(allowed,'google_claim',google)->>'role'='admin';
  assert public.assessment_staff(allowed,'google_claim',google)->>'role'='admin';
  assert public.assessment_staff(allowed,'queue',password)->>'status'='403';
  update assessment.staff_memberships set active=false where user_id=allowed;
  assert public.assessment_staff(allowed,'google_claim',google)->>'status'='403';
end $$;
rollback;
select 'Google admin allowlist integration checks passed' as result;
