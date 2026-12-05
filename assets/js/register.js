function localDateStr(date = new Date()) {
    const parts = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Manila', year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(date);
    const part = type => parts.find(item => item.type === type)?.value;
    return `${part('year')}-${part('month')}-${part('day')}`;
}
function todayStr() { return localDateStr(); }
function addDays(dateStr, days) {
    const [year, month, day] = dateStr.split('-').map(Number);
    return new Date(Date.UTC(year, month - 1, day + days, 12)).toISOString().slice(0, 10);
}
function loadDB(key) {
    try { return JSON.parse(localStorage.getItem('ig_' + key)) || []; }
    catch { return []; }
}

function saveDB(key, data) { localStorage.setItem('ig_' + key, JSON.stringify(data)); }
function composeRegistrationName() {
    return ['regFirstName', 'regMiddleName', 'regLastName']
        .map(id => document.getElementById(id).value.trim()).filter(Boolean).join(' ');
}
function validPersonName(value) {
    const name = String(value || '').trim();
    return name.length > 0 && name.length <= 150 && /\p{L}/u.test(name) && !/[\p{N}\p{Cc}\p{Cf}]/u.test(name);
}
function phLocalToStored(value) {
    const digits = String(value || '').replace(/\D/g, '');
    return /^9\d{9}$/.test(digits) ? `0${digits}` : '';
}
function toggleRegPassword(inputId, iconId) {
    const input = document.getElementById(inputId);
    const icon = document.getElementById(iconId);
    if (input.type === 'password') { input.type = 'text'; icon.classList.replace('fa-eye', 'fa-eye-slash'); }
    else { input.type = 'password'; icon.classList.replace('fa-eye-slash', 'fa-eye'); }
}
function showError(msg) {
    document.getElementById('regErrorText').textContent = msg;
    document.getElementById('regError').classList.remove('hidden');
    window.scrollTo({ top: document.getElementById('regError').offsetTop - 100, behavior: 'smooth' });
}
function hideError() { document.getElementById('regError').classList.add('hidden'); }
function openModal(html) {
    document.getElementById('modalContent').innerHTML = html;
    document.getElementById('modalOverlay').classList.remove('hidden');
}
function closeModal() { document.getElementById('modalOverlay').classList.add('hidden'); }

const registrationSignature = initDigitalSignature('registrationSignature', 'clearRegistrationSignature');

const registrationHeight = document.getElementById('regHeight');
const registrationHeightUnit = document.getElementById('regHeightUnit');
let previousHeightUnit = registrationHeightUnit.value;
registrationHeightUnit.addEventListener('change', function() {
    const nextUnit = this.value;
    const enteredHeight = Number(registrationHeight.value);
    if (registrationHeight.value && Number.isFinite(enteredHeight) && enteredHeight > 0 && previousHeightUnit !== nextUnit) {
        const convertedHeight = previousHeightUnit === 'cm' ? enteredHeight / 30.48 : enteredHeight * 30.48;
        registrationHeight.value = String(Number(convertedHeight.toFixed(2)));
    }
    previousHeightUnit = nextUnit;
});

document.getElementById('regDob').addEventListener('change', function() {
    const dob = new Date(this.value);
    if (isNaN(dob)) return;
    const today = new Date();
    let age = today.getFullYear() - dob.getFullYear();
    const m = today.getMonth() - dob.getMonth();
    if (m < 0 || (m === 0 && today.getDate() < dob.getDate())) age--;
    document.getElementById('regAge').value = age >= 0 ? age : '';
});

const otherMedicalChoice = document.getElementById('otherMedicalChoice');
const otherMedicalDetailsGroup = document.getElementById('otherMedicalDetailsGroup');
const otherMedicalDetailsInput = document.getElementById('otherMedicalDetails');

function updateOtherMedicalDetails() {
    const hasOtherCondition = otherMedicalChoice.checked;
    otherMedicalDetailsGroup.classList.toggle('hidden', !hasOtherCondition);
    otherMedicalDetailsInput.required = hasOtherCondition;
    if (!hasOtherCondition) otherMedicalDetailsInput.value = '';
}

otherMedicalChoice.addEventListener('change', updateOtherMedicalDetails);
updateOtherMedicalDetails();

function updateDatesFromPlan() {
    const plan = document.querySelector('input[name="regPlan"]:checked');
    if (!plan) return;
    const start = todayStr();
    const days = Number(plan.dataset.days);
    document.getElementById('regStartDate').value = start;
    document.getElementById('regEndDate').value = addDays(start, days);
}
document.querySelectorAll('input[name="regPlan"]').forEach(r => r.addEventListener('change', updateDatesFromPlan));

async function loadRegistrationPlans() {
    const client = window.ironGrindSupabase;
    if (!client) return;
    const { data, error } = await client.from('membership_plans')
        .select('name,price,duration_days,promo_price,promo_starts_at,promo_ends_at').eq('is_active', true);
    if (error) {
        console.error('Could not load the membership plan catalogue:', error);
        return;
    }
    const now = Date.now();
    const promoDate = new Intl.DateTimeFormat('en-PH', {
        dateStyle: 'medium', timeStyle: 'short', timeZone: 'Asia/Manila'
    });
    for (const input of document.querySelectorAll('input[name="regPlan"]')) {
        const plan = data.find(row => row.name === input.value.split('|')[0]);
        if (!plan) {
            input.disabled = true;
            input.checked = false;
            continue;
        }
        const promoStart = Date.parse(plan.promo_starts_at);
        const promoEnd = Date.parse(plan.promo_ends_at);
        const promoActive = plan.promo_price != null && promoStart <= now && now < promoEnd;
        const price = Number(promoActive ? plan.promo_price : plan.price);
        input.value = `${plan.name}|${price}`;
        input.dataset.days = plan.duration_days;
        const terms = input.closest('label').querySelector('[data-plan-terms]');
        terms.textContent =
            `₱${price.toLocaleString('en-PH')}${promoActive ? ` promo (regular ₱${Number(plan.price).toLocaleString('en-PH')})` : ''} · ${plan.duration_days} ${plan.duration_days === 1 ? 'day' : 'days'}`;
        if (promoActive || (plan.promo_price != null && now < promoStart && promoStart < promoEnd)) {
            const note = document.createElement('small');
            note.className = 'registration-promo-note';
            note.textContent = promoActive
                ? `Promo ends ${promoDate.format(promoEnd)} (PH time)`
                : `Upcoming promo: ₱${Number(plan.promo_price).toLocaleString('en-PH')}, ${promoDate.format(promoStart)} to ${promoDate.format(promoEnd)} (PH time)`;
            terms.append(note);
        }
    }
    updateDatesFromPlan();
}
void loadRegistrationPlans();

async function submitRegistration(event) {
    event.preventDefault();
    hideError();

    const fullName = composeRegistrationName();
    const dob = document.getElementById('regDob').value;
    const age = Number(document.getElementById('regAge').value);
    const sex = document.getElementById('regSex').value;
    const mobileLocal = document.getElementById('regMobile').value.replace(/\D/g, '');
    const mobile = phLocalToStored(mobileLocal);
    const height = document.getElementById('regHeight').value;
    const heightUnit = height ? document.getElementById('regHeightUnit').value : null;
    const weight = document.getElementById('regWeight').value;
    const ecName = document.getElementById('regEcName').value.trim();
    const ecRelation = document.getElementById('regEcRelation').value.trim();
    const ecContactLocal = document.getElementById('regEcContact').value.replace(/\D/g, '');
    const ecContact = phLocalToStored(ecContactLocal);

    const planInput = document.querySelector('input[name="regPlan"]:checked');
    if (!planInput) { showError('Please select a membership plan.'); return; }
    const [planName, planPrice] = planInput.value.split('|');
    const startDate = document.getElementById('regStartDate').value || todayStr();
    let endDate = document.getElementById('regEndDate').value;
    if (!endDate) {
        endDate = addDays(startDate, Number(planInput.dataset.days));
    }

    const healthConditions = [];
    if (document.getElementById('hcHighBp').checked) healthConditions.push('High Blood Pressure');
    if (document.getElementById('hcHeart').checked) healthConditions.push('Heart Condition');
    if (document.getElementById('hcAsthma').checked) healthConditions.push('Asthma');
    if (document.getElementById('hcInjury').checked) healthConditions.push('Recent Injury');
    const otherMedicalConditions = otherMedicalChoice.checked ? otherMedicalDetailsInput.value.trim() : '';

    const goals = Array.from(document.querySelectorAll('input[name="goal"]:checked')).map(g => g.value);

    if (!document.getElementById('agreeRules').checked) { showError('You must agree to the Rules and Agreement.'); return; }
    if (!document.getElementById('agreeWaiver').checked) { showError('You must accept the Liability Waiver.'); return; }
    if (otherMedicalChoice.checked && !otherMedicalConditions) { showError('Please specify your other medical condition details.'); return; }
    if (!registrationSignature || registrationSignature.isEmpty()) { showError('Please add your digital signature.'); return; }

    const email = document.getElementById('regEmail').value.trim().toLowerCase();
    const password = document.getElementById('regPassword').value;
    const confirm = document.getElementById('regConfirmPassword').value;

    if (!fullName || !dob || !mobile) { showError('Please complete all required personal information.'); return; }
    const nameFields = ['regFirstName', 'regMiddleName', 'regLastName'].map(id => document.getElementById(id).value.trim()).filter(Boolean);
    if (!validPersonName(fullName) || nameFields.some(name => !validPersonName(name)) || !validPersonName(ecName)) {
        showError('Names must contain letters and cannot contain numbers. Please check the member and emergency contact names.');
        return;
    }
    if (!/^9\d{9}$/.test(mobileLocal)) { showError('Enter the 10 digits after +63, beginning with 9.'); return; }
    if (age < 12) { showError('You must be at least 12 years old to register.'); return; }
    if (!ecName || !ecRelation || !ecContact) { showError('Please complete the emergency contact details.'); return; }
    if (!/^9\d{9}$/.test(ecContactLocal)) { showError('Enter the emergency contact’s 10 digits after +63, beginning with 9.'); return; }
    if (email.length > 254) { showError('Email address must be 254 characters or fewer.'); return; }
    if (!email || !document.getElementById('regEmail').checkValidity()) { showError('Enter a valid email address for your account.'); return; }
    if (!newPasswordValid(password, 8)) { showError(newPasswordMessage(8)); return; }
    if (password !== confirm) { showError('Passwords do not match.'); return; }

    const application = {
        id: null,
        fullName, dob, age, sex, mobile,
        height: height ? Number(height) : null,
        heightUnit,
        weight: weight ? Number(weight) : null,
        emergencyContact: { name: ecName, relationship: ecRelation, contact: ecContact },
        plan: planName, planPrice: Number(planPrice),
        startDate, endDate,
        healthConditions, otherMedicalConditions, goals,
        signature: registrationSignature.toDataURL(),
        email,
        submittedAt: new Date().toISOString(),
        status: 'pending'
    };

    const submitButton = document.querySelector('#registrationForm button[type="submit"]');
    if (submitButton.disabled) return;
    submitButton.disabled = true;
    submitButton.innerHTML = '<i class="fas fa-spinner fa-spin"></i> Creating account…';
    try {
        const { data, error } = await window.ironGrindSupabase.functions.invoke('member-registration', {
            body: { email, password, application, acceptedRules: true, acceptedWaiver: true }
        });
        if (error || !data?.applicationId) {
            let details = data;
            try { if (error?.context) details = await error.context.json(); } catch { /* Keep the generic response when no JSON body is available. */ }
            if (details?.code === 'EMAIL_IN_USE') {
                showError('This email already has an account. Sign in, use Forgot Password, or contact gym staff if registration was interrupted.');
                return;
            }
            showError(details?.error || 'The application could not be submitted. No account should have been kept; try again or contact gym staff.');
            return;
        }
        application.id = data.applicationId;
        application.submittedAt = new Date().toISOString();
        localStorage.removeItem('ig_registration_draft');
        showSuccessModal(application, true, false, true);
    } catch (error) {
        console.error('Registration submission failed:', error);
        showError('Could not connect to the registration service. Please try again.');
    } finally {
        submitButton.disabled = false;
        submitButton.innerHTML = '<i class="fas fa-paper-plane"></i> Submit Membership Application';
    }
}

async function completeConfirmedRegistration() {
    if (new URLSearchParams(window.location.search).get('completeApplication') !== '1') return;
    const client = window.ironGrindSupabase;
    const { data: { session }, error } = await client.auth.getSession();
    if (error || !session?.user) {
        showError('Your email confirmation did not open a signed-in session. Sign in or request a new confirmation email.');
        return;
    }
    const { error: activationError } = await client.rpc('activate_account_session');
    if (activationError) {
        showError('Your email is confirmed, but your session could not be opened. Sign in again or contact gym staff.');
        return;
    }
    const { data: member, error: lookupError } = await client.from('members')
        .select('id,full_name,email,application_status,membership_plans(name,price)')
        .eq('auth_user_id', session.user.id).maybeSingle();
    if (lookupError || !member) {
        showError('Your email is confirmed, but no membership request is linked to this account. Contact gym staff.');
        return;
    }
    localStorage.removeItem('ig_registration_draft');
    showSuccessModal({ id: member.id, fullName: member.full_name, email: member.email,
        plan: member.membership_plans?.name, planPrice: member.membership_plans?.price }, false, true, true);
}

document.addEventListener('DOMContentLoaded', completeConfirmedRegistration);

function showSuccessModal(app, confirmationRequired = false, emailJustConfirmed = false, applicationAlreadySubmitted = false) {
    openModal(`
        <div style="text-align:center; padding:8px 0;">
            <div style="width:72px; height:72px; border-radius:50%; background:rgba(46,204,113,0.15); color:#2ecc71; display:flex; align-items:center; justify-content:center; font-size:2rem; margin:0 auto 16px;">
                <i class="fas fa-check-circle"></i>
            </div>
            <h3 style="justify-content:center; display:flex;"><i class="fas ${confirmationRequired ? 'fa-envelope' : 'fa-check-circle'}"></i> ${confirmationRequired ? 'Confirm Your Email' : 'Application Submitted!'}</h3>
            <p class="modal-sub" style="text-align:center;">${confirmationRequired
                ? applicationAlreadySubmitted
                    ? `Your application has been received, ${app.fullName}, and is waiting for gym review. Confirm your email before signing in.`
                    : `Your account was created, ${app.fullName}. Confirm your email to submit your application for staff or administrator review.`
                : emailJustConfirmed
                    ? `Your application has been sent to the gym for review, ${app.fullName}, and is awaiting approval.`
                    : `Thank you, <strong>${app.fullName}</strong>. Your application is now pending staff or administrator approval.`}</p>
            <div class="registration-summary">
                ${confirmationRequired && !applicationAlreadySubmitted ? '' : `<div style="display:flex; justify-content:space-between; margin-bottom:8px;"><span style="color:#8b95a9;">Application ID:</span><code style="color:#ff6b2b;">${app.id}</code></div>`}
                <div style="display:flex; justify-content:space-between; margin-bottom:8px;"><span style="color:#8b95a9;">Plan:</span><strong>${app.plan}</strong></div>
                <div style="display:flex; justify-content:space-between; margin-bottom:8px;"><span style="color:#8b95a9;">Amount:</span><strong>₱${app.planPrice.toLocaleString()}</strong></div>
                <div style="display:flex; justify-content:space-between; margin-bottom:8px;"><span style="color:#8b95a9;">Email:</span><strong>${app.email}</strong></div>
                <div style="display:flex; justify-content:space-between;"><span style="color:#8b95a9;">Status:</span><span class="badge-status reserved">${confirmationRequired && !applicationAlreadySubmitted ? 'Confirm email first' : 'Pending review'}</span></div>
            </div>
            <div style="background:rgba(255,107,43,0.08); border:1px solid rgba(255,107,43,0.25); border-radius:14px; padding:14px; font-size:0.8rem; color:#8b95a9; text-align:left; margin-top:16px;">
                <i class="fas fa-info-circle" style="color:#ff6b2b;"></i>
                ${confirmationRequired
                    ? applicationAlreadySubmitted
                        ? 'Your application is already in the gym review queue. Confirm your email to activate sign-in, then wait for staff or administrator review.'
                        : 'Check your email and confirm your account. Return to this browser after confirmation to finish submitting your application. Your form is saved here temporarily; your password is not stored.'
                    : emailJustConfirmed
                        ? 'Authorized staff or the administrator must approve your registration before you can access the member portal. Contact the gym if you need to follow up.'
                        : 'Visit the gym to complete your payment. Once approved, sign in with your email and password.'}
            </div>
        </div>
        <div class="modal-actions">
            <a href="index.html" class="btn-primary" style="text-decoration:none; justify-content:center; padding:12px;">Go to Login</a>
        </div>
    `);
}
