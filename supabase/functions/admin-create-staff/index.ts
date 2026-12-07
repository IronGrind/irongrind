import { createClient } from '@supabase/supabase-js';

const headers = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type', 'Access-Control-Allow-Methods': 'POST, OPTIONS', 'Content-Type': 'application/json', 'Cache-Control': 'no-store' };
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers });
const validPersonName = (value: string) => value.trim().length > 0
  && value.trim().length <= 150 && /\p{L}/u.test(value) && !/[\p{N}\p{Cc}\p{Cf}]/u.test(value);
Deno.serve(async request => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers });
  if (request.method !== 'POST') return reply({ error: 'Method not allowed.' }, 405);
  try {
    const url = Deno.env.get('SUPABASE_URL')!;
    const caller = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, {
      global: { headers: { Authorization: request.headers.get('Authorization') || '' } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: { user }, error } = await caller.auth.getUser();
    if (error || !user) return reply({ error: 'Sign in again.' }, 401);
    const bearer = request.headers.get('Authorization')?.replace(/^Bearer\s+/i, '') || '';
    let aal = '';
    try { aal = JSON.parse(atob(bearer.split('.')[1] || '')).aal || ''; } catch { /* reject below */ }
    if (aal !== 'aal2') return reply({ error: 'Complete administrator MFA before managing staff accounts.' }, 403);
    const { data: profile, error: profileError } = await caller.from('authorized_accounts')
      .select('role,is_active').eq('auth_user_id', user.id).single();
    if (profileError || profile?.role !== 'admin' || !profile.is_active) return reply({ error: 'Active admin access required.' }, 403);
    let body;
    try { body = await request.json(); } catch { return reply({ error: 'Invalid request.' }, 400); }
    const action = typeof body.action === 'string' ? body.action : 'create';
    const admin = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false, autoRefreshToken: false } });
    if (action === 'list') {
      const { data: staffRows, error: listError } = await admin.from('authorized_accounts')
        .select('id,auth_user_id,username,full_name,phone_number,gender,is_active,created_at').eq('role', 'staff').order('created_at', { ascending: false });
      if (listError) return reply({ error: 'Could not load staff accounts.' }, 500);
      const staff = await Promise.all((staffRows || []).map(async account => {
        if (!account.auth_user_id) return { ...account, email: '' };
        const { data: authUser } = await admin.auth.admin.getUserById(account.auth_user_id);
        const { data: reset, error: resetError } = await admin.from('activity_logs')
          .select('occurred_at').eq('entity_type', 'staff_account').eq('entity_id', account.id)
          .eq('action', 'staff_password_reset').order('occurred_at', { ascending: false }).limit(1).maybeSingle();
        return {
          ...account,
          password_reset_at: reset?.occurred_at || null,
          password_reset_history_unavailable: Boolean(resetError),
          email: authUser?.user?.email || '',
          phone_number: account.phone_number || authUser?.user?.user_metadata?.phone_number || '',
          gender: account.gender || authUser?.user?.user_metadata?.gender || '',
        };
      }));
      return reply({ staff: staff || [] });
    }
    if (action === 'set_active') {
      const id = typeof body.id === 'string' ? body.id : '';
      const isActive = body.isActive === true;
      if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(id)) return reply({ error: 'Invalid staff account.' }, 400);
      const { data: updated, error: updateError } = await admin.from('authorized_accounts').update({ is_active: isActive })
        .eq('id', id).eq('role', 'staff').select('id').maybeSingle();
      if (updateError || !updated) return reply({ error: 'Could not update the staff account.' }, 500);
      return reply({ id, isActive });
    }
    if (action === 'set_password') {
      const id = typeof body.id === 'string' ? body.id : '';
      const password = typeof body.password === 'string' ? body.password : '';
      if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(id)) return reply({ error: 'Invalid staff account.' }, 400);
      if (password.length < 12 || password.length > 128 || !/[a-z]/.test(password) || !/[A-Z]/.test(password) || !/[0-9]/.test(password) || !/[^A-Za-z0-9\s]/.test(password)) {
        return reply({ error: 'Use 12–128 characters with uppercase and lowercase letters, a number, and a symbol.' }, 400);
      }
      const { data: account, error: accountError } = await admin.from('authorized_accounts')
        .select('auth_user_id').eq('id', id).eq('role', 'staff').maybeSingle();
      if (accountError) return reply({ error: 'Could not load this staff account.' }, 500);
      if (!account) return reply({ error: 'Staff account not found.' }, 404);
      if (!account.auth_user_id) return reply({ error: 'This imported staff account is not linked to a V2 login yet.' }, 409);
      const { error: passwordError } = await admin.auth.admin.updateUserById(account.auth_user_id, { password });
      if (passwordError) return reply({ error: 'Could not set the staff password.' }, 400);
      const { error: auditError } = await admin.from('activity_logs').insert({
        actor_auth_user_id: user.id, action: 'staff_password_reset', entity_type: 'staff_account', entity_id: id,
      });
      return reply({ id, passwordUpdated: true, auditRecorded: !auditError });
    }
    if (action !== 'create') return reply({ error: 'Unsupported staff account action.' }, 400);
    const username = typeof body.username === 'string' ? body.username.trim().toLowerCase() : '';
    const fullName = typeof body.fullName === 'string' ? body.fullName.trim() : '';
    const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
    const phoneNumber = typeof body.phoneNumber === 'string' ? body.phoneNumber.replace(/\D/g, '') : '';
    const gender = typeof body.gender === 'string' ? body.gender.trim() : '';
    const password = typeof body.password === 'string' ? body.password : '';
    if (!/^[a-z0-9_]{3,30}$/.test(username) || !validPersonName(fullName) || password.length < 12 || password.length > 128 || !/[a-z]/.test(password) || !/[A-Z]/.test(password) || !/[0-9]/.test(password) || !/[^A-Za-z0-9\s]/.test(password)) {
      return reply({ error: 'Enter a valid name without numbers, a 3–30 character username, and a password of 12–128 characters containing uppercase and lowercase letters, a number, and a symbol.' }, 400);
    }
    if (!/^[a-z0-9._%+-]+@gmail\.com$/.test(email)) return reply({ error: 'Enter a valid Gmail address ending in @gmail.com.' }, 400);
    if (!/^9\d{9}$/.test(phoneNumber)) return reply({ error: 'Enter a 10-digit mobile number beginning with 9 after +63.' }, 400);
    if (!['Female', 'Male', 'Prefer not to say'].includes(gender)) return reply({ error: 'Select a gender.' }, 400);
    const { data: existingUsername, error: usernameError } = await admin.from('authorized_accounts')
      .select('id').ilike('username', username).maybeSingle();
    if (usernameError) return reply({ error: 'Could not check username availability. Please try again.' }, 503);
    if (existingUsername) return reply({ error: 'That username is already in use. Choose another username.' }, 409);
    const { data: existingUsers, error: usersError } = await admin.auth.admin.listUsers({ page: 1, perPage: 1000 });
    if (usersError) return reply({ error: 'Could not check email availability. Please try again.' }, 503);
    if (existingUsers.users.some(authUser => authUser.email?.toLowerCase() === email)) {
      return reply({ error: 'This email address is already registered. Use another email for the staff account.' }, 409);
    }
    const { data: created, error: createError } = await admin.auth.admin.createUser({
      email, password, email_confirm: true,
      user_metadata: { username, full_name: fullName, phone_number: `+63${phoneNumber}`, gender },
    });
    if (createError || !created.user) return reply({ error: 'Could not create staff account. The username may already be in use.' }, 400);
    const { data: saved, error: saveError } = await admin.from('authorized_accounts').insert({
      auth_user_id: created.user.id, role: 'staff', is_active: true, username, full_name: fullName,
      phone_number: `+63${phoneNumber}`, gender,
    }).select('id').single();
    if (saveError || !saved) {
      const { error: cleanupError } = await admin.auth.admin.deleteUser(created.user.id);
      if (cleanupError) console.error('Staff account cleanup failed:', created.user.id);
      if (!cleanupError && saveError?.code === '23505') {
        return reply({ error: 'That username or email is already in use. Choose a different one.' }, 409);
      }
      return reply({ error: 'Could not assign staff access.' }, 500);
    }
    return reply({ username }, 201);
  } catch { return reply({ error: 'Staff account service is unavailable.' }, 500); }
});
