import { createHash, createHmac, randomBytes } from 'node:crypto';

export const config = {
  path: '/api/assessment/:audience/:action',
  method: 'POST',
  rateLimit: { action: 'rate_limit', aggregateBy: ['ip','domain'], windowSize: 60, windowLimit: 180 }
};

const digest = value => createHash('sha256').update(value).digest('hex');
const get = name => globalThis.Netlify?.env.get(name) ?? process.env[name];
const audienceActions = {
  candidate: new Set(['redeem','state','begin','answer','close','submit']),
  staff: new Set(['login','logout','queue','versions','staff','create','draft','publish','audit','access',
    'detail','assign','invite','revoke','review'])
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
  if (action === 'login') return field('email') && field('password',1,1024);
  if (action === 'create') return field('name') && field('role')
    && field('email') && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(body.email.trim());
  if (action === 'review') return field('rationale',1,5000) && ['advance','hold','decline'].includes(body.decision);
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
    if (raw.length > 180_000) return reply({status:413,error:'Request is too large.'});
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
          body:action === 'redeem' ? {session_hash:digest(session)} : body}
      });
      if (!ok) throw new Error('Candidate workflow failed');
      return reply(data, action === 'redeem' && !data.status
        ? sessionCookie('assessment_candidate',session,7*86400) : undefined);
    }

    if (action === 'logout') return reply({ok:true},sessionCookie('assessment_staff','',0));
    const passwordLogin = action === 'login';
    const auth = passwordLogin
      ? await supabase('/auth/v1/token?grant_type=password',{body:{email:body.email.trim(),password:body.password}})
      : await supabase('/auth/v1/user',{token:cookie(request.headers,'assessment_staff') || 'missing'});
    if (!auth.ok) return reply({status:401,error:passwordLogin ? 'Sign-in failed.' : 'Sign in to continue.'});
    const actor = passwordLogin ? auth.data.user.id : auth.data.id;
    let inviteToken;
    if (action === 'invite') {
      inviteToken = randomBytes(32).toString('base64url');
      body.token_hash = digest(inviteToken);
    }
    const {data,ok} = await supabase('/rest/v1/rpc/assessment_staff',{
      service:true,body:{actor,action:passwordLogin ? 'queue' : action,body:passwordLogin ? {} : body}
    });
    if (!ok) return reply({status:400,error:'The action could not be saved. Check the entered values.'});
    if (inviteToken && !data.status) {
      data.link = new URL('/take#' + inviteToken,get('ASSESSMENT_SITE_URL') || url.origin).href;
    }
    return reply(data,passwordLogin && !data.status
      ? sessionCookie('assessment_staff',auth.data.access_token,Math.min(auth.data.expires_in,3600))
      : undefined);
  } catch {
    return reply({status:503,error:'The assessment service is temporarily unavailable.'});
  }
}
