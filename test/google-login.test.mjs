import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import handler from '../netlify/functions/assessment.mjs';

const origin = 'https://assessment.clientfirst.capital';
const supabase = 'https://supabase.example.test';
const actor = '00000000-0000-4000-8000-000000000001';
const code = '00000000-0000-4000-8000-000000000002';
const cookie = response => response.headers.get('set-cookie')?.split(';')[0];
const invoke = (action, body = {}, session, site = origin) =>
  handler(new Request(site + '/api/assessment/staff/' + action,{
    method:'POST', headers:{origin:site,...(session ? {cookie:session} : {})},
    body:JSON.stringify(body)
  }));

test('Google PKCE uses a protected verifier and staff authorization',async t=>{
  process.env.ASSESSMENT_SESSION_SECRET = 'test-only-secret-do-not-reuse-in-production';
  process.env.ASSESSMENT_SUPABASE_URL = supabase;
  process.env.ASSESSMENT_SUPABASE_PUBLISHABLE_KEY = 'test-publishable-key';
  process.env.ASSESSMENT_GATEWAY_SECRET = 'test-gateway-key';
  let challenge;
  let allow = false;
  t.mock.method(globalThis,'fetch',async (input, options)=>{
    const url = new URL(input);
    assert.equal(url.origin,supabase);
    if (url.pathname === '/auth/v1/settings') return Response.json({external:{google:true}});
    if (url.searchParams.get('grant_type') === 'pkce') {
      const payload = JSON.parse(options.body);
      assert.equal(payload.auth_code,code);
      assert.equal(createHash('sha256').update(payload.code_verifier).digest('base64url'),challenge);
      return Response.json({user:{id:actor},access_token:'example.jwt.signature',expires_in:3600});
    }
    if (url.pathname === '/auth/v1/user') {
      assert.equal(options.headers.authorization,'Bearer example.jwt.signature');
      return Response.json({id:actor});
    }
    assert.equal(url.pathname,'/functions/v1/sales-assessment-gateway');
    const {functionName,parameters} = JSON.parse(options.body);
    assert.equal(functionName,'assessment_staff');
    assert.equal(parameters.actor,actor);
    assert.equal(parameters.body.verified_auth_method,'google');
    assert.ok(['google_claim','queue'].includes(parameters.action));
    return Response.json(allow ? {role:'admin'} : {status:403,error:'Staff access is required.'});
  });
  const start = await invoke('google-start');
  assert.equal(start.status,200);
  assert.match(start.headers.get('set-cookie'),/HttpOnly; SameSite=Strict/);
  const url = new URL((await start.json()).redirect);
  assert.equal(url.searchParams.get('provider'),'google');
  assert.equal(url.searchParams.get('redirect_to'),origin+'/admin');
  challenge = url.searchParams.get('code_challenge');
  assert.equal((await invoke('google-complete',{code},cookie(start).replace(/.$/,'*'))).status,401);
  const denied = await invoke('google-complete',{code},cookie(start));
  assert.equal(denied.status,403);
  assert.equal(cookie(denied),undefined);
  allow = true;
  const accepted = await invoke('google-complete',{code},cookie(start));
  assert.equal((await accepted.json()).role,'admin');
  assert.match(cookie(accepted),/^assessment_staff=google:/);
  assert.equal((await invoke('queue',{verified_auth_method:'password'},cookie(accepted))).status,200);
  assert.equal((await invoke('queue',{},'assessment_staff=google:example.jwt.signature')).status,401);
  assert.equal((await invoke('google-start',{},undefined,'https://preview.example.test')).status,409);
});
