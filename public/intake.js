import { screen, notice, el, run } from './shared.js';

export function cleanMobile(value) {
  return value.trim().replace(/[٠-٩۰-۹]/g,char=>'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹'.indexOf(char)%10)
    .replace(/[\s()\-–]/g,'');
}

function setIssue(form, name, message) {
  const input = [...form.elements].find(field=>field.name===name);
  if (!input) return null;
  const id='issue-'+name;
  let issue=form.querySelector('#'+id);
  if (message) {
    if (!issue) {
      issue=el('span',message,{id,class:'field-error'});
      input.after(issue);
    } else issue.textContent=message;
    input.setAttribute('aria-invalid','true');
    input.setAttribute('aria-describedby',id);
  } else {
    issue?.remove();
    input.removeAttribute('aria-invalid');
    input.removeAttribute('aria-describedby');
  }
  return input;
}

function localDay() {
  const today=new Date();
  return [today.getFullYear(),String(today.getMonth()+1).padStart(2,'0'),String(today.getDate()).padStart(2,'0')].join('-');
}

function issueFor(input) {
  const {name,type,value}=input;
  if (input.readOnly || !name || name==='attachment') return '';
  if (type==='checkbox') return input.required&&!input.checked ? 'Confirm permission to share these contacts.' : '';
  if (name==='dob' && value>localDay()) return 'Date of birth cannot be in the future.';
  if (input.required && !value.trim()) return 'Complete this field.';
  if (type==='tel' && !/^\+?[0-9]{7,15}$/.test(cleanMobile(value))) {
    return 'Enter 7 to 15 digits, optionally starting with +.';
  }
  if (type==='number' && !input.validity.valid) return 'Enter a score from 0 to 100 with up to two decimal places.';
  return input.validity.valid ? '' : 'Check this field.';
}

function labelField(name, label, options = {}) {
  const wrap = el('label',label);
  const input = options.choices ? el('select',null,{name}) :
    el(options.multiline ? 'textarea' : 'input',null,{name,type:options.type ?? 'text'});
  if (options.choices) {
    input.append(el('option','Select…',{value:''}));
    for (const choice of options.choices) input.append(el('option',choice,{value:choice}));
  }
  if (options.value != null) input.value=options.value;
  input.required = options.required !== false;
  if (options.readonly) input.readOnly=true;
  if (options.max) input.maxLength=options.max;
  if (options.type==='number') {
    input.min='0'; input.max='100'; input.step='0.01';
  }
  wrap.append(input);
  return wrap;
}

function uploadField(kind, uploaded) {
  const screenshot = kind==='disc';
  const area = el('fieldset');
  const picker = el('input',null,{type:'file',name:'attachment',accept:screenshot ? 'image/png,image/jpeg,image/webp' : 'application/pdf'});
  const status = el('p',uploaded ? 'A file is already saved.' : 'Maximum file size: 1.2 MB.',{role:'status'});
  let file;
  function pick(value) {
    if (!value) return;
    const supported = screenshot ? ['image/png','image/jpeg','image/webp'] : ['application/pdf'];
    file = undefined;
    if (value.size>1_200_000 || !supported.includes(value.type)) {
      status.textContent='Select a supported file under 1.2 MB.';
      setIssue(area.closest('form'),'attachment',status.textContent);
      return;
    }
    file=value;
    status.textContent='Selected: ' + file.name;
    setIssue(area.closest('form'),'attachment','');
  }
  picker.addEventListener('change',()=>pick(picker.files[0]));
  area.append(el('legend',screenshot ? 'DISC result screenshot' : 'Résumé (PDF)'),picker,status);
  if (screenshot) {
    const paste = el('textarea',null,{placeholder:'Click here and paste your screenshot','aria-label':'Paste a screenshot'});
    paste.addEventListener('paste',event=>{
      const image=[...event.clipboardData.files].find(item=>item.type.startsWith('image/'));
      if (image) { event.preventDefault(); pick(image); }
    });
    area.append(paste);
  }
  return {area, ready:()=>!!file||uploaded, async save(send) {
    if (!file) {
      if (uploaded) return;
      throw new Error('Add the required attachment first.');
    }
    const data = await new Promise((resolve,reject)=>{
      const reader = new FileReader();
      reader.onerror=reject;
      reader.onload=()=>resolve(String(reader.result).split(',').at(-1));
      reader.readAsDataURL(file);
    });
    try { await send('upload',{kind,mime:file.type,data}); }
    catch(error) { error.fields={attachment:error.message}; throw error; }
    uploaded=true;
    status.textContent='Attachment saved.';
  }};
}

export function renderIntake(data,send,render) {
  if (!['profile','external-disc'].includes(data.state)) return false;
  const profile = data.state==='profile';
  const form=el('form',null,{novalidate:''});
  const uploader=uploadField(profile?'resume':'disc',data.uploaded);
  const next=el('button',profile?'Continue to DISC':'Continue to Aptitude',{type:'submit'});
  if (profile) {
    form.append(el('h2','Candidate details'),el('p','Your email comes from the invitation. Enter your current details and a PDF résumé.'));
    form.append(labelField('name','Full name',{value:data.name,max:150}),
      labelField('email','Email',{type:'email',value:data.email,readonly:true}),
      labelField('phone','Mobile number',{type:'tel',max:30}),
      labelField('location','Current city and country',{max:150}),
      labelField('experience','Relevant experience',{multiline:true,max:1500}),
      labelField('notice','Notice period or earliest start date',{max:150}),uploader.area);
    const privateSection=el('fieldset');
    privateSection.append(el('legend','HR verification details'),
      el('p','These details are available to designated hiring initiators. Demographic information does not change your test score.'),
      labelField('dob','Date of birth (age verification)',{type:'date'}),
      labelField('licence','Do you hold a valid driving licence?',{choices:['yes','no','prefer not to say']}),
      labelField('marital','Marital status',{choices:['married','not married','prefer not to say']}),
      labelField('gender','Gender',{choices:['woman','man','self-described','prefer not to say']}));
    for (let n=1;n<=3;n++) privateSection.append(labelField('refName'+n,'Manager '+n+' full name',{max:150}),
      labelField('refMobile'+n,'Manager '+n+' mobile number',{type:'tel',max:30}));
    const consent=el('label');
    consent.append(el('input',null,{type:'checkbox',name:'referenceConsent',required:''}),
      'I have permission to share these reference contacts.');
    privateSection.append(consent);
    form.append(privateSection);
  } else {
    form.append(el('h2','DISC results'),
      el('p','Open 123test in a new tab, complete the test, and return here with a screenshot of the results graph.'),
      el('a','Open the 123test DISC assessment',{href:'https://www.123test.com/disc-personality-test/',
        target:'_blank',rel:'noopener noreferrer'}),uploader.area,
      el('p','Enter the four values as shown on the report. DISC is recorded separately from Aptitude.'));
    for (const [key,label] of [['d','D — Dominance'],['i','I — Influence'],['s','S — Steadiness'],['c','C — Compliance']]) {
      form.append(labelField(key,label,{type:'number'}));
    }
  }
  form.append(next);
  if (profile) form.elements.namedItem('dob').max=localDay();
  form.addEventListener('focusout',event=>{
    const input=event.target;
    if (input.name && input.name!=='attachment' && (input.value || input.hasAttribute('aria-invalid'))) {
      setIssue(form,input.name,issueFor(input));
    }
  });
  form.addEventListener('input',event=>{
    const input=event.target;
    if (input.hasAttribute('aria-invalid') && input.name!=='attachment') setIssue(form,input.name,issueFor(input));
  });
  form.addEventListener('submit',event=>{
    event.preventDefault();
    run(next,async ()=>{
      const errors={};
      for (const input of form.elements) {
        if (!input.name) continue;
        const message=issueFor(input);
        setIssue(form,input.name,message);
        if (message) errors[input.name]=message;
      }
      if (!uploader.ready()) errors.attachment=profile?'Attach a PDF résumé.':'Attach your DISC screenshot.';
      const highlight=fields=>{
        let first;
        for (const [name,message] of Object.entries(fields??{})) {
          const input=setIssue(form,name,message);
          first??=input;
        }
        first?.focus();
      };
      if (Object.keys(errors).length) {
        highlight(errors);
        throw new Error('Check the highlighted fields.');
      }
      const values=Object.fromEntries(new FormData(form));
      delete values.attachment;
      if (profile) {
        values.phone=cleanMobile(values.phone);
        values.references=Array.from({length:3},(_,i)=>({name:values['refName'+(i+1)],mobile:cleanMobile(values['refMobile'+(i+1)])}));
        values.referenceConsent = values.referenceConsent==='on';
      }
      let response;
      try {
        await uploader.save(send);
        response=await send(profile?'save-profile':'save-disc',values);
      } catch(error) {
        highlight(error.fields);
        throw error;
      }
      notice.textContent='';
      render(response);
    });
  });
  screen.append(form);
  return true;
}
