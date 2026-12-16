begin;
insert into auth.users(id,email,email_confirmed_at) values
 ('d7e319bb-0005-4000-8000-000000000001','assessment-workflow-admin@clientfirst.capital',now()),
 ('d7e319bb-0005-4000-8000-000000000002','assessment-workflow-reviewer@clientfirst.capital',now()),
 ('d7e319bb-0005-4000-8000-000000000003','assessment-workflow-next@clientfirst.capital',now());
insert into auth.identities(user_id,provider,provider_id,identity_data) values
 ('d7e319bb-0005-4000-8000-000000000001','google','assessment-workflow-1',
  '{"email":"assessment-workflow-admin@clientfirst.capital","email_verified":true,"custom_claims":{"hd":"clientfirst.capital"}}'),
 ('d7e319bb-0005-4000-8000-000000000002','google','assessment-workflow-2',
  '{"email":"assessment-workflow-reviewer@clientfirst.capital","email_verified":true,"custom_claims":{"hd":"clientfirst.capital"}}'),
 ('d7e319bb-0005-4000-8000-000000000003','google','assessment-workflow-3',
  '{"email":"assessment-workflow-next@clientfirst.capital","email_verified":true,"custom_claims":{"hd":"clientfirst.capital"}}');
insert into assessment.google_initiators(email,assigned_role) values
 ('assessment-workflow-admin@clientfirst.capital','admin');
-- Install a Careers fixture only when the environment has no linked Careers account.
do $$
declare hr_id uuid;
begin
 select linked_user_id into hr_id from assessment.google_initiators where email='careers@clientfirst.capital';
 if hr_id is null then
  select id into hr_id from auth.users where email='careers@clientfirst.capital';
  if hr_id is null then
   insert into auth.users(id,email,email_confirmed_at)
   values(gen_random_uuid(),'careers@clientfirst.capital',now()) returning id into hr_id;
   insert into auth.identities(user_id,provider,provider_id,identity_data) values
   (hr_id,'google','assessment-workflow-hr',
    '{"email":"careers@clientfirst.capital","email_verified":true,"custom_claims":{"hd":"clientfirst.capital"}}');
  end if;
  insert into assessment.google_initiators(email,assigned_role,linked_user_id) values
   ('careers@clientfirst.capital','recruiter',hr_id)
   on conflict(email) do update set linked_user_id=excluded.linked_user_id;
 end if;
end $$;

do $$
declare a uuid; v uuid; s uuid; q uuid; i int;
begin
 insert into assessment.assessments(name,is_test) values('Banked hiring flow fixture',true) returning id into a;
 insert into assessment.assessment_versions(assessment_id,version) values(a,1) returning id into v;
 insert into assessment.sections(version_id,position,title,seconds,kind) values(v,1,'Aptitude',120,'objective') returning id into s;
 for i in 1..27 loop
  insert into assessment.questions(section_id,position,prompt,options)
   values(s,i,'Dummy question '||i,array['A','B','C','D']) returning id into q;
  insert into assessment.scoring_keys values(q,1,null);
  insert into assessment.exam_question_tags values(q,(array['math','reasoning','english'])[(i-1)/9+1],
    (array['easy','medium','hard'])[((i-1)%9)/3+1]);
 end loop;
 insert into assessment.exam_banks values(v);
 update assessment.assessment_versions set published_at=now() where id=v;
end $$;

set local role service_role;
do $$
declare
 adm constant uuid:='d7e319bb-0005-4000-8000-000000000001';
 reviewer constant uuid:='d7e319bb-0005-4000-8000-000000000002';
 next_reviewer constant uuid:='d7e319bb-0005-4000-8000-000000000003';
 hr constant uuid:=(select linked_user_id from assessment.google_initiators where email='careers@clientfirst.capital');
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
 first_draw jsonb;
 feedback_body jsonb;
 style_client constant jsonb:='{"workStyleClient":true}';
 passing_invite constant text:=repeat('4',64);
 passing_session constant text:=repeat('5',64);
 passing_attempt uuid;
 work_style jsonb;
 choices jsonb;
begin
 assert public.assessment_staff(adm,'google_claim',g)->>'role'='admin';
 assert public.assessment_staff(hr,'google_claim',g)->>'role'='recruiter';
 select av.id::text into v from assessment.assessment_versions av join assessment.assessments a on a.id=av.assessment_id
   where a.name='Banked hiring flow fixture';
 assert v is not null;
 result:=public.assessment_staff(adm,'job-create',g||jsonb_build_object('title','Dummy sales role',
   'summary','Dummy role description','version',v,'test',true));
 job:=result->>'id';
 assert job is not null;
 result:=public.assessment_staff(adm,'job-apply',g||jsonb_build_object('job',job,'name','Dummy Candidate',
   'email','dummy-hiring@example.invalid'));
 app:=result->>'id';
 assert app is not null;
 assert public.assessment_staff(adm,'job-assign-email',g||jsonb_build_object('application',app,
  'email','assessment-workflow-reviewer@clientfirst.capital'))->>'pending'='true';
 assert public.assessment_staff(reviewer,'google_claim',g)->'applications'->0->>'id'=app;
 assert public.assessment_staff(adm,'job-detail',g||jsonb_build_object('application',app))->>'canCommentAsHr'='false';
 assert public.assessment_staff(hr,'job-detail',g||jsonb_build_object('application',app))->>'canCommentAsHr'='true';
 assert public.assessment_staff(adm,'job-hr-comment',g||jsonb_build_object('application',app,'notes','Admin only'))->>'status'='403';
 assert public.assessment_staff(hr,'job-hr-comment',g||jsonb_build_object('application',app,'notes',E' \n '))->>'status'='400';
 assert public.assessment_staff(hr,'job-hr-comment',g||jsonb_build_object('application',app,'notes','HR phone screen'))->>'saved'='true';
 assert public.assessment_staff(adm,'job-detail',g||jsonb_build_object('application',app))->'hrComments'->0->>'notes'='HR phone screen';
 assert public.assessment_staff(reviewer,'job-hr-comment',g||jsonb_build_object('application',app,'notes','Not HR'))->>'status'='403';
 assert not (public.assessment_staff(reviewer,'job-detail',g||jsonb_build_object('application',app)) ? 'hrComments');
 result:=public.assessment_staff(adm,'invite',g||jsonb_build_object('application',app,'token_hash',invite));
 assert result->>'id' is not null;
 result:=public.assessment_candidate('redeem',invite,jsonb_build_object('session_hash',sess));
 assert result->>'state'='profile';
 assert public.assessment_candidate('begin',sess,'{}')->>'status'='409';
 assert public.assessment_candidate('upload',sess,jsonb_build_object('kind','resume',
  'mime','application/pdf','data',encode(convert_to('%PDF-1.4 mock PDF fixture','UTF8'),'base64')))->>'saved'='true';
 assert public.assessment_candidate('save-profile',sess,'{"dob":"2222-01-01","phone":"invalid"}')->'fields' ?& array['dob','phone','refMobile1'];
 result:=public.assessment_candidate('save-profile',sess,'{"name":"Dummy Candidate","phone":"+00012345678",
  "location":"Dubai, United Arab Emirates","experience":"Two years of sales experience","notice":"One month",
  "dob":"1990-01-01","gender":"prefer not to say","marital":"prefer not to say","licence":"yes","referenceConsent":true,
  "references":[{"name":"Dummy Manager 1","mobile":"+00012345671"},{"name":"Dummy Manager 2","mobile":"+00012345672"},
  {"name":"Dummy Manager 3","mobile":"+00012345673"}]}');
 assert result->>'state'='external-disc';
 assert public.assessment_candidate('save-disc',sess,'{"d":20,"i":30,"s":25,"c":25}')->'fields' ? 'attachment';
 assert public.assessment_candidate('upload',sess,'{"kind":"disc","mime":"image/png","data":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jxX8AAAAASUVORK5CYII="}')->>'saved'='true';
 result:=public.assessment_candidate('save-disc',sess,'{"d":20,"i":30,"s":25,"c":25}');
 assert result->>'state'='between';
 sec:=result->>'section';
 result:=public.assessment_candidate('begin',sess,jsonb_build_object('section',sec));
 first_draw:=result->'questions';
 assert jsonb_array_length(first_draw)=15;
 assert public.assessment_candidate('state',sess,'{}')->'questions'=first_draw;
 assert (select count(*) from (
   select t.subject from assessment.exam_questions x join assessment.exam_question_tags t on t.question_id=x.question_id
    join assessment.attempts a on a.id=x.attempt_id where a.session_hash=sess
    group by t.subject having count(*)=5
  ) subjects)=3;
 q:=result->'questions'->0->>'id';
 assert q is not null and not (result->'questions'->0 ? 'correct');
 assert public.assessment_candidate('exam-event',sess,'{"kind":"tab_hidden"}')->>'saved'='true';
 for n in 0..9 loop
  assert public.assessment_candidate('answer',sess,jsonb_build_object('question',first_draw->n->>'id','answer',1))->>'saved'='true';
 end loop;
 assert public.assessment_candidate('close',sess,style_client||jsonb_build_object('section',sec))->>'state'='ready';
 assert public.assessment_candidate('save-work-style',sess,'{}')->>'status'='409';
 receipt:=public.assessment_candidate('submit',sess,'{}')->>'receipt';
 assert receipt is not null;
 result:=public.assessment_staff(reviewer,'job-detail',g||jsonb_build_object('application',app));
 assert result->'attempts'->0->'score'->>'correct'='10';
 assert result->'attempts'->0->'score'->>'possible'='15';
 assert result->'attempts'->0->'workStyle'='null'::jsonb;
 assert result->'attempts'->0->'focusEvents'->>'tabHidden'='1';
 assert not (result->'attempts'->0->'profile' ? 'dob');
 assert public.assessment_staff(reviewer,'job-file',g||jsonb_build_object('application',app,'attempt',receipt,'kind','disc'))->>'mime'='image/png';
 assert result->'attempts'->0->'disc'->>'d'='20';
 assert public.assessment_staff(adm,'job-file',g||jsonb_build_object('application',app,'attempt',receipt,'kind','disc'))->>'mime'='image/png';
 assert public.assessment_staff(hr,'job-feedback',g||jsonb_build_object('application',app,'attempt',receipt,
  'duty','hr','recommendation','yes','notes','Dummy HR feedback'))->>'saved'='true';
 assert public.assessment_staff(hr,'job-feedback',g||jsonb_build_object('application',app,'attempt',receipt,
  'duty','hr','recommendation','neutral','notes','Invalid HR recommendation'))->>'status'='403';
 assert jsonb_array_length(public.assessment_staff(hr,'job-handoffs',g)->'items')=0;
 assert public.assessment_staff(hr,'job-close',g||jsonb_build_object('application',app,'reason','Too early'))->>'status'='409';
 feedback_body:=g||jsonb_build_object('application',app,'attempt',receipt,
  'duty','interviewer','recommendation','neutral','notes','Dummy interviewer feedback');
 assert public.assessment_staff(reviewer,'job-feedback',feedback_body||'{"recommendation":"invalid"}')->>'status'='403';
 assert public.assessment_staff(reviewer,'job-feedback',feedback_body)->>'returnedToHr'='true';
 assert public.assessment_staff(hr,'job-handoffs',g)->'items'->0->>'id'=app;
 assert jsonb_array_length(public.assessment_staff(reviewer,'job-handoffs',g)->'items')=0;
 assert public.assessment_staff(reviewer,'job-close',g||jsonb_build_object('application',app,'reason','Unauthorized'))->>'status'='403';
 result:=public.assessment_staff(adm,'job-detail',g||jsonb_build_object('application',app));
 assert jsonb_array_length(result->'attempts'->0->'feedback')=2;
 assert result->'attempts'->0->'feedback' @> '[{"duty":"interviewer","recommendation":"neutral"}]';
 assert result->'attempts'->0->'disc'->>'d'='20';
 assert result->>'canClose'='false';
 assert public.assessment_staff(hr,'job-detail',g||jsonb_build_object('application',app))->>'canClose'='true';
 assert public.assessment_staff(adm,'job-assign-email',g||jsonb_build_object('application',app,
  'email','assessment-workflow-reviewer@clientfirst.capital'))->>'id'=app;
 assert public.assessment_staff(hr,'job-handoffs',g)->'items'->0->>'id'=app;
 assert public.assessment_staff(adm,'job-assign-email',g||jsonb_build_object('application',app,
  'email','assessment-workflow-next@clientfirst.capital'))->>'pending'='true';
 assert jsonb_array_length(public.assessment_staff(hr,'job-handoffs',g)->'items')=0;
 result:=public.assessment_staff(reviewer,'job-feedback',feedback_body||'{"recommendation":"rejected","notes":"Updated existing feedback"}');
 assert result->>'saved'='true' and not (result ? 'returnedToHr');
 assert public.assessment_staff(reviewer,'job-detail',g||jsonb_build_object('application',app))->'attempts'->0->'feedback'
  @> '[{"duty":"interviewer","recommendation":"rejected"}]';
 assert jsonb_array_length(public.assessment_staff(hr,'job-handoffs',g)->'items')=0;
 assert public.assessment_staff(next_reviewer,'google_claim',g)->'applications'->0->>'id'=app;
 assert public.assessment_staff(next_reviewer,'job-feedback',feedback_body||'{"recommendation":"approved","notes":"Second interviewer"}')->>'returnedToHr'='true';
 assert public.assessment_staff(next_reviewer,'job-detail',g||jsonb_build_object('application',app))->'attempts'->0->'feedback'
  @> '[{"duty":"interviewer","recommendation":"approved"}]';
 assert public.assessment_staff(hr,'job-handoffs',g)->'items'->0->>'id'=app;
 assert public.assessment_staff(hr,'job-close',g||jsonb_build_object('application',app,'reason','QA complete'))->>'closed'='true';
 assert jsonb_array_length(public.assessment_staff(hr,'job-handoffs',g)->'items')=0;
 assert public.assessment_staff(adm,'job-detail',g||jsonb_build_object('application',app))->>'closeReason'='QA complete';
 assert public.assessment_staff(hr,'job-detail',g||jsonb_build_object('application',app))->>'canCommentAsHr'='false';
 assert public.assessment_staff(hr,'job-hr-comment',g||jsonb_build_object('application',app,'notes','Closed'))->>'status'='409';
 assert public.assessment_staff(next_reviewer,'job-feedback',feedback_body)->>'status'='409';
 assert public.assessment_staff(adm,'job-assign',g||jsonb_build_object('application',app,'reviewer',reviewer))->>'status'='409';
 assert public.assessment_staff(adm,'invite',g||jsonb_build_object('application',app,'token_hash',repeat('3',64)))->>'status'='409';

 app:=public.assessment_staff(adm,'job-apply',g||jsonb_build_object('job',job,'name','Dummy Work Style',
   'email','dummy-work-style@example.invalid'))->>'id';
 assert public.assessment_staff(adm,'job-assign',g||jsonb_build_object('application',app,'reviewer',reviewer))->>'id'=app;
 assert public.assessment_staff(adm,'invite',g||jsonb_build_object('application',app,'token_hash',passing_invite))->>'id' is not null;
 assert public.assessment_candidate('redeem',passing_invite,jsonb_build_object('session_hash',passing_session))->>'state'='profile';
 assert public.assessment_candidate('save-work-style',passing_session,'{}')->>'status'='409';
 select id into passing_attempt from assessment.attempts where session_hash=passing_session;
 insert into assessment.candidate_intake (attempt_id,full_name,phone,location,experience,notice_period,dob,gender,marital_status,licence,references_json)
  select passing_attempt,full_name,phone,location,experience,notice_period,dob,gender,marital_status,licence,references_json
   from assessment.candidate_intake where attempt_id=receipt::uuid;
 insert into assessment.candidate_disc(attempt_id,d,i,s,c) values(passing_attempt,20,30,25,25);
 sec:=public.assessment_candidate('state',passing_session,style_client)->>'section';
 result:=public.assessment_candidate('begin',passing_session,jsonb_build_object('section',sec));
 for n in 0..10 loop
  assert public.assessment_candidate('answer',passing_session,jsonb_build_object('question',result->'questions'->n->>'id','answer',1))->>'saved'='true';
 end loop;
 work_style:=public.assessment_candidate('close',passing_session,style_client||jsonb_build_object('section',sec));
 assert work_style->>'state'='work-style';
 assert jsonb_array_length(work_style->'questions')=20;
 assert work_style::text not ilike '%hedgehog%' and work_style::text not ilike '%fox%';
 assert public.assessment_candidate('state',passing_session,style_client)=work_style;
 assert public.assessment_candidate('submit',passing_session,style_client)=work_style;
 assert public.assessment_candidate('submit',passing_session,'{}')->>'status'='409';
 assert public.assessment_candidate('save-work-style',passing_session,'{"answers":[0,1]}')->>'status'='422';
 assert public.assessment_staff(reviewer,'job-detail',g||jsonb_build_object('application',app))->'attempts'->0->>'submitted' is null;
 select jsonb_agg(case when position<=12 then assessment.work_style_hedgehog_index(passing_attempt,position)
   else 1-assessment.work_style_hedgehog_index(passing_attempt,position) end order by position)
   into choices from assessment.work_style_questions;
 result:=public.assessment_candidate('save-work-style',passing_session,jsonb_build_object('answers',choices));
 assert result->>'state'='submitted' and result->>'workStyleCompleted'='true';
 assert not (result ? 'workStyle');
 assert public.assessment_candidate('state',passing_session,style_client)=result;
 assert public.assessment_candidate('save-work-style',passing_session,jsonb_build_object('answers',choices))=result;
 result:=public.assessment_staff(reviewer,'job-detail',g||jsonb_build_object('application',app));
 assert result->'attempts'->0->'score'='{"correct":11,"possible":15}'::jsonb;
 assert result->'attempts'->0->'disc'->>'c'='25';
 assert result->'attempts'->0->'workStyle'='{"fox":8,"hedgehog":12,"total":20}'::jsonb;
 assert public.assessment_staff(adm,'job-detail',g||jsonb_build_object('application',app))->'attempts'->0->'workStyle'=result->'attempts'->0->'workStyle';
 assert public.assessment_staff(next_reviewer,'job-detail',g||jsonb_build_object('application',app))->>'status'='404';
end $$;
rollback;
select 'Hiring flow, HR handoff, 70% gate and work-style reporting passed; rolled back' as result;
