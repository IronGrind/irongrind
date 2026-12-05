// Isolated local Supabase acceptance test. Never run against a linked project.
import { webcrypto } from 'node:crypto';
const base = process.env.SUPABASE_URL;
const anon = process.env.SUPABASE_ANON_KEY;
const service = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!base?.startsWith('http://127.0.0.1:54321') || !anon || !service) throw Error('Local Supabase keys required');
const password = `${webcrypto.randomUUID()}Aa!`;
const email = `member-device-${webcrypto.randomUUID()}@example.invalid`;
let userId, memberId;
async function call(path, key, method='GET', body, bearer=key) {
  const result = await fetch(`${base}${path}`, { method, headers: {
    apikey: key, Authorization: `Bearer ${bearer}`, 'Content-Type': 'application/json', Prefer: 'return=representation'
  }, body: body === undefined ? undefined : JSON.stringify(body) });
  const data = await result.json().catch(() => null);
  if (!result.ok) throw Error(`${method} ${path}: ${result.status} ${data?.message || data?.error || data?.hint || ''}`);
  return data;
}
const rest = (path, method, body, bearer=service) => call(`/rest/v1/${path}`, service, method, body, bearer);
async function rpc(name, args, token=service) { return rest(`rpc/${name}`, 'POST', args, token); }
async function signIn() {
  const session = await call('/auth/v1/token?grant_type=password', anon, 'POST', {email, password});
  if (!session.access_token) throw Error('Password sign-in returned no access token');
  return session.access_token;
}
async function device(token) {
  const keys = await webcrypto.subtle.generateKey({name:'ECDSA',namedCurve:'P-256'}, false, ['sign','verify']);
  const publicKey = await webcrypto.subtle.exportKey('jwk', keys.publicKey);
  const deviceId = webcrypto.randomUUID();
  const edge = async (action, extra={}) => call('/functions/v1/member-device-trust', anon, 'POST', {action,...extra}, token);
  const challenge = await edge('challenge',{deviceId,publicKey});
  const signature = Buffer.from(await webcrypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},keys.privateKey,new TextEncoder().encode(challenge.message))).toString('base64');
  return {edge, complete:()=>edge('complete',{signature,label:'Local test browser'})};
}
try {
  const account = await call('/auth/v1/admin/users', service, 'POST', {email,password,email_confirm:true});
  userId = account.id;
  const plans = await rest('membership_plans?select=id&limit=1','GET');
  const operators = await rest('authorized_accounts?select=id&limit=1','GET');
  if (!plans.length || !operators.length) throw Error('Local fixture needs a plan and operator');
  const today = new Date().toISOString().slice(0,10);
  const rows = await rest('members','POST',[{auth_user_id:userId,full_name:'Local Device Test',email,
    application_status:'approved',applied_at:new Date(Date.now()-1000).toISOString(),
    reviewed_at:new Date().toISOString(),reviewed_by:operators[0].id,plan_id:plans[0].id,
    start_date:today,expiry_date:'2099-12-31',membership_status:'active'}]);
  memberId = rows[0]?.id;
  const firstToken = await signIn();
  const first = await device(firstToken);
  const firstResult = await first.complete();
  if (firstResult.status !== 'authorized') throw Error(`First device ${firstResult.status}`);
  await rpc('activate_account_session',{},firstToken);
  const secondToken = await signIn();
  const second = await device(secondToken);
  const secondResult = await second.complete();
  if (secondResult.status !== 'pending') throw Error(`Second device ${secondResult.status}`);
  const approvals = await rpc('list_member_device_approvals',{},firstToken);
  if (approvals.length !== 1) throw Error(`Expected one approval, got ${approvals.length}`);
  await rpc('decide_member_device_approval',{p_request_id:approvals[0].id,p_approve:true},firstToken);
  const final = await second.complete();
  if (final.status !== 'authorized') throw Error(`Second device after approval ${final.status}`);
  await rpc('activate_account_session',{},secondToken);
  console.log(JSON.stringify({first:'authorized',secondBeforeApproval:'pending',approvals:1,secondAfterApproval:'authorized',secondSession:'active'}));
} finally {
  if (memberId) await rest(`members?id=eq.${memberId}`,'DELETE').catch(()=>{});
  if (userId) await call(`/auth/v1/admin/users/${userId}`,service,'DELETE').catch(()=>{});
}
