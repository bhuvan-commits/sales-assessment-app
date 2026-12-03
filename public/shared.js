export const screen = document.querySelector('#screen');
export const notice = document.querySelector('#notice');
export function el(tag, text, attrs = {}) {
  const node = document.createElement(tag);
  if (text != null) node.textContent = text;
  for (const [key,value] of Object.entries(attrs)) node.setAttribute(key,value);
  return node;
}
export function button(text, action, attrs = {}) {
  const node = el('button',text,{type:'button',...attrs});
  node.addEventListener('click',() => run(node,action));
  return node;
}
export async function run(control, action) {
  notice.textContent = '';
  control.disabled = true;
  try { await action(); }
  catch (error) { notice.textContent = error.message; }
  finally { control.disabled = false; }
}
export async function request(audience, action, body = {}) {
  const response = await fetch('/api/assessment/' + audience + '/' + action,{
    method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(body)
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) {
    const error = new Error(data.error ?? 'The assessment service could not be reached.');
    error.status = response.status;
    error.fields = data.fields;
    throw error;
  }
  return data;
}
