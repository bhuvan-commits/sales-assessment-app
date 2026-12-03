import { screen, notice, el, button, run, request } from './shared.js';
import { hiringWorkflow, interviewStatuses } from './hiring.js';
const staff = (action,body) => request('staff',action,body);
const nav = document.querySelector('#navigation');
const logout = document.querySelector('#logout');
let role;
let handoffButton;
let handoffRequest;
let visibleHandoffs;
const handoffNotice=el('p','',{'role':'status'});
nav.after(handoffNotice);

function field(label,name,type='text',options) {
  const wrapper = el('label',label);
  const input = options ? el('select',null,{name,required:''})
    : type === 'textarea' ? el('textarea',null,{name,required:''})
    : el('input',null,{name,type,required:''});
  if (options) for (const [value,text] of options) input.append(el('option',text,{value}));
  if (type === 'checkbox') input.required = false;
  wrapper.append(input);
  return wrapper;
}

function form(title,fields,label,save) {
  const node = el('form',null,{class:'card'});
  const submit = el('button',label,{type:'submit'});
  node.append(el('h2',title),...fields,submit);
  node.addEventListener('submit',event => {
    event.preventDefault();
    run(submit,() => save(Object.fromEntries(new FormData(node))));
  });
  return node;
}

function replace(...nodes) {
  visibleHandoffs=undefined;
  screen.replaceChildren(...nodes);
}
function format(date) { return date ? new Date(date).toLocaleString() : '—'; }
const hiring=hiringWorkflow({staff,field,form,replace,format,table,refreshHandoffs});
function table(columns, rows) {
  const wrap = el('div',null,{class:'table-scroll card'});
  const grid = el('table');
  const head = grid.createTHead().insertRow();
  columns.forEach(name => head.append(el('th',name,{scope:'col'})));
  const body = grid.createTBody();
  rows.forEach(values => {
    const row = body.insertRow();
    values.forEach(value => row.insertCell().append(value instanceof Node ? value : String(value ?? '—')));
  });
  wrap.append(grid);
  return wrap;
}

function login() {
  role=undefined;
  handoffButton=undefined;
  handoffNotice.textContent='';
  nav.replaceChildren();
  logout.hidden = true;
  const signIn = el('section',null,{class:'card'});
  signIn.append(el('h2','Staff sign-in'),el('p','Use your Client First Google Workspace account.'),button('Continue with Google',async () => {
    const {redirect} = await staff('google-start');
    location.assign(redirect);
  }));
  replace(signIn);
}

async function readHandoffs() {
  const currentButton=handoffButton;
  if (!currentButton) return [];
  handoffRequest ??= staff('job-handoffs').finally(() => { handoffRequest=undefined; });
  const {items}=await handoffRequest;
  if (currentButton===handoffButton) {
    currentButton.textContent=items.length ? 'HR review queue ('+items.length+')' : 'HR review queue';
    const message=items.length===1 ? 'One candidate is ready for your review.'
      : items.length ? items.length+' candidates are ready for your review.' : '';
    if (handoffNotice.textContent!==message) handoffNotice.textContent=message;
    if (visibleHandoffs!==undefined && visibleHandoffs!==JSON.stringify(items)) renderHandoffs(items);
  }
  return items;
}

function refreshHandoffs() {
  if (handoffButton && !document.hidden) readHandoffs().catch(()=>{});
}

function renderHandoffs(items) {
  const intro=el('section',null,{class:'card'});
  intro.append(el('h2','Ready for HR review'),
    el('p',items.length ? 'Open a candidate to review the feedback, assign another interviewer, or close the process.'
      : 'No candidates are waiting for your review.'));
  replace(intro);
  if (items.length) screen.append(table(['Candidate','Role','Feedback received'],items.map(item=>[
    button(item.name+(item.test?' (test)':''),()=>hiring.detail(item.id),{class:'secondary'}),item.role,format(item.updated)
  ])));
  visibleHandoffs=JSON.stringify(items);
}

async function handoffs() {
  renderHandoffs(await readHandoffs());
}

function renderQueue(data) {
  role = data.role;
  logout.hidden = false;
  nav.replaceChildren(button('Hiring queue',queue,{class:'secondary'}));
  if (role !== 'reviewer') {
    handoffButton=button('HR review queue',handoffs,{class:'secondary'});
    nav.append(handoffButton,button('Job postings',hiring.jobs,{class:'secondary'}));
    refreshHandoffs();
  }
  if (role === 'admin') nav.append(button('Assessment builder',builder,{class:'secondary'}),
    button('Audit log',audit,{class:'secondary'}));
  const filters = el('section',null,{class:'card'});
  const lookup = field('Filter by name, email, or role','search','search');
  const applicationStatus=app=>interviewStatuses[app.interviewStatus] ?? app.status;
  const status = field('Status','status','text',[['','All statuses'],
    ...[...new Set(data.applications.map(applicationStatus))].sort().map(value => [value,value])]);
  filters.append(lookup,status);
  const results = el('div');
  function draw() {
    const term = lookup.querySelector('input').value.trim().toLowerCase();
    const selected = status.querySelector('select').value;
    const apps = data.applications.filter(app => (!selected || applicationStatus(app) === selected)
      && (app.name + ' ' + app.email + ' ' + app.role).toLowerCase().includes(term));
    results.replaceChildren(apps.length ? table(['Candidate','Role','Status','Created'],apps.map(app => [
      button(app.name + (app.is_test ? ' (test)' : ''),() => app.posting ? hiring.detail(app.id) : detail(app.id),{class:'secondary'}),
      app.role,applicationStatus(app),format(app.created_at)
    ])) : el('p','No applications match.'));
  }
  filters.addEventListener('input',draw);
  draw();
  replace(filters,results);
  if (role !== 'reviewer') screen.append(button('Create application from job posting',hiring.jobs));
}

async function queue() {
  try { renderQueue(await staff('queue')); }
  catch (error) { if (error.status === 401 || error.status === 403) login(); else throw error; }
}

async function detail(id, link) {
  const data = await staff('detail',{application:id});
  const intro = el('section',null,{class:'card'});
  intro.append(el('h2',data.name + (data.application.is_test ? ' (test)' : '')),
    el('p',data.email + ' · ' + data.role));
  if (link) {
    const invite = field('Invitation link','invite_link');
    const input = invite.querySelector('input');
    input.value = link;
    input.readOnly = true;
    intro.append(invite,button('Copy link',async () => {
      await navigator.clipboard.writeText(link); notice.textContent='Invite link copied.';
    }));
  }
  const nodes = [intro];
  for (const item of data.invites) {
    const card = el('section',null,{class:'card'});
    card.append(el('h3',item.submitted ? 'Submitted attempt' : item.revoked ? 'Revoked invite' : item.started ? 'In progress' : 'Invitation'),
      el('p','Issued ' + format(item.created) + ' · Expires ' + format(item.expires)));
    if (item.retakeReason) card.append(el('p','Retake reason: ' + item.retakeReason));
    if (item.result) {
      const score = item.result;
      card.append(el('p','Objective score: ' + score.correct + ' / ' + score.possible),
        el('p','DISC response counts: ' + Object.entries(score.disc).map(([k,v]) => k + ' ' + v).join(' · ')));
      if (item.sections?.length) card.append(table(['Section','Objective score'],item.sections.map(section => [
        section.title,section.possible == null ? 'DISC profile' : section.correct + ' / ' + section.possible
      ])));
      const responses = el('details');
      responses.append(el('summary','Submitted answers'));
      for (const {prompt,answer} of item.answers ?? []) responses.append(el('p',prompt + ' — ' + answer));
      card.append(responses);
    } else if (!item.revoked && role !== 'reviewer') {
      card.append(button('Revoke invite',async () => {
        await staff('revoke',{application:id,invite:item.id}); await detail(id);
      },{class:'secondary'}));
    }
    nodes.push(card);
  }
  if (data.reviews.length) nodes.push(table(['Decision','Rationale','Recorded'],data.reviews.map(review=>[
    review.decision,review.rationale,format(review.created_at)
  ])));
  if (role !== 'recruiter') {
    const attempts = data.invites.filter(item => item.result);
    if (attempts.length) nodes.push(form('Record decision',[
      field('Attempt','pick','text',attempts.map(item=>[item.attempt + ':' + item.result.revision,format(item.submitted)])),
      field('Decision','decision','text',[['advance','Advance'],['hold','Hold'],['decline','Decline']]),
      field('Rationale','rationale','textarea')
    ],'Save decision',async values => {
      const [attempt,revision] = values.pick.split(':');
      await staff('review',{...values,attempt,revision,application:id}); await detail(id);
    }));
  }
  if (role !== 'reviewer') {
    const [versions,people] = await Promise.all([staff('versions'),staff('staff')]);
    const available = versions.items.filter(v => v.published && v.test===data.application.is_test);
    if (available.length) {
      const reason = field('Retake reason (required after an attempt)','reason');
      reason.querySelector('input').required = data.invites.some(item => item.attempt);
      nodes.push(form('Generate invitation',[
        field('Published assessment','version','text',available.map(v=>[v.id,v.name + ' v' + v.version])),reason
      ],'Generate link',async values => {
        const invite = await staff('invite',{...values,application:id}); await detail(id,invite.link);
      }));
    } else {
      nodes.push(el('p','Publish an assessment version for this application type to generate an invite.'));
    }
    const reviewers = people.items.filter(p => p.active && ['admin','reviewer'].includes(p.role));
    if (reviewers.length) {
      const picker = field('Reviewer','reviewer','text',reviewers.map(p=>[p.id,p.email]));
      if (data.application.reviewer_id) picker.querySelector('select').value = data.application.reviewer_id;
      nodes.push(form('Assign reviewer',[picker],'Assign',async values=>{
        await staff('assign',{...values,application:id}); await detail(id);
      }));
    }
  }
  replace(...nodes);
}

const sample = [{position:1,title:'Aptitude',seconds:900,kind:'objective',questions:[
  {position:1,prompt:'Replace this practice prompt before publishing.',options:['Option A','Option B'],correct:0}
]}];
async function builder() {
  const {items} = await staff('versions');
  const drafts = items.filter(item=>!item.published);
  const content = field('Sections and questions (JSON)','content','textarea');
  content.querySelector('textarea').value = JSON.stringify(sample,null,2);
  const draft = form('Create a draft version',[field('Assessment name','name'),field('Dummy assessment','test','checkbox'),content],
    'Save draft',async data => {
      let sections;
      try { sections=JSON.parse(data.content); } catch { throw new Error('Enter valid JSON.'); }
      if (!Array.isArray(sections) || !sections.length) throw new Error('Enter at least one section.');
      await staff('draft',{name:data.name,test:data.test==='on',sections}); await builder();
    });
  const instructions = el('p','Use kind "objective" with a zero-based correct index. For kind "disc", replace correct with a traits array matching the options. Use unique positions within each section and assessment.');
  draft.insertBefore(instructions,content);
  const list = table(['Assessment','Version','Type','Status'],items.map(item=>[
    item.name,item.version,item.test ? 'Dummy' : 'Live',item.published ? 'Published ' + format(item.published) : 'Draft'
  ]));
  const nodes = [list,draft];
  if (drafts.length) nodes.push(form('Publish a version',[
    field('Draft','version','text',drafts.map(item=>[item.id,item.name + ' v' + item.version])),
    el('p','Publishing freezes the questions and scoring rules for this version.')
  ],'Publish',async data=>{
    await staff('publish',data); await builder();
  }));
  replace(...nodes);
}

async function audit() {
  const {items} = await staff('audit');
  replace(table(['Event','Time','Actor ID','Record ID'],items.map(item=>[
    item.action,format(item.created_at),item.actor,item.subject
  ])));
}

logout.addEventListener('click',() => run(logout,async () => { await staff('logout'); login(); }));
setInterval(refreshHandoffs,30000);
document.addEventListener('visibilitychange',refreshHandoffs);
const callback = new URLSearchParams(location.search);
if (callback.has('code') || callback.has('error')) {
  history.replaceState(null,'','/admin');
  const code = callback.get('code');
  if (code) {
    staff('google-complete',{code}).then(renderQueue).catch(error => {
      login();
      notice.textContent=error.message;
    });
  } else {
    login();
    notice.textContent='Google sign-in could not be completed. Please try again.';
  }
} else {
  queue().catch(error => { notice.textContent=error.message; login(); });
}
