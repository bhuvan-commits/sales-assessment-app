begin;

alter table assessment.interview_feedback
 drop constraint interview_feedback_recommendation_check,
 add constraint interview_feedback_recommendation_check check (
  recommendation in ('yes','no')
  or (duty='interviewer' and recommendation in ('approved','rejected','neutral'))
 );

-- Replace only the feedback validation in the existing hiring function.
do $$
declare
 definition text:=pg_get_functiondef('assessment.assessment_hiring_staff(uuid,text,jsonb)'::regprocedure);
 original constant text:=$previous$
  choice:=body->>'recommendation'; duty_type:=body->>'duty';
  if choice not in ('yes','no') or length(trim(coalesce(body->>'notes',''))) not between 1 and 5000
   or not exists(select 1 from interview_panel ip where ip.application_id=app.id and ip.reviewer_id=actor and ip.duty=duty_type)
  then return jsonb_build_object('status',403,'error','An assigned role, written feedback and a Yes or No are required.'); end if;
$previous$;
 replacement constant text:=$next$
  choice:=body->>'recommendation'; duty_type:=body->>'duty';
  if duty_type='interviewer' then
   -- Accept forms opened before the update and store the equivalent new value.
   choice:=case choice when 'yes' then 'approved' when 'no' then 'rejected' else choice end;
  end if;
  if choice is null or not (
    (duty_type='hr' and choice in ('yes','no'))
    or (duty_type='interviewer' and choice in ('approved','rejected','neutral'))
   ) or length(trim(coalesce(body->>'notes',''))) not between 1 and 5000
   or not exists(select 1 from interview_panel ip where ip.application_id=app.id and ip.reviewer_id=actor and ip.duty=duty_type)
  then return jsonb_build_object('status',403,'error','Choose a recommendation and enter written feedback for your assigned role.'); end if;
$next$;
begin
 if (length(definition)-length(replace(definition,original,'')))<>length(original) then
  raise exception 'Unexpected interviewer feedback validation';
 end if;
 execute replace(definition,original,replacement);
end $$;

commit;
