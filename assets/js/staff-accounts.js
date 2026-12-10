const staffAccountsClient = window.ironGrindSupabase;
const staffAccountForm = document.getElementById('staffAccountForm');
const staffTimestamp = new Intl.DateTimeFormat('en-PH', {
    dateStyle: 'medium', timeStyle: 'short', timeZone: 'Asia/Manila',
});

function composeStaffName(firstName, middleInitial, lastName) {
    const first = firstName.trim().replace(/\s+/g, ' ');
    const last = lastName.trim().replace(/\s+/g, ' ');
    const middle = middleInitial.trim();
    if (!validPersonName(first) || !validPersonName(last)) throw new Error('Staff first and last names must contain letters and cannot contain numbers.');
    if (middle && !/^\p{L}\.?$/u.test(middle)) throw new Error('Enter one letter for the middle initial, optionally followed by a period.');
    const fullName = [first, middle ? `${middle.replace('.', '').toUpperCase()}.` : '', last].filter(Boolean).join(' ');
    if (fullName.length > 150) throw new Error('The combined name must be 150 characters or fewer.');
    return fullName;
}

function setStaffAccountsMessage(message, isError = false) {
    const status = document.getElementById('staffAccountsStatus');
    if (!status) return;
    status.textContent = message;
    status.classList.toggle('error', isError);
}

async function callStaffAccountService(body) {
    const { data, error } = await staffAccountsClient.functions.invoke('admin-create-staff', { body });
    if (error) {
        const detail = await error.context?.json?.().catch(() => null);
        throw new Error(detail?.error || error.message || 'Staff account request failed.');
    }
    if (data?.error) throw new Error(data.error);
    return data;
}

function filterStaffDirectory() {
    const query = (document.getElementById('staffDirectorySearch')?.value || '').trim().toLowerCase();
    const cards = document.querySelectorAll('#staffAccountsList .staff-account-card');
    let matches = 0;
    cards.forEach(card => {
        card.hidden = !card.dataset.searchText.includes(query);
        if (!card.hidden) matches++;
    });
    setStaffAccountsMessage(query
        ? matches ? `${matches} of ${cards.length} staff accounts.` : 'No matching staff accounts.'
        : `${cards.length} staff account${cards.length === 1 ? '' : 's'}.`);
}

async function loadStaffAccounts() {
    const list = document.getElementById('staffAccountsList');
    if (!list) return;
    list.setAttribute('aria-busy', 'true');
    setStaffAccountsMessage('Loading staff accounts…');
    try {
        const data = await callStaffAccountService({ action: 'list' });
        list.replaceChildren();
        const staff = Array.isArray(data?.staff) ? data.staff : [];
        if (!staff.length) {
            setStaffAccountsMessage('No staff accounts yet.');
            return;
        }
        staff.forEach(account => {
            const card = document.createElement('article');
            card.className = 'staff-account-card';
            card.dataset.searchText = [account.full_name, account.username, account.email].filter(Boolean).join(' ').toLowerCase();
            const identity = document.createElement('div');
            identity.className = 'staff-account-identity';
            const name = document.createElement('strong');
            name.className = 'staff-account-name';
            name.textContent = account.full_name || 'Staff member';
            const meta = document.createElement('small');
            meta.className = 'staff-account-meta';
            meta.textContent = `@${account.username || '—'} · ${account.is_active ? 'Active' : 'Inactive'}`;
            identity.append(name, meta);

            const actions = document.createElement('div');
            actions.className = 'staff-account-actions';
            const details = document.createElement('button');
            details.type = 'button';
            details.className = 'btn-sm';
            details.textContent = 'Details';
            details.setAttribute('aria-expanded', 'false');
            const detailsPanel = document.createElement('div');
            detailsPanel.className = 'staff-account-details';
            detailsPanel.hidden = true;
            const fields = document.createElement('dl');
            const created = account.created_at ? new Date(account.created_at) : null;
            const unavailableDetails = account.auth_user_id ? 'Not provided' : 'Not migrated from V1 profile';
            for (const [label, value, unavailable] of [
                ['Email', account.email, unavailableDetails],
                ['Mobile number', account.phone_number, unavailableDetails],
                ['Gender', account.gender, unavailableDetails],
                ['Created at', created && !Number.isNaN(created.getTime()) ? staffTimestamp.format(created) : ''],
                ['Password reset at', account.password_reset_history_unavailable ? 'Unavailable' :
                    account.password_reset_at ? staffTimestamp.format(new Date(account.password_reset_at)) : 'No reset recorded'],
            ]) {
                const field = document.createElement('div');
                const title = document.createElement('dt');
                title.textContent = label;
                const content = document.createElement('dd');
                content.textContent = value || unavailable || 'Not provided';
                field.append(title, content);
                fields.append(field);
            }
            detailsPanel.append(fields);
            const passwordButton = document.createElement('button');
            passwordButton.type = 'button';
            passwordButton.className = 'btn-sm';
            passwordButton.textContent = 'Reset / Set Password';
            passwordButton.disabled = !account.auth_user_id;
            passwordButton.title = account.auth_user_id ? 'Set a new password for this staff account' : 'This imported account needs a V2 login linked first';
            const passwordForm = document.createElement('form');
            passwordForm.className = 'staff-password-reset-form';
            passwordForm.hidden = true;
            const passwordLabel = document.createElement('label');
            passwordLabel.textContent = 'New password';
            const passwordInput = document.createElement('input');
            passwordInput.type = 'password';
            passwordInput.required = true;
            passwordInput.minLength = 12;
            passwordInput.maxLength = 128;
            passwordInput.autocomplete = 'new-password';
            passwordInput.setAttribute('aria-label', 'New staff password');
            const confirmLabel = document.createElement('label');
            confirmLabel.textContent = 'Confirm new password';
            const confirmInput = document.createElement('input');
            confirmInput.type = 'password';
            confirmInput.required = true;
            confirmInput.minLength = 12;
            confirmInput.maxLength = 128;
            confirmInput.autocomplete = 'new-password';
            confirmInput.setAttribute('aria-label', 'Confirm new staff password');
            const showLabel = document.createElement('label');
            showLabel.className = 'staff-password-show';
            const showInput = document.createElement('input');
            showInput.type = 'checkbox';
            showLabel.append(showInput, document.createTextNode(' Show passwords'));
            showInput.addEventListener('change', () => {
                const type = showInput.checked ? 'text' : 'password';
                passwordInput.type = type;
                confirmInput.type = type;
            });
            const clearPasswordForm = () => {
                passwordForm.reset();
                passwordInput.type = 'password';
                confirmInput.type = 'password';
                passwordForm.hidden = true;
                passwordButton.hidden = false;
            };
            const formStatus = document.createElement('p');
            formStatus.className = 'activity-help';
            formStatus.setAttribute('role', 'status');
            const submitPassword = document.createElement('button');
            submitPassword.type = 'submit';
            submitPassword.className = 'btn-sm btn-danger';
            submitPassword.textContent = 'Set new password';
            const cancelPassword = document.createElement('button');
            cancelPassword.type = 'button';
            cancelPassword.className = 'btn-sm';
            cancelPassword.textContent = 'Cancel';
            cancelPassword.addEventListener('click', () => {
                clearPasswordForm();
            });
            const passwordActions = document.createElement('div');
            passwordActions.className = 'staff-password-actions';
            passwordActions.append(submitPassword, cancelPassword);
            passwordForm.append(passwordLabel, passwordInput, confirmLabel, confirmInput, showLabel, passwordActions, formStatus);
            passwordButton.addEventListener('click', () => {
                passwordButton.hidden = true;
                passwordForm.hidden = false;
                passwordInput.focus();
            });
            passwordForm.addEventListener('submit', async event => {
                event.preventDefault();
                const password = passwordInput.value;
                if (password !== confirmInput.value) {
                    formStatus.textContent = 'The passwords do not match.';
                    formStatus.classList.add('error');
                    return;
                }
                if (!newPasswordValid(password, 12)) {
                    passwordInput.reportValidity();
                    formStatus.textContent = 'Use 12–128 characters with uppercase and lowercase letters, a number, and a symbol.';
                    formStatus.classList.add('error');
                    return;
                }
                submitPassword.disabled = true;
                cancelPassword.disabled = true;
                formStatus.classList.remove('error');
                formStatus.textContent = 'Setting new password…';
                try {
                    const result = await callStaffAccountService({ action: 'set_password', id: account.id, password });
                    clearPasswordForm();
                    await loadStaffAccounts();
                    setStaffAccountsMessage(result?.auditRecorded === true
                        ? `Password updated for ${account.full_name}.`
                        : 'Password updated. The reset timestamp could not be confirmed.', result?.auditRecorded !== true);
                } catch (error) {
                    formStatus.textContent = error.message || 'Could not set the new password.';
                    formStatus.classList.add('error');
                } finally {
                    submitPassword.disabled = false;
                    cancelPassword.disabled = false;
                }
            });
            detailsPanel.append(passwordButton, passwordForm);
            details.addEventListener('click', () => {
                detailsPanel.hidden = !detailsPanel.hidden;
                details.setAttribute('aria-expanded', String(!detailsPanel.hidden));
                details.textContent = detailsPanel.hidden ? 'Details' : 'Hide details';
                if (detailsPanel.hidden) {
                    clearPasswordForm();
                }
            });

            const toggle = document.createElement('button');
            toggle.type = 'button';
            toggle.className = account.is_active ? 'btn-sm btn-danger' : 'btn-sm';
            toggle.textContent = account.is_active ? 'Deactivate' : 'Activate';
            toggle.addEventListener('click', async () => {
                toggle.disabled = true;
                try {
                    await callStaffAccountService({ action: 'set_active', id: account.id, isActive: !account.is_active });
                    await loadStaffAccounts();
                } catch (error) {
                    setStaffAccountsMessage(error.message || 'Could not update this account.', true);
                    toggle.disabled = false;
                }
            });
            actions.append(details, toggle);
            card.append(identity, actions, detailsPanel);
            list.append(card);
        });
        filterStaffDirectory();
    } catch (error) {
        list.replaceChildren();
        setStaffAccountsMessage(error.message || 'Could not load staff accounts.', true);
    } finally {
        list.removeAttribute('aria-busy');
    }
}

staffAccountForm?.addEventListener('submit', async event => {
    event.preventDefault();
    if (!staffAccountForm.reportValidity()) return;
    if (document.getElementById('staffPassword').value !== document.getElementById('staffConfirmPassword').value) return;
    if (!newPasswordValid(document.getElementById('staffPassword').value, 12)) {
        document.getElementById('staffPassword').reportValidity();
        return;
    }
    const button = staffAccountForm.querySelector('[type="submit"]');
    const status = document.getElementById('staffAccountStatus');
    button.disabled = true;
    status.textContent = 'Creating staff account…';
    status.classList.remove('error');
    try {
        await callStaffAccountService({
            username: document.getElementById('staffUsername').value.trim(),
            fullName: composeStaffName(document.getElementById('staffFirstName').value, document.getElementById('staffMiddleInitial').value, document.getElementById('staffLastName').value),
            email: document.getElementById('staffEmail').value.trim(),
            phoneNumber: document.getElementById('staffMobile').value.replace(/\D/g, ''),
            gender: document.getElementById('staffGender').value,
            password: document.getElementById('staffPassword').value,
        });
        staffAccountForm.reset();
        status.textContent = 'Staff account created.';
        await loadStaffAccounts();
    } catch (error) {
        status.textContent = error.message || 'Could not create staff account.';
        status.classList.add('error');
    } finally {
        button.disabled = false;
    }
});
