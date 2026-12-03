begin;
insert into auth.users(id,email) values
  ('d7e319bb-0001-4000-8000-000000000001','assessment-test-admin@example.invalid'),
  ('d7e319bb-0001-4000-8000-000000000002','assessment-test-reviewer@example.invalid');
insert into assessment.staff_memberships(user_id,role) values
  ('d7e319bb-0001-4000-8000-000000000001','admin'),
  ('d7e319bb-0001-4000-8000-000000000002','reviewer');
set local role service_role;
do $$
declare
  admin_id constant uuid := 'd7e319bb-0001-4000-8000-000000000001';
  reviewer_id constant uuid := 'd7e319bb-0001-4000-8000-000000000002';
  invite constant text := repeat('a',64);
  session constant text := repeat('b',64);
  app text;
  version text;
  data jsonb;
  section text;
  question text;
  receipt text;
  idx int;
begin
  assert not has_schema_privilege('anon','assessment','USAGE');
  assert not has_function_privilege('authenticated','public.assessment_staff(uuid,text,jsonb)','EXECUTE');
  data := public.assessment_staff(admin_id,'draft','{
    "name":"Rollback test", "test":true, "sections":[
      {"position":1,"title":"Aptitude","seconds":60,"kind":"objective","questions":[
        {"position":1,"prompt":"2 + 2","options":["3","4"],"correct":1}]},
      {"position":2,"title":"English","seconds":60,"kind":"objective","questions":[
        {"position":1,"prompt":"Choose the complete sentence","options":["I called.","Yesterday."],"correct":0}]},
      {"position":3,"title":"DISC","seconds":60,"kind":"disc","questions":[
        {"position":1,"prompt":"Pick a work style","options":["Direct","Steady"],"traits":["D","S"]}]}
    ]}');
  version := data->>'id';
  assert version is not null;
  data := public.assessment_staff(admin_id,'publish',jsonb_build_object('version',version));
  assert data->>'id'=version;
  begin
    update assessment.assessment_versions set version=2 where id::text=data->>'id';
    raise exception 'Expected frozen version';
  exception when raise_exception then
    if sqlerrm <> 'Published version is frozen' then raise; end if;
  end;
  data := public.assessment_staff(admin_id,'create',
    '{"role":"Dummy sales advisor","name":"Dummy Candidate","email":"candidate@example.invalid","test":true}');
  app := data->>'id';
  assert app is not null;
  data := public.assessment_staff(reviewer_id,'detail',jsonb_build_object('application',app));
  assert data->>'status'='404';
  data := public.assessment_staff(admin_id,'assign',jsonb_build_object('application',app,'reviewer',reviewer_id));
  assert data->>'id'=app;
  data := public.assessment_staff(admin_id,'invite',
    jsonb_build_object('application',app,'version',version,'token_hash',invite));
  assert data->>'id' is not null;
  data := public.assessment_candidate('redeem',invite,jsonb_build_object('session_hash',session));
  for idx in 1..3 loop
    assert data->>'state'='between';
    section := data->>'section';
    data := public.assessment_candidate('begin',session,jsonb_build_object('section',section));
    assert data->>'state'='active';
    assert not (data->'questions'->0 ? 'correct') and not (data->'questions'->0 ? 'traits');
    question := data->'questions'->0->>'id';
    data := public.assessment_candidate('answer',session,
      jsonb_build_object('question',question,'answer',case when idx=1 then 1 else 0 end));
    assert data->>'saved'='true';
    data := public.assessment_candidate('state',session,'{}');
    assert data->'questions'->0->>'answer'=(case when idx=1 then '1' else '0' end);
    data := public.assessment_candidate('close',session,jsonb_build_object('section',section));
  end loop;
  assert data->>'state'='ready';
  data := public.assessment_candidate('submit',session,'{}');
  assert data->>'state'='submitted';
  receipt := data->>'receipt';
  assert receipt is not null;
  data := public.assessment_candidate('submit',session,'{}');
  assert data->>'receipt'=receipt;
  data := public.assessment_staff(reviewer_id,'detail',jsonb_build_object('application',app));
  assert data->'invites'->0->'result'->>'correct'='2';
  assert data->'invites'->0->'result'->>'possible'='2';
  assert data->'invites'->0->'result'->'disc'->>'D'='1';
  data := public.assessment_staff(reviewer_id,'review',jsonb_build_object('application',app,
    'attempt',receipt,'revision',1,'decision','advance','rationale','Dummy end-to-end test'));
  assert data->>'id' is not null;
  data := public.assessment_staff(admin_id,'invite',jsonb_build_object(
    'application',app,'version',version,'token_hash',repeat('c',64)));
  assert data->>'status'='400';
end $$;
rollback;
select 'Dummy flow assertions passed; transaction rolled back' as result;
