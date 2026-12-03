begin;

create function public.assessment_candidate(action text, credential text, body jsonb)
returns jsonb language plpgsql security invoker
set search_path = assessment, pg_catalog as $$
declare
  invitation invites;
  attempt attempts;
  section sections;
  delivery attempt_sections;
  question questions;
  answer int;
  payload jsonb;
  started timestamptz;
begin
  if action = 'redeem' then
    select * into invitation from invites where token_hash=credential for update;
    if invitation.id is null or invitation.revoked_at is not null
      or invitation.expires_at <= clock_timestamp() then
      return jsonb_build_object('status',410,'error','This invite is unavailable.');
    end if;
    insert into attempts(invite_id,session_hash) values(invitation.id,body->>'session_hash')
      on conflict (invite_id) do nothing;
    update invites set redeemed_at=coalesce(redeemed_at,clock_timestamp()) where id=invitation.id;
    credential := body->>'session_hash';
    action := 'state';
  end if;

  select a.* into attempt from attempts a
    join invites i on i.id=a.invite_id
    where a.session_hash=credential and i.revoked_at is null
      and a.started_at > clock_timestamp()-interval '7 days' for update of a;
  if attempt.id is null then
    return jsonb_build_object('status',401,'error','Open your invitation link to continue.');
  end if;
  if attempt.submitted_at is not null then
    return jsonb_build_object('state','submitted','receipt',attempt.id,'submittedAt',attempt.submitted_at);
  end if;

  select * into invitation from invites where id=attempt.invite_id;
  select s.* into section from sections s
    left join attempt_sections d on d.attempt_id=attempt.id and d.section_id=s.id
    where s.version_id=invitation.version_id and d.closed_at is null
    order by s.position limit 1;
  select * into delivery from attempt_sections where attempt_id=attempt.id and section_id=section.id;
  if delivery.deadline <= clock_timestamp() then
    update attempt_sections set closed_at=delivery.deadline
      where attempt_id=attempt.id and section_id=section.id;
    if action = 'answer' then
      return jsonb_build_object('status',409,'error','This section has ended.');
    end if;
    select s.* into section from sections s where s.version_id=invitation.version_id
      and s.position > section.position order by s.position limit 1;
    delivery := null;
  end if;

  case action
    when 'begin' then
      if section.id is null or body->>'section' is distinct from section.id::text then
        return jsonb_build_object('status',409,'error','Reload to see your current section.');
      end if;
      if delivery.section_id is null then
        started := clock_timestamp();
        insert into attempt_sections(attempt_id,section_id,opened_at,deadline)
          values(attempt.id,section.id,started,started+make_interval(secs=>section.seconds))
          returning * into delivery;
      end if;
    when 'answer' then
      if delivery.section_id is null then
        return jsonb_build_object('status',409,'error','This section is closed.');
      end if;
      select * into question from questions where section_id=section.id and id::text=body->>'question';
      if question.id is null or jsonb_typeof(body->'answer') is distinct from 'number'
        or body->>'answer' !~ '^[0-7]$' then
        return jsonb_build_object('status',400,'error','Choose a valid answer.');
      end if;
      answer := (body->>'answer')::int;
      if answer >= cardinality(question.options) then
        return jsonb_build_object('status',400,'error','Choose a valid answer.');
      end if;
      insert into responses(attempt_id,question_id,answer_index) values(attempt.id,question.id,answer)
        on conflict(attempt_id,question_id) do update
          set answer_index=excluded.answer_index,updated_at=clock_timestamp();
      return jsonb_build_object('saved',true);
    when 'close' then
      if delivery.section_id is not null and section.id::text=body->>'section' then
        update attempt_sections set closed_at=clock_timestamp()
          where attempt_id=attempt.id and section_id=section.id;
        select s.* into section from sections s where s.version_id=invitation.version_id
          and s.position > section.position order by s.position limit 1;
        delivery := null;
      end if;
    when 'submit' then
      if section.id is not null then
        return jsonb_build_object('status',409,'error','Complete all sections before submitting.');
      end if;
      insert into attempt_results(attempt_id,revision,correct,possible,disc)
        select attempt.id,1,
          count(*) filter(where s.kind='objective' and r.answer_index=k.correct_index),
          count(*) filter(where s.kind='objective'),
          jsonb_build_object('D',count(*) filter(where k.traits[r.answer_index+1]='D'),
            'I',count(*) filter(where k.traits[r.answer_index+1]='I'),
            'S',count(*) filter(where k.traits[r.answer_index+1]='S'),
            'C',count(*) filter(where k.traits[r.answer_index+1]='C'))
        from sections s join questions q on q.section_id=s.id join scoring_keys k on k.question_id=q.id
        left join responses r on r.question_id=q.id and r.attempt_id=attempt.id
        where s.version_id=invitation.version_id;
      insert into section_results(attempt_id,revision,section_id,correct,possible,disc)
        select attempt.id,1,s.id,
          case when s.kind='objective' then count(*) filter(where r.answer_index=k.correct_index) end,
          case when s.kind='objective' then count(*) end,
          case when s.kind='disc' then jsonb_build_object(
            'D',count(*) filter(where k.traits[r.answer_index+1]='D'),
            'I',count(*) filter(where k.traits[r.answer_index+1]='I'),
            'S',count(*) filter(where k.traits[r.answer_index+1]='S'),
            'C',count(*) filter(where k.traits[r.answer_index+1]='C')) end
        from sections s join questions q on q.section_id=s.id join scoring_keys k on k.question_id=q.id
        left join responses r on r.question_id=q.id and r.attempt_id=attempt.id
        where s.version_id=invitation.version_id group by s.id,s.kind;
      update attempts set submitted_at=clock_timestamp() where id=attempt.id returning * into attempt;
      return jsonb_build_object('state','submitted','receipt',attempt.id,'submittedAt',attempt.submitted_at);
    when 'state' then null;
    else return jsonb_build_object('status',404,'error','Unknown action.');
  end case;

  if section.id is null then return jsonb_build_object('state','ready'); end if;
  if delivery.section_id is not null then
    select jsonb_agg(jsonb_build_object('id',q.id,'prompt',q.prompt,'options',q.options,
      'answer',r.answer_index) order by q.position) into payload
      from questions q left join responses r on r.question_id=q.id and r.attempt_id=attempt.id
      where q.section_id=section.id;
  end if;
  return jsonb_build_object('state',case when delivery.section_id is null then 'between' else 'active' end,
    'section',section.id,'title',section.title,'instructions',section.instructions,
    'due',delivery.deadline,'serverTime',clock_timestamp(),'seconds',section.seconds,'questions',payload);
end $$;

grant select on all tables in schema assessment to service_role;
grant insert,update on assessment.attempts,assessment.attempt_sections,assessment.responses,assessment.invites to service_role;
grant insert on assessment.attempt_results,assessment.section_results to service_role;
revoke all on function public.assessment_candidate(text,text,jsonb) from public, anon, authenticated;
grant execute on function public.assessment_candidate(text,text,jsonb) to service_role;
commit;
