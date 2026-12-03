begin;
alter function public.assessment_staff(uuid,text,jsonb) rename to assessment_panel_staff;
alter function public.assessment_panel_staff(uuid,text,jsonb) set schema assessment;

create function public.assessment_staff(actor uuid, action text, body jsonb)
returns jsonb language plpgsql security invoker set search_path=assessment,pg_catalog as $$
declare response jsonb; versions jsonb;
begin
 if action='job-create' and body->'test' is distinct from 'true'::jsonb
   and not exists(select 1 from exam_banks where version_id::text=body->>'version') then
  return jsonb_build_object('status',400,'error','Select the published randomized aptitude bank for a live posting.');
 end if;
 response:=assessment.assessment_panel_staff(actor,action,body);
 if action='job-versions' and not (response ? 'error') then
   select coalesce(jsonb_agg(item order by ord),'[]') into versions
   from jsonb_array_elements(response->'items') with ordinality as v(item,ord)
   where item->'test'='true'::jsonb or exists(select 1 from exam_banks b where b.version_id::text=item->>'id');
   return jsonb_build_object('items',versions);
 end if;
 return response;
end $$;
revoke all on function public.assessment_staff(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.assessment_staff(uuid,text,jsonb) to service_role;

update assessment.job_postings p set version_id=new.id
 from assessment.assessments a
  join assessment.assessment_versions old on old.assessment_id=a.id and old.version=1
  join assessment.assessment_versions new on new.assessment_id=a.id and new.version=2
  join assessment.exam_banks bank on bank.version_id=new.id
 where p.version_id=old.id and not p.is_test and a.name='Private Sales Aptitude' and not a.is_test;
commit;
