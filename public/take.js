import { screen, notice, el, button, request } from './shared.js';
let clock;
const candidate = (action, body) => request('candidate',action,body);

function render(data) {
  clearInterval(clock);
  screen.replaceChildren();
  if (data.state === 'submitted') {
    screen.append(el('h2','Assessment submitted'),el('p','Your responses have been sent to the hiring team.'),
      el('p','Receipt ' + data.receipt));
  } else if (data.state === 'ready') {
    screen.append(el('h2','Ready to submit'),el('p','All sections are complete. Submit to send your answers.'),
      button('Submit assessment',async () => render(await candidate('submit'))));
  } else if (data.state === 'between') {
    screen.append(el('h2',data.title),el('p',data.instructions),el('p','Time limit: ' + Math.ceil(data.seconds/60) + ' minutes'),
      button('Start section',async () => render(await candidate('begin',{section:data.section}))));
  } else {
    const timer = el('p',null,{role:'timer'});
    screen.append(el('h2',data.title),el('p',data.instructions),timer);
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
        if (window.confirm('Finish this section? You will not be able to change its answers.')) {
          render(await candidate('close',{section:data.section}));
        }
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
candidate(token ? 'redeem' : 'state',token ? { token } : {})
  .then(data => { if (token) history.replaceState(null,'','/take'); render(data); })
  .catch(error => { notice.textContent = error.message; });
