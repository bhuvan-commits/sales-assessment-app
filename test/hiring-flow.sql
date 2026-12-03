begin;
insert into auth.users(id,email,email_confirmed_at) values
 ('d7e319bb-0005-4000-8000-000000000001','assessment-workflow-admin@clientfirst.capital',now()),
 ('d7e319bb-0005-4000-8000-000000000002','assessment-workflow-reviewer@clientfirst.capital',now());
insert into auth.identities(user_id,provider,provider_id,identity_data) values
 ('d7e319bb-0005-4000-8000-000000000001','google','assessment-workflow-1',
  '{"email":"assessment-workflow-admin@clientfirst.capital","email_verified":true,"custom_claims":{"hd":"clientfirst.capital"}}'),
 ('d7e319bb-0005-4000-8000-000000000002','google','assessment-workflow-2',
  '{"email":"assessment-workflow-reviewer@clientfirst.capital","email_verified":true,"custom_claims":{"hd":"clientfirst.capital"}}');
insert into assessment.google_initiators(email,assigned_role) values
 ('assessment-workflow-admin@clientfirst.capital','admin');

set local role service_role;
do $$
declare
 adm constant uuid:='d7e319bb-0005-4000-8000-000000000001';
 reviewer constant uuid:='d7e319bb-0005-4000-8000-000000000002';
 g constant jsonb:='{"verified_auth_method":"google"}';
 invite constant text:=repeat('1',64);
 sess constant text:=repeat('2',64);
 v text;
 job text;
 app text;
 sec text;
 q text;
 receipt text;
 result jsonb;
begin
 assert public.assessment_staff(adm,'google_claim',g)->>'role'='admin';
 assert public.assessment_staff(reviewer,'google_claim',g)->>'role'='reviewer';
 result:=public.assessment_staff(adm,'draft',g||'{"name":"New workflow test","test":true,"sections":[
  {"position":1,"title":"Aptitude","seconds":120,"kind":"objective","questions":[
   {"position":1,"prompt":"What is 2 plus 2?","options":["3","4"],"correct":1}]}]}');
 v:=result->>'id';
 assert v is not null;
 assert public.assessment_staff(adm,'publish',g||jsonb_build_object('version',v))->>'id'=v;
 result:=public.assessment_staff(adm,'job-create',g||jsonb_build_object('title','Dummy sales role',
   'summary','Dummy role description','version',v,'test',true));
 job:=result->>'id';
 assert job is not null;
 result:=public.assessment_staff(adm,'job-apply',g||jsonb_build_object('job',job,'name','Dummy Candidate',
   'email','dummy-hiring@example.invalid'));
 app:=result->>'id';
 assert app is not null;
 assert public.assessment_staff(reviewer,'job-detail',g||jsonb_build_object('application',app))->>'status'='404';
 assert public.assessment_staff(adm,'job-assign',g||jsonb_build_object('application',app,'reviewer',reviewer))->>'id'=app;
 result:=public.assessment_staff(adm,'invite',g||jsonb_build_object('application',app,'token_hash',invite));
 assert result->>'id' is not null;
 result:=public.assessment_candidate('redeem',invite,jsonb_build_object('session_hash',sess));
 assert result->>'state'='profile';
 assert public.assessment_candidate('begin',sess,'{}')->>'status'='409';
 assert public.assessment_candidate('upload',sess,jsonb_build_object('kind','resume',
  'mime','application/pdf','data',encode(convert_to('%PDF-1.4 mock PDF fixture','UTF8'),'base64')))->>'saved'='true';
 result:=public.assessment_candidate('save-profile',sess,'{"name":"Dummy Candidate","phone":"+00012345678",
  "location":"Dubai, United Arab Emirates","experience":"Two years of sales experience","notice":"One month",
  "dob":"1990-01-01","gender":"prefer not to say","marital":"prefer not to say","licence":"yes","referenceConsent":true,
  "references":[{"name":"Dummy Manager 1","mobile":"+00012345671"},{"name":"Dummy Manager 2","mobile":"+00012345672"},
  {"name":"Dummy Manager 3","mobile":"+00012345673"}]}');
 assert result->>'state'='external-disc';
 assert public.assessment_candidate('save-disc',sess,'{"d":20,"i":30,"s":25,"c":25}')->>'status'='400';
 assert public.assessment_candidate('upload',sess,'{"kind":"disc","mime":"image/png","data":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jxX8AAAAASUVORK5CYII="}')->>'saved'='true';
 result:=public.assessment_candidate('save-disc',sess,'{"d":20,"i":30,"s":25,"c":25}');
 assert result->>'state'='between';
 sec:=result->>'section';
 result:=public.assessment_candidate('begin',sess,jsonb_build_object('section',sec));
 q:=result->'questions'->0->>'id';
 assert q is not null and not (result->'questions'->0 ? 'correct');
 assert public.assessment_candidate('answer',sess,jsonb_build_object('question',q,'answer',1))->>'saved'='true';
 assert public.assessment_candidate('close',sess,jsonb_build_object('section',sec))->>'state'='ready';
 receipt:=public.assessment_candidate('submit',sess,'{}')->>'receipt';
 assert receipt is not null;
 result:=public.assessment_staff(reviewer,'job-detail',g||jsonb_build_object('application',app));
 assert result->'attempts'->0->'score'->>'correct'='1';
 assert not (result->'attempts'->0->'profile' ? 'dob');
 assert public.assessment_staff(reviewer,'job-file',g||jsonb_build_object('application',app,'attempt',receipt,'kind','disc'))->>'status'='403';
 assert public.assessment_staff(adm,'job-file',g||jsonb_build_object('application',app,'attempt',receipt,'kind','disc'))->>'mime'='image/png';
 assert public.assessment_staff(adm,'job-feedback',g||jsonb_build_object('application',app,'attempt',receipt,
  'duty','hr','recommendation','yes','notes','Dummy HR feedback'))->>'saved'='true';
 assert public.assessment_staff(reviewer,'job-feedback',g||jsonb_build_object('application',app,'attempt',receipt,
  'duty','interviewer','recommendation','no','notes','Dummy interviewer feedback'))->>'saved'='true';
 result:=public.assessment_staff(adm,'job-detail',g||jsonb_build_object('application',app));
 assert jsonb_array_length(result->'attempts'->0->'feedback')=2;
 assert result->'attempts'->0->'disc'->>'d'='20';
end $$;
rollback;
select 'Hiring flow passed with dummy data; rolled back' as result;
