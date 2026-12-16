import { createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';

export const config = {
  path: '/api/assessment/:audience/:action',
  method: 'POST',
  rateLimit: { action: 'rate_limit', aggregateBy: ['ip','domain'], windowSize: 60, windowLimit: 180 }
};

const digest = value => createHash('sha256').update(value).digest('hex');
const get = name => globalThis.Netlify?.env.get(name) ?? process.env[name];
const googleSite = 'https://assessment.clientfirst.capital';
const audienceActions = {
  candidate: new Set(['redeem','state','begin','answer','close','submit','upload','save-profile','save-disc','exam-event','save-work-style']),
  staff: new Set(['google-start','google-complete','logout','queue','versions','staff','create','draft','publish','audit',
    'detail','assign','invite','revoke','review','jobs','job-create','job-apply','job-detail',
    'job-assign','job-feedback','job-hr-comment','job-file','panel-staff','job-versions','job-assign-email','job-handoffs','job-close'])
};

function cookie(headers, key) {
  return headers.get('cookie')?.split('; ').find(item => item.startsWith(key + '='))?.slice(key.length + 1) ?? '';
}

function reply(data, sessionCookie) {
  const { status = 200, ...payload } = data;
  const headers = { 'cache-control':'no-store', 'referrer-policy':'no-referrer',
    'x-content-type-options':'nosniff' };
  if (sessionCookie) headers['set-cookie'] = sessionCookie;
  return Response.json(payload, { status, headers });
}

function sessionCookie(key, value, maxAge) {
  return key + '=' + value + '; Path=/api/assessment; Secure; HttpOnly; SameSite=Strict; Max-Age=' + maxAge;
}

function sign(purpose, value) {
  const secret = get('ASSESSMENT_SESSION_SECRET');
  if (!secret || secret.length < 32) throw new Error('Missing session configuration');
  return createHmac('sha256',secret).update(purpose + ':' + value).digest('base64url');
}

function seal(purpose, value) {
  return value + '~' + sign(purpose,value);
}

function unseal(purpose, stored) {
  const [value,signature,extra] = stored.split('~');
  if (!value || extra !== undefined || !/^[\w-]{43}$/.test(signature ?? '')) return '';
  return timingSafeEqual(Buffer.from(signature),Buffer.from(sign(purpose,value))) ? value : '';
}

async function supabase(path, { body, token, service = false } = {}) {
  const key = get('ASSESSMENT_SUPABASE_PUBLISHABLE_KEY');
  const headers = { apikey:key, 'content-type':'application/json' };
  if (token) headers.authorization = 'Bearer ' + token;
  if (service) {
    headers.authorization = 'Bearer ' + get('ASSESSMENT_GATEWAY_SECRET');
    body = { functionName:path.split('/').at(-1), parameters:body };
    path = '/functions/v1/sales-assessment-gateway';
  }
  const result = await fetch(get('ASSESSMENT_SUPABASE_URL') + path, {
    method: body ? 'POST' : 'GET', headers, body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(7500)
  });
  return { ok:result.ok, data:await result.json() };
}

function validate(audience, action, body) {
  const field = (name, min = 1, max = 200) => typeof body[name] === 'string'
    && body[name].trim().length >= min && body[name].length <= max;
  if (audience === 'candidate') return action !== 'redeem' || /^[A-Za-z0-9_-]{43}$/.test(body.token ?? '');
  if (action === 'google-complete') return /^[\w-]{20,160}$/.test(body.code ?? '');
  if (action === 'create') return field('name') && field('role')
    && field('email') && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(body.email.trim());
  if (action === 'review') return field('rationale',1,5000) && ['advance','hold','decline'].includes(body.decision);
  if (action === 'job-hr-comment') return field('notes',1,5000);
  if (action === 'draft') return field('name') && Array.isArray(body.sections)
    && body.sections.length >= 1 && body.sections.length <= 20;
  return true;
}

export default async function handler(request, context = {}) {
  const url = new URL(request.url);
  const audience = context.params?.audience ?? url.pathname.split('/')[3];
  const action = context.params?.action ?? url.pathname.split('/')[4];
  if (request.method !== 'POST' || !audienceActions[audience]?.has(action)) {
    return reply({status:404,error:'Unknown action.'});
  }
  if (request.headers.get('origin') !== url.origin) {
    return reply({status:403,error:'This request must come from the assessment site.'});
  }

  try {
    const raw = await request.text();
    const maxSize = audience === 'candidate' && action === 'upload' ? 1_610_000 : 180_000;
    if (raw.length > maxSize) return reply({status:413,error:'Request is too large.'});
    let body;
    try { body = JSON.parse(raw); } catch { return reply({status:400,error:'Invalid request.'}); }
    if (!body || Array.isArray(body) || typeof body !== 'object' || !validate(audience,action,body)) {
      return reply({status:400,error:'Check the entered values.'});
    }
    if (audience === 'candidate') {
      let session = cookie(request.headers,'assessment_candidate');
      if (action === 'redeem') {
        const secret = get('ASSESSMENT_SESSION_SECRET');
        if (!secret || secret.length < 32) throw new Error('Missing session configuration');
        session = createHmac('sha256',secret).update(body.token).digest('base64url');
      } else if (!/^[A-Za-z0-9_-]{43}$/.test(session)) {
        return reply({status:401,error:'Open your invitation link to continue.'});
      }
      const { data, ok } = await supabase('/rest/v1/rpc/assessment_candidate', {
        service:true, body:{action,credential:digest(action === 'redeem' ? body.token : session),
          body:action === 'redeem' ? {session_hash:digest(session),workStyleClient:body.workStyleClient} : body}
      });
      if (!ok) throw new Error('Candidate workflow failed');
      return reply(data, action === 'redeem' && !data.status
        ? sessionCookie('assessment_candidate',session,7*86400) : undefined);
    }

    if (action === 'logout') return reply({ok:true},sessionCookie('assessment_staff','',0));
    if (action === 'google-start') {
      if (url.origin !== googleSite) return reply({status:409,error:'Use the live assessment site for Google sign-in.'});
      const settings = await supabase('/auth/v1/settings');
      if (!settings.ok || settings.data.external?.google !== true) {
        return reply({status:503,error:'Google sign-in is waiting for configuration.'});
      }
      const verifier = randomBytes(32).toString('base64url');
      const redirect = new URL('/auth/v1/authorize',get('ASSESSMENT_SUPABASE_URL'));
      redirect.search = new URLSearchParams({provider:'google',scopes:'openid',hd:'clientfirst.capital',redirect_to:googleSite+'/admin',
        code_challenge:createHash('sha256').update(verifier).digest('base64url'),
        code_challenge_method:'s256',prompt:'select_account'}).toString();
      const state = seal('google-pkce',Math.floor(Date.now()/1000) + ':' + verifier);
      return reply({redirect:redirect.href},sessionCookie('assessment_google_pkce',state,600));
    }

    const googleLogin = action === 'google-complete';
    let auth;
    if (googleLogin) {
      const state = unseal('google-pkce',cookie(request.headers,'assessment_google_pkce'));
      const [started,verifier] = state.split(':');
      const age = Math.floor(Date.now()/1000) - Number(started);
      if (url.origin !== googleSite || !verifier || !Number.isFinite(age) || age < 0 || age > 600) {
        return reply({status:401,error:'Start Google sign-in again.'});
      }
      auth = await supabase('/auth/v1/token?grant_type=pkce',{body:{auth_code:body.code,code_verifier:verifier}});
    } else {
      const session = unseal('staff-session',cookie(request.headers,'assessment_staff'));
      const [method,token] = session.split(':');
      if (!token || method !== 'google') {
        return reply({status:401,error:'Sign in to continue.'});
      }
      auth = await supabase('/auth/v1/user',{token});
    }
    const signingIn = googleLogin;
    if (!auth.ok) return reply({status:401,error:signingIn ? 'Sign-in failed. Please try again.' : 'Sign in to continue.'});
    const actor = signingIn ? auth.data.user.id : auth.data.id;
    let inviteToken;
    if (action === 'invite') {
      inviteToken = randomBytes(32).toString('base64url');
      body.token_hash = digest(inviteToken);
    }
    const {data,ok} = await supabase('/rest/v1/rpc/assessment_staff',{
      service:true,body:{actor,action:googleLogin ? 'google_claim' : action,
        body:{...(signingIn ? {} : body),verified_auth_method:'google'}}
    });
    if (!ok) return reply({status:400,error:'The action could not be saved. Check the entered values.'});
    if (inviteToken && !data.status) {
      data.link = new URL('/take#' + inviteToken,get('ASSESSMENT_SITE_URL') || url.origin).href;
    }
    return reply(data,signingIn && !data.status
      ? sessionCookie('assessment_staff',seal('staff-session','google:' + auth.data.access_token),
        Math.min(auth.data.expires_in,3600))
      : undefined);
  } catch {
    return reply({status:503,error:'The assessment service is temporarily unavailable.'});
  }
}
