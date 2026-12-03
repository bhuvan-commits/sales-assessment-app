begin;

create function public.assessment_staff(actor uuid, action text, body jsonb)
returns jsonb language plpgsql security invoker
set search_path = assessment, pg_catalog as $$
declare
  access_role text;
  application applications;
  assessment_key uuid;
  version_key uuid;
  section_key uuid;
  item_key uuid;
  role_key uuid;
  candidate_key uuid;
  invitation_key uuid;
  item jsonb;
  section jsonb;
  result jsonb;
  test_only boolean;
begin
  select role into access_role from staff_memberships where user_id=actor and active;
  if access_role is null then return jsonb_build_object('status',403,'error','Staff access is required.'); end if;

  if action = 'queue' then
    select coalesce(jsonb_agg(to_jsonb(entry) order by entry.created_at desc),'[]') into result
      from (
        select a.id,a.created_at,a.is_test,c.name,c.email,r.name as role,
          coalesce((select ar.decision from application_reviews ar where ar.application_id=a.id
            order by ar.created_at desc limit 1),
            (select case when t.submitted_at is not null then 'submitted'
              when i.revoked_at is not null then 'revoked'
              when t.id is not null then 'in progress'
              when i.expires_at<=now() then 'expired' else 'invited' end
              from invites i left join attempts t on t.invite_id=i.id
              where i.application_id=a.id order by i.created_at desc limit 1), 'new') as status
        from applications a join candidates c on c.id=a.candidate_id join roles r on r.id=a.role_id
        where access_role<>'reviewer' or a.reviewer_id=actor
        order by a.created_at desc limit 250
      ) entry;
    return jsonb_build_object('role',access_role,'applications',result);
  end if;

  if action in ('versions','staff') and access_role <> 'reviewer' then
    if action='versions' then
      select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'name',a.name,'version',v.version,
        'published',v.published_at,'test',a.is_test) order by a.name,v.version desc),'[]') into result
        from assessment_versions v join assessments a on a.id=v.assessment_id
        where v.published_at is not null or access_role='admin';
    else
      select coalesce(jsonb_agg(jsonb_build_object('id',s.user_id,'email',u.email,'role',s.role,
        'active',s.active) order by u.email),'[]') into result
        from staff_memberships s join auth.users u on u.id=s.user_id
        where access_role='admin' or s.active and s.role in ('reviewer','admin');
    end if;
    return jsonb_build_object('items',result);
  end if;

  if action='create' and access_role in ('admin','recruiter') then
    insert into roles(name) values(trim(body->>'role')) on conflict(name) do update set name=excluded.name
      returning id into role_key;
    insert into candidates(name,email) values(trim(body->>'name'),lower(trim(body->>'email')))
      on conflict(email) do update set name=excluded.name returning id into candidate_key;
    insert into applications(candidate_id,role_id,is_test)
      values(candidate_key,role_key,coalesce((body->>'test')::boolean,false)) returning * into application;
    insert into audit_events(actor,action,subject) values(actor,'application.created',application.id);
    return jsonb_build_object('id',application.id);
  end if;

  if action='draft' and access_role='admin' then
    test_only := coalesce((body->>'test')::boolean,false);
    insert into assessments(name,is_test) values(trim(body->>'name'),test_only)
      on conflict(name,is_test) do update set name=excluded.name returning id into assessment_key;
    insert into assessment_versions(assessment_id,version)
      select assessment_key,coalesce(max(version),0)+1 from assessment_versions where assessment_id=assessment_key
      returning id into version_key;
    for section in select value from jsonb_array_elements(body->'sections') loop
      insert into sections(version_id,position,title,instructions,seconds,kind)
        values(version_key,(section->>'position')::int,section->>'title',coalesce(section->>'instructions',''),
          (section->>'seconds')::int,section->>'kind') returning id into section_key;
      for item in select value from jsonb_array_elements(section->'questions') loop
        insert into questions(section_id,position,prompt,options)
          values(section_key,(item->>'position')::int,item->>'prompt',
            array(select jsonb_array_elements_text(item->'options'))) returning id into item_key;
        if (section->>'kind'='objective' and coalesce((item->>'correct')::int,-1)
            not between 0 and jsonb_array_length(item->'options')-1)
           or (section->>'kind'='disc' and (
             jsonb_array_length(item->'traits') is distinct from jsonb_array_length(item->'options')
             or exists(select 1 from jsonb_array_elements_text(item->'traits') t(x)
               where x is null or x not in ('D','I','S','C'))
           )) then raise exception 'Invalid scoring key'; end if;
        insert into scoring_keys(question_id,correct_index,traits)
          values(item_key,case when section->>'kind'='objective' then (item->>'correct')::int end,
            case when section->>'kind'='disc' then array(select jsonb_array_elements_text(item->'traits')) end);
      end loop;
    end loop;
    insert into audit_events(actor,action,subject) values(actor,'version.drafted',version_key);
    return jsonb_build_object('id',version_key);
  end if;

  if action='publish' and access_role='admin' then
    select id into version_key from assessment_versions where id::text=body->>'version' and published_at is null
      for update;
    if version_key is null or not exists(select 1 from sections where version_id=version_key)
      or exists(select 1 from sections s where s.version_id=version_key and
        not exists(select 1 from questions q where q.section_id=s.id)) then
      return jsonb_build_object('status',409,'error','Choose a complete draft.');
    end if;
    update assessment_versions set published_at=clock_timestamp() where id=version_key;
    insert into audit_events(actor,action,subject) values(actor,'version.published',version_key);
    return jsonb_build_object('id',version_key);
  end if;

  if action='audit' and access_role='admin' then
    select coalesce(jsonb_agg(to_jsonb(e) order by e.id desc),'[]') into result
      from (select * from audit_events order by id desc limit 100) e;
    return jsonb_build_object('items',result);
  end if;

  if action='access' and access_role='admin' then
    select id into candidate_key from auth.users where lower(email)=lower(trim(body->>'email'));
    if candidate_key is null or candidate_key=actor then
      return jsonb_build_object('status',409,'error','Select another existing Supabase Auth account.');
    end if;
    insert into staff_memberships(user_id,role,active)
      values(candidate_key,body->>'role',(body->>'active')::boolean)
      on conflict(user_id) do update set role=excluded.role,active=excluded.active;
    insert into audit_events(actor,action,subject) values(actor,'staff.access_changed',candidate_key);
    return jsonb_build_object('id',candidate_key);
  end if;

  select * into application from applications a where a.id::text=body->>'application'
    and (access_role<>'reviewer' or a.reviewer_id=actor) for update;
  if application.id is null then return jsonb_build_object('status',404,'error','Application unavailable.'); end if;
  if action='detail' then
    return (select jsonb_build_object('application',to_jsonb(application),'name',c.name,'email',c.email,
      'role',r.name,'invites',coalesce((
        select jsonb_agg(jsonb_build_object('id',i.id,'expires',i.expires_at,'revoked',i.revoked_at,
          'created',i.created_at,'retakeReason',i.retake_reason,'attempt',t.id,'started',t.started_at,
          'submitted',t.submitted_at,'result',(select to_jsonb(ar) from attempt_results ar
             where ar.attempt_id=t.id order by revision desc limit 1),
          'sections',(select jsonb_agg(to_jsonb(sr)||jsonb_build_object('title',s.title) order by s.position)
             from section_results sr join sections s on s.id=sr.section_id where sr.attempt_id=t.id),
          'answers',(select jsonb_agg(jsonb_build_object('prompt',q.prompt,'answer',q.options[res.answer_index+1])
             order by s.position,q.position) from responses res join questions q on q.id=res.question_id
             join sections s on s.id=q.section_id where res.attempt_id=t.id and t.submitted_at is not null))
          order by i.created_at desc)
        from invites i left join attempts t on t.invite_id=i.id where i.application_id=application.id),'[]'),
      'reviews',coalesce((select jsonb_agg(to_jsonb(rev) order by rev.created_at desc)
        from application_reviews rev where rev.application_id=application.id),'[]'))
      from candidates c join roles r on r.id=application.role_id where c.id=application.candidate_id);
  end if;

  if action='assign' and access_role in ('admin','recruiter') then
    select user_id into candidate_key from staff_memberships where active and role in ('reviewer','admin')
      and user_id::text=body->>'reviewer';
    if candidate_key is null then return jsonb_build_object('status',400,'error','Choose a reviewer.'); end if;
    update applications set reviewer_id=candidate_key where id=application.id;
    insert into audit_events(actor,action,subject) values(actor,'application.assigned',application.id);
    return jsonb_build_object('id',application.id);
  end if;

  if action='invite' and access_role in ('admin','recruiter') then
    select v.id into version_key from assessment_versions v join assessments a on a.id=v.assessment_id
      where v.id::text=body->>'version' and v.published_at is not null and a.is_test=application.is_test;
    if version_key is null then return jsonb_build_object('status',400,'error','Select a matching published version.'); end if;
    if exists(select 1 from invites i join attempts t on t.invite_id=i.id where i.application_id=application.id)
      and length(trim(coalesce(body->>'reason','')))=0 then
      return jsonb_build_object('status',400,'error','Provide a reason for the retake.');
    end if;
    update invites set revoked_at=clock_timestamp() where application_id=application.id
      and revoked_at is null and redeemed_at is null and expires_at>clock_timestamp();
    insert into invites(application_id,version_id,token_hash,expires_at,issued_by,retake_reason)
      values(application.id,version_key,body->>'token_hash',clock_timestamp()+interval '7 days',actor,
        nullif(trim(body->>'reason'),'')) returning id into invitation_key;
    insert into audit_events(actor,action,subject) values(actor,'invite.issued',invitation_key);
    return jsonb_build_object('id',invitation_key);
  end if;

  if action='revoke' and access_role in ('admin','recruiter') then
    update invites set revoked_at=clock_timestamp() where id::text=body->>'invite' and application_id=application.id
      and revoked_at is null and not exists(select 1 from attempts t where t.invite_id=invites.id and t.submitted_at is not null)
      returning id into invitation_key;
    if invitation_key is null then return jsonb_build_object('status',409,'error','Invite cannot be revoked.'); end if;
    insert into audit_events(actor,action,subject) values(actor,'invite.revoked',invitation_key);
    return jsonb_build_object('id',invitation_key);
  end if;

  if action='review' and access_role in ('admin','reviewer') then
    select ar.attempt_id into item_key from attempt_results ar join attempts t on t.id=ar.attempt_id
      join invites i on i.id=t.invite_id where i.application_id=application.id and ar.attempt_id::text=body->>'attempt'
      and ar.revision::text=body->>'revision' and t.submitted_at is not null;
    if item_key is null then return jsonb_build_object('status',400,'error','Select a scored attempt.'); end if;
    insert into application_reviews(application_id,attempt_id,revision,reviewer_id,decision,rationale)
      values(application.id,item_key,(body->>'revision')::int,actor,body->>'decision',trim(body->>'rationale'))
      returning id into item_key;
    insert into audit_events(actor,action,subject) values(actor,'review.recorded',item_key);
    return jsonb_build_object('id',item_key);
  end if;
  return jsonb_build_object('status',403,'error','This action is unavailable for your role.');
end $$;

grant select(id,email) on auth.users to service_role;
grant insert,update on assessment.roles,assessment.candidates,assessment.applications,
  assessment.staff_memberships,assessment.assessments,assessment.assessment_versions to service_role;
grant insert on assessment.sections,assessment.questions,assessment.scoring_keys,
  assessment.application_reviews,assessment.audit_events to service_role;
grant usage on sequence assessment.audit_events_id_seq to service_role;
revoke all on function public.assessment_staff(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.assessment_staff(uuid,text,jsonb) to service_role;
commit;
