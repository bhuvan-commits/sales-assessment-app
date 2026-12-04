import { screen, notice, el, button, request, run } from './shared.js';
import { renderIntake } from './intake.js';
let clock;
let activeMonitored=false;
let hasFullscreen=false;
const candidate = (action, body) => request('candidate',action,{...body,workStyleClient:true});
const progress = document.querySelector('#candidate-progress');
const workStyleStep = document.querySelector('#work-style-step');

function showStage({state,workStyleCompleted}) {
  document.body.dataset.stage = state;
  workStyleStep.hidden = state!=='work-style' && !workStyleCompleted;
  progress.classList.toggle('has-work-style',!workStyleStep.hidden);
  const current = {profile:0,'external-disc':1,between:2,active:2,ready:2,'work-style':3,
    submitted:workStyleCompleted?4:3}[state];
  progress.hidden = current === undefined || state === 'active';
  for (const [index, item] of [...progress.children].entries()) {
    item.classList.toggle('step-complete', index < current);
    if (index === current) item.setAttribute('aria-current','step');
    else item.removeAttribute('aria-current');
  }
}

function event(kind) {
  if (!activeMonitored) return;
  candidate('exam-event',{kind}).catch(()=>{});
}

document.addEventListener('visibilitychange',()=>{
  if (document.hidden) event('tab_hidden');
});
document.addEventListener('fullscreenchange',()=>{
  if (!activeMonitored) return;
  if (document.fullscreenElement) hasFullscreen=true;
  else if (hasFullscreen) {
    hasFullscreen=false;
    event('fullscreen_exit');
  }
});

function enterFullscreen() {
  return document.documentElement.requestFullscreen?.().catch(()=>{});
}

function renderWorkStyle(questions) {
  const title=el('h2','Work-style questionnaire',{tabindex:'-1'});
  const form=el('form');
  const submit=el('button','Submit assessment',{type:'submit'});
  for (const {id,prompt,options} of questions) {
    const field=el('fieldset');
    field.append(el('legend',id+'. '+prompt));
    options.forEach((option,index) => {
      const label=el('label');
      label.append(el('input',null,{type:'radio',name:'question-'+id,value:index,required:''}),
        document.createTextNode(option));
      field.append(label);
    });
    form.append(field);
  }
  form.append(submit);
  form.addEventListener('submit',event=>{
    event.preventDefault();
    run(submit,async()=>{
      const choices=new FormData(form);
      const answers=questions.map(q=>Number(choices.get('question-'+q.id)));
      render(await candidate('save-work-style',{answers}));
    });
  });
  screen.append(title,el('p','Choose the option that better describes how you tend to work. There are no right or wrong answers. The hiring team will review your responses.'),form);
  title.focus();
}

function render(data) {
  clearInterval(clock);
  showStage(data);
  const wasMonitored=activeMonitored;
  activeMonitored=data.state==='active' && data.monitored===true;
  hasFullscreen=activeMonitored && !!document.fullscreenElement;
  if (wasMonitored && !activeMonitored && document.fullscreenElement) document.exitFullscreen?.().catch(()=>{});
  screen.replaceChildren();
  if (renderIntake(data,candidate,render)) return;
  if (data.state === 'submitted') {
    screen.append(el('h2','Assessment submitted'),
      el('p','Thank you for completing your assessment. The Client First Capital hiring team has received your responses.'),
      el('p','Receipt ' + data.receipt,{class:'receipt'}));
  } else if (data.state === 'work-style') {
    renderWorkStyle(data.questions);
  } else if (data.state === 'ready') {
    screen.append(el('h2','Ready to submit'),el('p','All sections are complete. Submit to send your answers.'),
      button('Submit assessment',async () => render(await candidate('submit'))));
  } else if (data.state === 'between') {
    screen.append(el('h2',data.title),el('p',data.instructions),el('p','Time limit: ' + Math.ceil(data.seconds/60) + ' minutes'));
    if (data.monitored) screen.append(el('p',
      'Work independently. Do not use a calculator, another app, or another window. The test records when this tab is hidden or fullscreen is exited.'));
    screen.append(button('Start section',async () => {
      if (data.monitored) await enterFullscreen();
      render(await candidate('begin',{section:data.section}));
    }));
  } else {
    const timer = el('p',null,{role:'timer'});
    screen.append(el('h2',data.title),el('p',data.instructions),timer);
    if (activeMonitored) screen.append(button('Enter fullscreen',enterFullscreen,{class:'secondary'}));
    const questions = el('div');
    const pending = new Set();
    let saveFailed = false;
    for (const [index,question] of data.questions.entries()) {
      const field = el('fieldset');
      field.append(el('legend',(index+1) + '. ' + question.prompt));
      for (const [answer,option] of question.options.entries()) {
        const radio = el('input',null,{type:'radio',name:question.id,value:answer});
        radio.checked = question.answer === answer;
        radio.addEventListener('change',async () => {
          field.disabled = true;
          const save = candidate('answer',{question:question.id,answer});
          pending.add(save);
          try { await save; notice.textContent = 'Answer saved.'; }
          catch (error) {
            saveFailed = true;
            notice.textContent = error.message + ' Reload the saved answers before continuing.';
            if (error.status === 409) render(await candidate('state'));
          } finally { pending.delete(save); field.disabled = false; }
        });
        const label = el('label');
        label.append(radio,document.createTextNode(option));
        field.append(label);
      }
      questions.append(field);
    }
    screen.append(questions,
      button('Reload saved answers',async () => render(await candidate('state')),{class:'secondary'}),
      button('Finish section',async () => {
        await Promise.allSettled([...pending]);
        if (saveFailed) throw new Error('Reload the saved answers before continuing.');
        render(await candidate('close',{section:data.section}));
      }));
    const start = performance.now();
    const time = Date.parse(data.due) - Date.parse(data.serverTime);
    function tick() {
      const seconds = Math.max(0,Math.ceil((time - performance.now() + start)/1000));
      timer.textContent = Math.floor(seconds/60) + ':' + String(seconds%60).padStart(2,'0') + ' remaining';
      if (!seconds) {
        clearInterval(clock);
        questions.querySelectorAll('fieldset').forEach(field => field.disabled = true);
        candidate('state').then(render).catch(error => { notice.textContent=error.message; });
      }
    }
    clock = setInterval(tick,250);
    tick();
  }
}

const token = location.hash.slice(1);
if (token) screen.replaceChildren(el('p','Opening your assessment…'));
candidate(token ? 'redeem' : 'state',token ? { token } : {})
  .then(data => { if (token) history.replaceState(null,'','/take'); render(data); })
  .catch(error => {
    notice.textContent = error.message;
    screen.replaceChildren(el('h2','Access your assessment'),
      el('p','Use the full invitation link from your recruiter. If the link has expired, ask your recruiter for a new one.'));
  });
