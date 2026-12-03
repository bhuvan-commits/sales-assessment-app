// Set the digest at deploy time. The plaintext token belongs in Netlify Functions secrets.
const tokenDigest = 'ASSESSMENT_DEPLOYMENT_TOKEN_DIGEST';
const rpcNames = new Set(['assessment_candidate','assessment_staff']);
const hex = (bytes: Uint8Array) => [...bytes].map(byte => byte.toString(16).padStart(2,'0')).join('');

function response(data: unknown, status: number) {
  return Response.json(data,{status,headers:{'cache-control':'no-store'}});
}

Deno.serve(async request => {
  const token = request.headers.get('authorization')?.match(/^Bearer ([\w-]{43})$/)?.[1];
  if (request.method !== 'POST' || !token) return response({error:'Unauthorized'},401);
  const presented = hex(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(token))));
  let different = 0;
  for (let i=0;i<presented.length;i++) different |= presented.charCodeAt(i)^tokenDigest.charCodeAt(i);
  if (different !== 0 || tokenDigest.length !== 64) return response({error:'Unauthorized'},401);
  try {
    const raw = await request.text();
    if (raw.length > 1_620_000) return response({error:'Request too large'},413);
    const {functionName,parameters} = JSON.parse(raw);
    if (!rpcNames.has(functionName)) return response({error:'Unknown action'},404);
    const keys = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}');
    const secret = keys.default ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    if (!secret) return response({error:'Service unavailable'},503);
    const headers = new Headers({apikey:secret,'content-type':'application/json'});
    if (secret.startsWith('eyJ')) headers.set('authorization','Bearer '+secret);
    const result = await fetch(Deno.env.get('SUPABASE_URL') + '/rest/v1/rpc/' + functionName,{
      method:'POST',headers,body:JSON.stringify(parameters),signal:AbortSignal.timeout(5000)
    });
    if (!result.ok) return response({error:'Assessment action failed'},result.status);
    return response(await result.json(),200);
  } catch {
    return response({error:'Service unavailable'},503);
  }
});
