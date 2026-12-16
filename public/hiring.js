import { el, button, notice } from './shared.js';

const orderedLabels = { name:'Candidate name',phone:'Mobile',location:'Location',experience:'Relevant experience',
  notice:'Notice period',licence:'Valid driving licence',dob:'Date of birth',gender:'Gender',marital:'Marital status' };
export const interviewStatuses = {
  interviewing:'With interviewer',
  hr_review:'Ready for HR review',
  closed:'Closed'
};
const interviewerRecommendations = {approved:'Approved',rejected:'Rejected',neutral:'Neutral'};
const legacyRecommendations = {yes:'approved',no:'rejected'};

function wholeYears(date) {
  const [year,month,day]=date.split('-').map(Number);
  const today=new Date();
  const birthdayPending=today.getMonth()+1<month || (today.getMonth()+1===month && today.getDate()<day);
  return today.getFullYear()-year-Number(birthdayPending);
}

export function hiringWorkflow({staff,field,form,replace,format,table,refreshHandoffs}) {
  async function jobs() {
    const [postings,versions] = await Promise.all([staff('jobs'),staff('job-versions')]);
    const jobForm = form('Create job posting',[
      field('Job title','title'),field('Job description','summary','textarea'),
      field('Aptitude assessment','version','text',versions.items
        .map(item=>[item.id,item.name+' v'+item.version+(item.test?' (test)':'')])),
      field('Dummy posting','test','checkbox')
    ],'Create posting',async values=>{
      await staff('job-create',{...values,test:values.test==='on'});
      await jobs();
    });
    const existing=postings.jobs.map(job=>{
      const card=form(job.title+(job.test?' (test)':''),[
        field('Candidate name','name'),field('Candidate email','email','email')
      ],'Create application',async values=>{
        const app=await staff('job-apply',{...values,job:job.id});
        await detail(app.id);
      });
      card.querySelector('h2').after(el('p',job.summary));
      return card;
    });
    replace(jobForm,...existing);
  }

  async function download(id, attempt, kind) {
    const data=await staff('job-file',{application:id,attempt,kind});
    const bytes=Uint8Array.from(atob(data.file),c=>c.charCodeAt(0));
    const url=URL.createObjectURL(new Blob([bytes],{type:data.mime}));
    const ext={'application/pdf':'pdf','image/png':'png','image/jpeg':'jpg','image/webp':'webp'}[data.mime];
    const link=el('a',null,{href:url,download:(kind==='resume'?'resume':'disc-results')+'.'+ext});
    document.body.append(link);
    link.click();
    link.remove();
    setTimeout(()=>URL.revokeObjectURL(url),1000);
  }

  async function detail(id, link) {
    const data=await staff('job-detail',{application:id});
    const closed=data.interviewStatus==='closed';
    const intro=el('section',null,{class:'card'});
    intro.append(el('h2',data.name+(data.test?' (test)':'')),el('p',data.email+' · '+data.title),el('p',data.summary));
    if (data.interviewStatus) intro.append(el('p',interviewStatuses[data.interviewStatus]));
    if (data.closeReason) intro.append(el('p','Closure reason: '+data.closeReason));
    if (link) {
      const output=field('Candidate invitation link','link');
      const input=output.querySelector('input');
      input.readOnly=true;
      input.value=link;
      intro.append(output,button('Copy link',async()=>{
        await navigator.clipboard.writeText(link);
        notice.textContent='Invitation link copied.';
      }));
    }
    const nodes=[intro];
    const dutyLabel=duty=>duty==='hr'?(data.test?'Test HR':'HR'):'Interviewer';
    if (data.panel.length) nodes.push(table(['Team member','Duty'],data.panel.map(p=>[
      p.email,dutyLabel(p.duty)
    ])));
    if (data.pendingInterviewers?.length) nodes.push(table(['Interviewer','Status'],
      data.pendingInterviewers.map(email=>[email,'Waiting for first Workspace sign-in'])));
    if (data.hrComments?.length) {
      const comments=el('section',null,{class:'card'});
      comments.append(el('h3','HR comments'),table(['Author','Comment','Date'],
        data.hrComments.map(comment=>[comment.email,comment.notes,format(comment.at)])));
      nodes.push(comments);
    }
    if (data.canCommentAsHr) nodes.push(form(data.test?'Add test HR comment':'Add HR comment',[
      field('Comment','notes','textarea')
    ],'Post comment',async values=>{
      await staff('job-hr-comment',{...values,application:id});
      await detail(id);
      notice.textContent='HR comment posted.';
    }));

    for (const a of data.attempts) {
      const card=el('section',null,{class:'card'});
      card.append(el('h3',a.submitted?'Assessment submitted':a.revoked?'Invitation revoked':a.started?'Assessment in progress':'Invitation pending'),
        el('p',a.submitted?'Submitted '+format(a.submitted):'Invitation expires '+format(a.expires)));
      if (a.score) {
        const percent=a.score.possible ? ' ('+(a.score.correct/a.score.possible).toLocaleString(undefined,
          {style:'percent',maximumFractionDigits:1})+')' : '';
        card.append(el('p','Aptitude: '+a.score.correct+' / '+a.score.possible+percent));
      }
      if (a.profile) {
        const profile=el('details');
        profile.append(el('summary','Candidate information'));
        for (const [key,label] of Object.entries(orderedLabels)) {
          if (!a.profile[key]) continue;
          const value=key==='dob'?a.profile.dob+' (age '+wholeYears(a.profile.dob)+')':a.profile[key];
          profile.append(el('p',label+': '+value));
        }
        if (a.profile.references?.length) {
          profile.append(el('h4','Manager references'));
          for (const ref of a.profile.references) profile.append(el('p',ref.name+' · '+ref.mobile));
        }
        card.append(profile);
      }
      if (a.resume) card.append(button('Download résumé',()=>download(id,a.id,'resume'),{class:'secondary'}));
      if (a.disc) {
        card.append(el('p','Reported DISC scores: D '+a.disc.d+' · I '+a.disc.i+' · S '+a.disc.s+' · C '+a.disc.c),
          button('Download DISC screenshot',()=>download(id,a.id,'disc'),{class:'secondary'}));
      }
      if (a.workStyle) {
        const {fox,hedgehog,total}=a.workStyle;
        card.append(el('h4','Work-style questionnaire'),
          el('p','Fox (breadth and adaptability): '+fox+' / '+total),
          el('p','Hedgehog (depth and specialization): '+hedgehog+' / '+total),
          el('p','Use these preferences as interview discussion points.'));
      }
      if (a.focusEvents && (a.focusEvents.tabHidden || a.focusEvents.fullscreenExit)) {
        card.append(el('p','Browser events: '+a.focusEvents.tabHidden+' tab hidden, '+a.focusEvents.fullscreenExit+
          ' fullscreen exits. These counts do not establish why the browser lost focus.'));
      }
      if (!closed && !a.revoked && !a.submitted && data.canManage) {
        const action=button('Revoke invitation',async()=>{await staff('revoke',{application:id,invite:a.invite});await detail(id);},
          {class:'secondary'});
        card.append(action);
      }
      if (a.feedback.length) card.append(table(['Reviewer','Role','Recommendation','Written feedback'],
        a.feedback.map(f=>[f.email,dutyLabel(f.duty),
          f.duty==='hr' ? f.recommendation.toUpperCase()
            : interviewerRecommendations[legacyRecommendations[f.recommendation] ?? f.recommendation],f.notes])));
      if (a.submitted && !closed) {
        for (const duty of data.duties) card.append(form(dutyLabel(duty)+' feedback',[
          field('Recommendation','recommendation','text',duty==='hr'
            ? [['','Select Yes or No'],['yes','Yes'],['no','No']]
            : [['','Select a recommendation'],...Object.entries(interviewerRecommendations)]),
          field('Written assessment','notes','textarea')
        ],'Save feedback',async values=>{
          const saved=await staff('job-feedback',{...values,application:id,attempt:a.id,duty});
          await detail(id);
          if (saved.returnedToHr) notice.textContent='Feedback saved. The candidate is back in the HR queue.';
          refreshHandoffs();
        }));
      }
      nodes.push(card);
    }
    if (data.canManage && !closed) {
      const reason=field('Retake reason','reason');
      reason.querySelector('input').required=data.attempts.some(a=>a.id);
      nodes.push(form('Send an assessment invitation',[reason],'Generate candidate link',async values=>{
        const invitation=await staff('invite',{...values,application:id});
        await detail(id,invitation.link);
      }));
      const people=(await staff('panel-staff')).items;
      if (people.length) nodes.push(form('Add interviewer',[
        field('Staff member','reviewer','text',people.map(p=>[p.id,p.email]))
      ],'Assign interviewer',async values=>{
        await staff('job-assign',{...values,application:id});
        await detail(id);
        refreshHandoffs();
      }));
      nodes.push(form('Assign by Workspace email',[
        field('Interviewer’s primary Client First email','email','email')
      ],'Assign by email',async values=>{
        await staff('job-assign-email',{...values,application:id});
        await detail(id);
        refreshHandoffs();
      }));
      if (data.canClose) nodes.push(form('Close hiring process',[
        el('p','This ends further assignments and feedback for this candidate. Submitted results stay on record.'),
        field('Reason for closing','reason','textarea')
      ],'Close process',async values=>{
        await staff('job-close',{...values,application:id});
        await detail(id);
        refreshHandoffs();
      }));
    }
    replace(...nodes);
  }
  return {jobs,detail};
}
