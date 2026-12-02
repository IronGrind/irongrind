import { createClient } from '@supabase/supabase-js';

const headers = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Content-Type': 'application/json',
  'Cache-Control': 'no-store',
};
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers });
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

async function sha256(value: string) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, '0')).join('');
}

function constantTimeEqual(left: string, right: string) {
  if (left.length !== right.length) return false;
  let mismatch = 0;
  for (let i = 0; i < left.length; i++) mismatch |= left.charCodeAt(i) ^ right.charCodeAt(i);
  return mismatch === 0;
}

Deno.serve(async request => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers });
  if (request.method !== 'POST') return reply({ error: 'Method not allowed.' }, 405);
  try {
    const caller = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
      global: { headers: { Authorization: request.headers.get('Authorization') || '' } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: { user }, error: authError } = await caller.auth.getUser();
    if (authError || !user) return reply({ error: 'Sign in to the attendance scanner first.' }, 401);

    let body;
    try { body = await request.json(); } catch { return reply({ error: 'Invalid request.' }, 400); }
    const action = typeof body.action === 'string' ? body.action : '';
    const sessionId = typeof body.sessionId === 'string' ? body.sessionId : '';
    const token = typeof body.token === 'string' ? body.token : '';
    const deviceLabel = typeof body.deviceLabel === 'string' ? body.deviceLabel.trim().slice(0, 100) : '';
    const deviceId = typeof body.deviceId === 'string' && uuidPattern.test(body.deviceId) ? body.deviceId : null;
    if (!uuidPattern.test(sessionId) || token.length < 32 || token.length > 128) {
      return reply({ error: 'Invalid phone pairing.' }, 400);
    }

    const service = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: account, error: accountError } = await service.from('authorized_accounts')
      .select('role,is_active').eq('auth_user_id', user.id).maybeSingle();
    if (accountError || !account?.is_active || !['admin', 'staff'].includes(account.role)) {
      return reply({ error: 'Active staff or admin access required.' }, 403);
    }

    const { data: pairing, error: readError } = await service.from('attendance_phone_pairings')
      .select('id,device_id,paired_at,session_token_hash,expires_at,revoked_at,pairing_status,remember_phone')
      .eq('id', sessionId).maybeSingle();
    if (readError) return reply({ error: 'Could not check the pairing right now.' }, 503);
    if (!pairing || pairing.revoked_at || Date.parse(pairing.expires_at) <= Date.now()
      || !constantTimeEqual(pairing.session_token_hash, await sha256(token))) {
      return reply({ error: 'Phone pairing is invalid or expired.' }, 403);
    }
    if (action === 'validate') return reply({ valid: true });
    if (action !== 'register') return reply({ error: 'Unsupported phone pairing action.' }, 400);
    if (!deviceLabel || !deviceId) return reply({ error: 'Phone model and device identity are required.' }, 400);
    if (pairing.pairing_status === 'paired' && pairing.device_id !== deviceId) {
      return reply({ error: 'This pairing is already assigned to another phone.' }, 409);
    }

    const now = new Date().toISOString();
    const expiresAt = new Date(Date.now() + (pairing.remember_phone ? 30 * 86400000 : 10 * 60000)).toISOString();
    let update = service.from('attendance_phone_pairings').update({
      device_label: deviceLabel, device_id: deviceId, pairing_status: 'paired',
      paired_at: pairing.paired_at || now, last_seen_at: now, expires_at: expiresAt,
    }).eq('id', sessionId).eq('session_token_hash', pairing.session_token_hash)
      .is('revoked_at', null).gt('expires_at', now);
    update = pairing.pairing_status === 'pending'
      ? update.eq('pairing_status', 'pending')
      : update.eq('pairing_status', 'paired').eq('device_id', deviceId);
    const { data: saved, error: updateError } = await update.select('id').maybeSingle();
    if (updateError) {
      if (updateError.code === '23505') return reply({ error: 'This phone already has an active pairing.' }, 409);
      return reply({ error: 'Could not save the phone pairing.' }, 503);
    }
    if (!saved) return reply({ error: 'Phone pairing is invalid or has already been claimed.' }, 409);

    const { error: logError } = await service.from('activity_logs').insert({
      actor_auth_user_id: user.id, action: 'attendance_phone_paired',
      entity_type: 'attendance_phone_pairing', entity_id: sessionId,
      details: { device_label: deviceLabel },
    });
    if (logError) console.error('Could not save phone pairing activity log:', logError.message);
    return reply({ registered: true });
  } catch {
    return reply({ error: 'Phone pairing service is unavailable.' }, 500);
  }
});
