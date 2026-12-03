function togglePassword() {
    const input = document.getElementById('loginPassword');
    const icon = document.getElementById('togglePwIcon');
    if (!input || !icon) return;
    input.type = input.type === 'password' ? 'text' : 'password';
    document.getElementById('toggleLoginPassword')?.setAttribute('aria-label', input.type === 'text' ? 'Hide password' : 'Show password');
    icon.classList.toggle('fa-eye');
    icon.classList.toggle('fa-eye-slash');
}

function showError(message) {
    document.getElementById('loginErrorText').textContent = message;
    document.getElementById('loginError').classList.remove('hidden');
}

function showRejectedApplicationPopup(application, userId) {
    if (!application?.id || !userId) return false;
    const key = `ig_member_application_notifications_seen_${userId}`;
    try {
        const seen = JSON.parse(localStorage.getItem(key) || '[]');
        if (seen.includes(application.id)) return false;
        seen.push(application.id);
        localStorage.setItem(key, JSON.stringify(seen.slice(-100)));
    } catch {}
    const overlay = document.createElement('div');
    overlay.className = 'modal-overlay application-result-overlay';
    overlay.setAttribute('role', 'dialog');
    overlay.setAttribute('aria-modal', 'true');
    overlay.setAttribute('aria-labelledby', 'applicationResultTitle');
    overlay.innerHTML = `<div class="modal-content application-result-modal"><div class="application-result-icon rejected"><i class="fas fa-circle-xmark" aria-hidden="true"></i></div><h2 id="applicationResultTitle">Application not approved</h2><p>Your membership application was not approved. Please contact gym staff if you need more information.</p><div class="modal-actions"><button type="button" class="btn-primary">Got it</button></div></div>`;
    overlay.querySelector('button')?.addEventListener('click', () => overlay.remove());
    overlay.addEventListener('click', event => { if (event.target === overlay) overlay.remove(); });
    document.body.append(overlay);
    overlay.querySelector('button')?.focus();
    return true;
}

function hideError() {
    document.getElementById('loginError').classList.add('hidden');
}

let loginMode = new URLSearchParams(window.location.search).get('role') === 'admin' ? 'admin' : 'member';
let loginInProgress = false;
const loginDrafts = {};
const loginLinks = {
    member: document.getElementById('memberLoginLink'),
    admin: document.getElementById('operatorLoginLink')
};
const rememberedLoginKey = () => `ig_remembered_login_identifier_${loginMode}`;

function renderLoginMode() {
    const isAdmin = loginMode === 'admin';
    const heading = isAdmin ? 'Admin / Staff Login' : 'Member Login';
    document.title = `${heading} · IronGrind`;
    document.getElementById('loginHeading').textContent = heading;
    document.getElementById('loginIdentifierLabel').textContent = isAdmin ? 'Username' : 'Email';
    document.getElementById('rememberLoginLabel').textContent = isAdmin ? 'Remember username' : 'Remember email';
    loginLinks[isAdmin ? 'member' : 'admin'].removeAttribute('aria-current');
    loginLinks[loginMode].setAttribute('aria-current', 'page');
    const identifier = document.getElementById('loginEmail');
    identifier.type = isAdmin ? 'text' : 'email';
    identifier.inputMode = isAdmin ? 'text' : 'email';
    identifier.placeholder = isAdmin ? 'Enter your username' : 'Enter your email';
    document.getElementById('memberRegistration').classList.toggle('hidden', isAdmin);
}

function restoreRememberedLogin() {
    const identifier = document.getElementById('loginEmail');
    const remember = document.getElementById('rememberMe');
    const key = rememberedLoginKey();
    identifier.value = '';
    remember.checked = false;
    const draft = loginDrafts[loginMode];
    if (draft) {
        identifier.value = draft.identifier;
        remember.checked = draft.remember;
        return;
    }
    try {
        const legacyIdentifier = localStorage.getItem('ig_remembered_login_identifier');
        if (legacyIdentifier && legacyIdentifier.includes('@') === (loginMode === 'member')) {
            if (!localStorage.getItem(key)) {
                localStorage.setItem(key, legacyIdentifier);
            }
            localStorage.removeItem('ig_remembered_login_identifier');
        }
        const savedIdentifier = localStorage.getItem(key);
        if (savedIdentifier) {
            identifier.value = savedIdentifier;
            remember.checked = true;
        }
    } catch (error) {
        console.warn('Could not restore the remembered login identifier:', error);
    }
}

function forgetRememberedLogin() {
    try { localStorage.removeItem(rememberedLoginKey()); } catch {}
}

renderLoginMode();
restoreRememberedLogin();

for (const [mode, link] of Object.entries(loginLinks)) {
    link.addEventListener('click', event => {
        if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.defaultPrevented) return;
        event.preventDefault();
        if (mode === loginMode || loginInProgress) return;

        const identifier = document.getElementById('loginEmail');
        const remember = document.getElementById('rememberMe');
        const password = document.getElementById('loginPassword');
        loginDrafts[loginMode] = { identifier: identifier.value, remember: remember.checked };
        if (password.type === 'text') togglePassword();
        password.value = '';
        loginMode = mode;
        window.history.replaceState(null, '', link.href);
        renderLoginMode();
        restoreRememberedLogin();
        hideError();
    });
}

document.getElementById('rememberMe').addEventListener('change', event => {
    if (!event.currentTarget.checked) forgetRememberedLogin();
});
document.getElementById('loginForm').addEventListener('input', event => {
    if (event.target.id === 'loginEmail' || event.target.id === 'loginPassword') hideError();
});

document.getElementById('loginEmail')?.addEventListener('keydown', event => {
    if (event.key !== 'Enter' || !event.currentTarget.value.trim()) return;
    event.preventDefault();
    if (event.currentTarget.reportValidity()) document.getElementById('loginPassword').focus();
});

(function showAuthRedirectMessage() {
    const params = new URLSearchParams(window.location.search);
    if (params.get('auth') === 'device') {
        showError('This browser’s administrator trust ended or moved to another device. Sign in and verify to register it again.');
        window.history.replaceState(null, '', loginMode === 'admin' ? 'index.html?role=admin' : 'index.html');
        return;
    }
    if (params.get('auth') === 'replaced') {
        showError('Your account was signed in on another device. Sign in again to continue.');
        return;
    }
    if (params.get('auth') !== 'expired') return;
    showError('Your session expired. Sign in again to continue.');
    const username = document.getElementById('loginEmail');
    username?.focus();
    window.history.replaceState(null, '', loginMode === 'admin' ? 'index.html?role=admin' : 'index.html');
})();

function showForgotPassword() {
    const modal = document.getElementById('passwordResetDialog');
    if (modal.open) return;
    const emailInput = document.getElementById('recoveryEmail');
    const sendButton = document.getElementById('sendRecoveryButton');
    if (!sendButton.disabled) {
        const identifier = document.getElementById('loginEmail');
        emailInput.value = loginMode === 'member' && identifier.validity.valid ? identifier.value.trim() : '';
        const status = document.getElementById('recoveryStatus');
        status.textContent = '';
        delete status.dataset.state;
        document.getElementById('recoveryDescription').hidden = false;
        document.getElementById('recoveryEmailField').hidden = false;
        document.getElementById('closePasswordReset').textContent = 'Cancel';
        sendButton.hidden = false;
    }
    modal.showModal();
    emailInput.focus();
}

function closeForgotPassword() {
    document.getElementById('passwordResetDialog').close();
}

document.getElementById('passwordResetDialog').addEventListener('click', event => {
    if (event.target === event.currentTarget) closeForgotPassword();
});

async function sendPasswordReset(event) {
    event.preventDefault();
    const button = document.getElementById('sendRecoveryButton');
    if (button.disabled || button.hidden) return;

    const emailInput = document.getElementById('recoveryEmail');
    const email = emailInput.value.trim().toLowerCase();
    if (!email || !emailInput.reportValidity()) return;
    const client = window.ironGrindSupabase;
    const status = document.getElementById('recoveryStatus');
    if (!client) {
        status.dataset.state = 'error';
        status.textContent = 'Password reset did not load. Refresh this page and try again.';
        return;
    }

    const label = document.getElementById('recoveryButtonLabel');
    status.textContent = 'Requesting a reset link…';
    delete status.dataset.state;
    button.disabled = true;
    button.setAttribute('aria-busy', 'true');
    label.textContent = 'Sending…';
    emailInput.readOnly = true;
    try {
        // Supabase allows the production recovery route, but local/preview
        // origins fall back to the Site URL (the login page). Always use the
        // allowlisted recovery page so the email works from every app origin.
        const redirectTo = new URL('reset-password.html', window.location.href).href;
        const { error } = await client.auth.resetPasswordForEmail(email, { redirectTo });
        if (error) throw error;
        status.dataset.state = 'success';
        status.textContent = 'If an account uses that email, a reset link will arrive shortly. Check your inbox and spam folder.';
        const closeButton = document.getElementById('closePasswordReset');
        closeButton.textContent = 'Done';
        if (document.getElementById('passwordResetDialog').open) closeButton.focus();
        document.getElementById('recoveryDescription').hidden = true;
        document.getElementById('recoveryEmailField').hidden = true;
        button.hidden = true;
    } catch (error) {
        console.error('Could not send password reset email:', error);
        status.dataset.state = 'error';
        status.textContent = error?.status === 429
            ? 'Too many reset requests. Wait a moment before trying again.'
            : 'Could not send a reset link. Check your connection and try again.';
    } finally {
        emailInput.readOnly = false;
        button.disabled = false;
        button.removeAttribute('aria-busy');
        label.textContent = 'Send reset link';
    }
}

async function recoverConfirmedRegistration(client, user) {
    let draft;
    try { draft = JSON.parse(localStorage.getItem('ig_registration_draft') || 'null'); }
    catch { draft = null; }
    if (!draft || draft.userId !== user.id) return { recovered: false };
    if (!draft.savedAt || Date.now() - draft.savedAt > 24 * 60 * 60 * 1000) {
        localStorage.removeItem('ig_registration_draft');
        return { recovered: false, expired: true };
    }

    const { data: existing, error: lookupError } = await client
        .from('membership_applications')
        .select('id')
        .eq('auth_user_id', user.id)
        .eq('application_type', 'registration')
        .limit(1)
        .maybeSingle();
    if (lookupError) return { recovered: false, error: lookupError };
    if (existing) {
        localStorage.removeItem('ig_registration_draft');
        return { recovered: false, alreadySubmitted: true };
    }

    const app = draft.application || {};
    const emergency = app.emergencyContact || {};
    const submittedAt = new Date().toISOString();
    const { error: insertError } = await client.from('membership_applications').insert({
        auth_user_id: user.id,
        member_id: null,
        application_type: 'registration',
        full_name: app.fullName,
        email: app.email || user.email,
        mobile: app.mobile,
        date_of_birth: app.dob,
        age: app.age,
        sex: app.sex,
        height: app.height,
        height_unit: app.heightUnit,
        weight_kg: app.weight,
        emergency_contact_data: emergency,
        plan: app.plan,
        plan_price: app.planPrice,
        start_date: app.startDate,
        end_date: app.endDate,
        fitness_goals: app.goals || [],
        health_conditions: app.healthConditions || [],
        other_medical_conditions: app.otherMedicalConditions || '',
        signature_path: app.signature || null,
        status: 'pending',
        submitted_at: submittedAt,
        reviewed_at: null,
        reviewed_by: null
    });
    if (insertError) return { recovered: false, error: insertError };

    localStorage.removeItem('ig_registration_draft');
    return { recovered: true };
}

function setLoginProgress(message = '') {
    loginInProgress = Boolean(message);
    const button = document.querySelector('#loginForm button[type="submit"]');
    button.disabled = loginInProgress;
    document.getElementById('openPasswordReset').disabled = loginInProgress;
    for (const control of [button, ...Object.values(loginLinks)]) {
        const state = control === button ? 'aria-busy' : 'aria-disabled';
        if (loginInProgress) control.setAttribute(state, 'true');
        else control.removeAttribute(state);
    }
    document.getElementById('signInButtonLabel').textContent = message || 'Sign in';
    document.getElementById('signInProgress').textContent = message;
}

async function handleLogin(event) {
    event.preventDefault();
    if (loginInProgress) return;
    hideError();

    const email = document.getElementById('loginEmail').value.trim().toLowerCase();
    const password = document.getElementById('loginPassword').value;
    const remember = document.getElementById('rememberMe').checked;
    if (!remember) forgetRememberedLogin();
    if (!email || !password) {
        showError('Please fill in all fields.');
        return;
    }

    setLoginProgress('Signing in…');
    let navigating = false;

    try {
        const supabaseClient = window.ironGrindSupabase;
        if (!supabaseClient) {
            showError('Sign-in did not load. Refresh this page and try again.');
            return;
        }
        const isAdmin = loginMode === 'admin';
        const endpoint = isAdmin ? 'admin-username-login' : 'member-password-login';
        const { data: response, error: loginError } = await supabaseClient.functions.invoke(endpoint, {
            body: isAdmin ? { username: email, password } : { email, password }
        });
        if (loginError || !response?.session) {
            const httpStatus = loginError?.context?.status;
            let detail = response;
            try { if (loginError?.context) detail = await loginError.context.json(); } catch {}
            if (!isAdmin && (detail?.code === 'email_not_confirmed' || /email not confirmed/i.test(detail?.error || ''))) {
                showError('Confirm your email using the link in your inbox, then try signing in again.');
            } else if (httpStatus === 429) {
                showError('Too many sign-in attempts. Wait five minutes and try again.');
            } else if (httpStatus === 400 || httpStatus === 401) {
                showError(isAdmin ? 'Incorrect username or password.' : 'Incorrect email or password.');
            } else {
                showError('Sign-in is temporarily unavailable. Check your connection and try again.');
            }
            return;
        }
        const { data, error } = await supabaseClient.auth.setSession(response.session);

        if (!error && data?.user) {
            setLoginProgress('Verifying sign-in…');

            if (isAdmin) {
                try {
                    const { data: staff, error: staffError } = await supabaseClient.from('authorized_accounts')
                        .select('full_name,username,role,is_active').eq('auth_user_id', data.user.id).maybeSingle();
                    if (staffError || !staff?.is_active || !['admin', 'staff'].includes(staff.role)) throw new Error('Active administrator or staff access is required.');
                    if (staff.role === 'admin') {
                        let browserTrust;
                        try { browserTrust = await window.prepareAdminDeviceTrust(supabaseClient, 'dashboard'); }
                        catch (error) { console.warn('Trusted browser could not be prepared:', error.message); }
                        if (browserTrust?.reusable) {
                            await browserTrust.complete();
                        } else {
                        await window.waitForAdminDeviceApproval(supabaseClient, 'dashboard');
                        await window.verifyAdminAuthenticator(supabaseClient, Boolean(browserTrust));
                        const { error: activationError } = await supabaseClient.rpc('activate_account_session');
                        if (activationError?.message === 'ADMIN_BROWSER_STILL_ACTIVE') {
                            throw new Error('The other admin browser became active again. Sign in again and approve the request there.');
                        }
                        if (activationError?.message === 'ADMIN_APPROVAL_REQUIRED') {
                            throw new Error('This browser has no active approval. Close this login page, reopen IronGrind, and start a new sign-in request.');
                        }
                        if (activationError?.message === 'ACCOUNT_SESSION_REPLACED') {
                            throw new Error('This sign-in session has ended. Open a fresh login page and sign in again.');
                        }
                        if (activationError) {
                            console.warn('Administrator session activation failed:', activationError.code, activationError.message);
                            throw new Error(`Could not secure your administrator session (${activationError.code || 'unknown'}). Please sign in again.`);
                        }
                            if (browserTrust) {
                                try { await browserTrust.complete(); }
                                catch (error) { console.warn('Browser could not be registered as trusted:', error.message); }
                            }
                        }
                        try {
                            const { error: auditError } = await supabaseClient.rpc('admin_log_session_event', { p_event: 'signed_in' });
                            if (auditError) console.warn('Could not record administrator sign-in:', auditError.code);
                        } catch (auditError) {
                            console.warn('Could not record administrator sign-in:', auditError);
                        }
                        setLoginProgress('Opening dashboard…');
                        saveLoginSession({
                            role: 'admin', username: staff.username, fullName: staff.full_name, loginTime: new Date().toISOString()
                        }, remember, email);
                        navigating = true;
                        return;
                    }
                } catch (verificationError) {
                    await supabaseClient.auth.signOut({ scope: 'local' });
                    showError(verificationError.message || 'Administrator verification failed.');
                    return;
                }
            }

            if (loginMode === 'member') {
                try { await window.requireMemberDeviceApproval(supabaseClient); }
                catch (deviceError) {
                    await supabaseClient.auth.signOut({ scope: 'local' });
                    showError(deviceError.message || 'Member device approval is required.');
                    return;
                }
            }
            try { await window.requireAdminMfa(supabaseClient); }
            catch (mfaError) {
                await supabaseClient.auth.signOut({ scope: 'local' });
                showError(mfaError.message || 'Administrator verification is required.');
                return;
            }
            const { error: sessionError } = await supabaseClient.rpc('activate_account_session');
            if (sessionError) {
                await supabaseClient.auth.signOut({ scope: 'local' });
                showError('Could not secure your sign-in session. Please sign in again.');
                return;
            }
            const recovery = loginMode === 'admin' ? { recovered: false } : await recoverConfirmedRegistration(supabaseClient, data.user);
            if (recovery.error) {
                await supabaseClient.auth.signOut({ scope: 'local' });
                console.error('Could not complete saved registration:', recovery.error);
                showError('We could not submit your saved application. Please try again or contact the gym for help.');
                return;
            }
            if (recovery.recovered) {
                await supabaseClient.auth.signOut({ scope: 'local' });
                showError('Your registration application has been submitted and is waiting for admin approval.');
                return;
            }

            const { data: profile, error: profileError } = await supabaseClient
                .from(isAdmin ? 'authorized_accounts' : 'profiles')
                .select('role, username, full_name')
                .eq(isAdmin ? 'auth_user_id' : 'id', data.user.id)
                .single();

            if (profileError || !profile) {
                await supabaseClient.auth.signOut({ scope: 'local' });
                console.error('Could not load the signed-in account profile:', profileError);
                showError('We could not load your account. Try again or contact gym staff for help.');
                return;
            }

            const role = ['admin', 'staff'].includes(profile.role) ? profile.role : 'customer';
            if ((loginMode === 'admin') !== (['admin', 'staff'].includes(role))) {
                await supabaseClient.auth.signOut({ scope: 'local' });
                showError(loginMode === 'admin' ? 'Invalid username or password.' : 'Please sign in using your assigned username and password.');
                return;
            }
            if (role === 'customer') {
                const { data: member, error: memberError } = await supabaseClient
                    .from('members')
                    .select('id')
                    .eq('auth_user_id', data.user.id)
                    .maybeSingle();
                if (memberError) {
                    await supabaseClient.auth.signOut({ scope: 'local' });
                    showError('We could not check your membership. Please contact the gym admin.');
                    return;
                }
                if (!member) {
                    const { data: application, error: applicationError } = await supabaseClient
                        .from('membership_applications')
                        .select('id, status, application_type, plan')
                        .eq('auth_user_id', data.user.id)
                        .order('submitted_at', { ascending: false })
                        .limit(1)
                        .maybeSingle();
                    await supabaseClient.auth.signOut({ scope: 'local' });
                    if (applicationError) {
                        showError('We could not check your application status. Please contact the gym admin.');
                        return;
                    }
                    if (application?.status === 'rejected' && showRejectedApplicationPopup(application, data.user.id)) return;
                    showError(application?.status === 'rejected'
                        ? 'Your application was not approved. Please contact the gym admin.'
                        : application
                            ? 'Your membership application is awaiting admin approval.'
                            : 'No registration application was found for this account. Please contact the gym admin to recover your registration.');
                    return;
                }
            }

            const session = {
                role,
                username: profile.username || data.user.email,
                fullName: profile.full_name || data.user.email,
                loginTime: new Date().toISOString()
            };
            if (role === 'admin' || role === 'staff') {
                try {
                    const { error: logError } = await supabaseClient.rpc('admin_log_session_event', { p_event: 'signed_in' });
                    if (logError) console.error('Could not record staff/admin sign-in:', logError);
                } catch (logError) { console.error('Could not record staff/admin sign-in:', logError); }
            } else {
                try {
                    const { error: logError } = await supabaseClient.rpc('log_account_activity', { p_event: 'member_signed_in' });
                    if (logError) console.error('Could not log member sign-in:', logError);
                } catch (error) { console.error('Could not log member sign-in:', error); }
            }
            setLoginProgress('Opening dashboard…');
            saveLoginSession(session, remember, email);
            navigating = true;
            return;
        }

        if (error) await supabaseClient.auth.signOut({ scope: 'local' });

        showError('We could not finish signing in. Please try again.');
    } catch (error) {
        console.error('Login failed:', error);
        showError('Unable to connect to the login service. Please try again.');
    } finally {
        if (!navigating) setLoginProgress();
    }
}

function saveLoginSession(session, remember, loginIdentifier) {
    if (session.role === 'admin' && session.username) {
        const storeUnlockKey = `ig_store_unlocked:${encodeURIComponent(String(session.username).trim().toLowerCase())}`;
        localStorage.removeItem(storeUnlockKey);
    }
    localStorage.removeItem('irongrind_session');
    sessionStorage.removeItem('irongrind_session');
    sessionStorage.setItem('irongrind_session', JSON.stringify(session));
    if (remember && loginIdentifier) {
        try { localStorage.setItem(rememberedLoginKey(), loginIdentifier); } catch {}
    }
    window.location.replace(session.role === 'admin' ? 'admin.html' : session.role === 'staff' ? 'staff.html' : 'customer.html');
}
// Remove plaintext passwords written by the retired browser-only login flow.
try {
    const storedUsers = JSON.parse(localStorage.getItem('ig_users') || '[]');
    if (Array.isArray(storedUsers)) {
        const sanitizedUsers = storedUsers.map(({ password, ...user }) => user);
        localStorage.setItem('ig_users', JSON.stringify(sanitizedUsers));
    }
} catch {
    localStorage.removeItem('ig_users');
}
