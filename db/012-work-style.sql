begin;

create table assessment.work_style_questions (
 position smallint primary key check (position > 0),
 prompt text not null,
 hedgehog_option text not null,
 fox_option text not null
);
create table assessment.work_style_results (
 attempt_id uuid primary key references assessment.attempts,
 hedgehog_count smallint not null,
 question_count smallint not null check (question_count > 0),
 check (hedgehog_count between 0 and question_count)
);
alter table assessment.work_style_questions enable row level security;
alter table assessment.work_style_results enable row level security;
grant select on assessment.work_style_questions,assessment.work_style_results to service_role;
grant insert on assessment.work_style_results to service_role;

insert into assessment.work_style_questions values
 (1,'When I think about my career, I see myself as…','An expert in a particular area.','Competent and interested in several areas.'),
 (2,'I usually introduce myself to colleagues or clients by describing…','My main profession or area of expertise.','The different skills I can bring to the work.'),
 (3,'When learning something new, I tend to…','Go deep in a few areas that hold my interest over time.','Explore a wide range of topics.'),
 (4,'My approach to career development is to…','Build on work I already know well.','Reinvent my skill set from time to time.'),
 (5,'When choosing a project, I prefer…','Work in an area where I already feel confident.','Work in a new area that stretches me.'),
 (6,'When I know a subject well, people tend to describe me as…','Firm in my views.','Open to changing my mind.'),
 (7,'When it comes to my personal style, I usually…','Stick with a style I know suits me.','Try something different, even if it feels bold.'),
 (8,'Looking back, I sometimes…','Stick with an approach longer than I should.','Change course before I have thought it through.'),
 (9,'I learn best by…','Working through a problem on my own.','Working with people I respect and learning from them.'),
 (10,'When planning my career, I tend to think…','My main area of expertise will stay relevant for some time.','It is hard to predict what will stay relevant, so I build skills in several areas.'),
 (11,'In general, I am drawn to…','Familiar options that offer some security.','New experiences that involve some uncertainty.'),
 (12,'I expect my main areas of expertise to…','Keep developing without changing too quickly.','Change quickly as new methods or technology emerge.'),
 (13,'People sometimes say I…','Hold on to a position after the evidence has changed.','Change my view before there is enough evidence.'),
 (14,'When a new method or technology appears, I can be…','Too cautious about trying it.','Too quick to try it.'),
 (15,'When I receive critical feedback, I sometimes…','Dismiss feedback that conflicts with how I see myself.','Accept feedback before checking whether it is accurate.'),
 (16,'When solving a problem, I tend to…','Start with a method I already know works.','Choose a different method for each situation.'),
 (17,'One thing I would like to improve is…','Being more flexible when plans change.','Sticking with an approach longer before changing it.'),
 (18,'In new situations or with new people, my colleagues tend to describe me as…','Careful at first.','Comfortable getting involved right away.'),
 (19,'How I think about my work is that…','It is central to how I define myself.','It is important, and it is one part of how I define myself.'),
 (20,'When I have several things to do, I prefer to…','Complete one before moving to the next.','Keep several tasks going at once.');

-- The option order stays the same on reload but varies by question and attempt.
create function assessment.work_style_hedgehog_index(attempt_id uuid, question_position smallint)
returns integer language sql immutable strict set search_path=pg_catalog as $$
 select get_byte(decode(md5(attempt_id::text||':'||question_position::text),'hex'),0) % 2
$$;
revoke all on function assessment.work_style_hedgehog_index(uuid,smallint) from public;
grant execute on function assessment.work_style_hedgehog_index(uuid,smallint) to service_role;

alter function public.assessment_candidate(text,text,jsonb) rename to assessment_candidate_aptitude;
alter function public.assessment_candidate_aptitude(text,text,jsonb) set schema assessment;

create function public.assessment_candidate(action text, credential text, body jsonb)
returns jsonb language plpgsql security invoker set search_path=assessment,pg_catalog as $$
declare
 result jsonb;
 effective_credential text;
 attempt_key uuid;
 version_key uuid;
 correct_count integer;
 possible_count integer;
 question_count integer;
 hedgehog_count integer;
begin
 if action not in ('redeem','state','close','submit','save-work-style') then
  return assessment_candidate_aptitude(action,credential,body);
 end if;

 result:=case when action in ('submit','save-work-style')
   then assessment_candidate_aptitude('state',credential,'{}')
   else assessment_candidate_aptitude(action,credential,body) end;

 if result->>'state' is distinct from 'ready' then
  if action='submit' and not (result ? 'error') then
   return assessment_candidate_aptitude(action,credential,body);
  end if;
  if action='save-work-style' and not (result ? 'error') and result->>'state' is distinct from 'submitted' then
   return jsonb_build_object('status',409,'error','Finish the previous steps first.');
  end if;
  if result->>'state'='submitted' and exists(
    select 1 from work_style_results w where w.attempt_id=(result->>'receipt')::uuid
  ) then
   return result||jsonb_build_object('workStyleCompleted',true);
  end if;
  return result;
 end if;

 effective_credential:=case when action='redeem' then body->>'session_hash' else credential end;
 select t.id,i.version_id into attempt_key,version_key
 from attempts t join invites i on i.id=t.invite_id
 join applications a on a.id=i.application_id
 where t.session_hash=effective_credential and a.posting_id is not null
  and exists(select 1 from candidate_disc d where d.attempt_id=t.id);

 if attempt_key is not null then
  with delivered(id) as (
   select x.question_id from exam_questions x where x.attempt_id=attempt_key
   union all
   select q.id from sections s join questions q on q.section_id=s.id
   where s.version_id=version_key and s.kind='objective'
    and not exists(select 1 from exam_banks b where b.version_id=version_key)
  )
  select count(*) filter(where r.answer_index=k.correct_index),count(*) into correct_count,possible_count
  from delivered d join scoring_keys k on k.question_id=d.id
   left join responses r on r.question_id=d.id and r.attempt_id=attempt_key;
 end if;

 if not coalesce(possible_count>0 and correct_count*100>=possible_count*70,false) then
  if action='save-work-style' then
   return jsonb_build_object('status',409,'error','This questionnaire is unavailable.');
  end if;
  if action='submit' then return assessment_candidate_aptitude(action,credential,body); end if;
  return result;
 end if;

 if action='save-work-style' then
  select count(*) into question_count from work_style_questions;
  if jsonb_typeof(body->'answers') is distinct from 'array' then
   return jsonb_build_object('status',422,'error','Choose one answer for each question.');
  end if;
  if jsonb_array_length(body->'answers')<>question_count or exists(
    select 1 from jsonb_array_elements(body->'answers') as a(answer)
    where a.answer not in ('0'::jsonb,'1'::jsonb)
  ) then
   return jsonb_build_object('status',422,'error','Choose one answer for each question.');
  end if;
  select count(*) filter(where (a.answer::text)::numeric=work_style_hedgehog_index(attempt_key,q.position)) into hedgehog_count
  from jsonb_array_elements(body->'answers') with ordinality as a(answer,position)
  join work_style_questions q on q.position=a.position;

  result:=assessment_candidate_aptitude('submit',credential,'{}');
  if result->>'state'='submitted' then
   insert into work_style_results values(attempt_key,hedgehog_count,question_count);
   result:=result||jsonb_build_object('workStyleCompleted',true);
  end if;
  return result;
 end if;

 -- An older page can still finish Aptitude, but must reload before final submission.
 if body->'workStyleClient' is distinct from 'true'::jsonb then
  if action='submit' then return jsonb_build_object('status',409,'error','Reload this page to continue your assessment.'); end if;
  return result;
 end if;
 return jsonb_build_object('state','work-style','questions',(
   select jsonb_agg(jsonb_build_object('id',q.position,'prompt',q.prompt,'options',
    case when work_style_hedgehog_index(attempt_key,q.position)=0
      then jsonb_build_array(q.hedgehog_option,q.fox_option)
      else jsonb_build_array(q.fox_option,q.hedgehog_option) end) order by q.position)
   from work_style_questions q
 ));
end $$;
revoke all on function public.assessment_candidate(text,text,jsonb) from public,anon,authenticated;
grant execute on function public.assessment_candidate(text,text,jsonb) to service_role;

alter function public.assessment_staff(uuid,text,jsonb) rename to assessment_staff_handoff;
alter function public.assessment_staff_handoff(uuid,text,jsonb) set schema assessment;

create function public.assessment_staff(actor uuid, action text, body jsonb)
returns jsonb language plpgsql security invoker set search_path=assessment,pg_catalog as $$
declare
 result jsonb;
begin
 result:=assessment_staff_handoff(actor,action,body);
 if action<>'job-detail' or result ? 'error' then return result; end if;
 return result||jsonb_build_object('attempts',coalesce((
  select jsonb_agg(entry||jsonb_build_object('workStyle',case when w.attempt_id is not null then
    jsonb_build_object('hedgehog',w.hedgehog_count,'fox',w.question_count-w.hedgehog_count,'total',w.question_count) end)
    order by ord)
  from jsonb_array_elements(result->'attempts') with ordinality as entries(entry,ord)
  left join work_style_results w on w.attempt_id=(entry->>'id')::uuid and entry->>'submitted' is not null
 ),'[]'::jsonb));
end $$;
revoke all on function public.assessment_staff(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.assessment_staff(uuid,text,jsonb) to service_role;

commit;
