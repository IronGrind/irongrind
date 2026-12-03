const staffClient = window.ironGrindSupabase;
const staffStatus = document.getElementById('staffStatus');
let staffUser;
let staffBusy = false;
let staffAttendanceRefreshing = false;
let staffLoaderDelayComplete = false;
let staffLoaderStartupComplete = false;
let pendingStaffScan = null;
let staffProducts = [];
let staffProductGroups = [];
let staffSignaturePad;
let staffSaleBusy = false;
let staffSelectedRenewalMember = null;
let staffSelectedPlanChangeMember = null;
let staffSelectedAttendanceMember = null;
let staffAttendanceSearchRevision = 0;

function hideStaffLoaderWhenReady() {
    if (staffLoaderDelayComplete && staffLoaderStartupComplete) {
        document.getElementById('page-loader')?.classList.add('hidden-loader');
    }
}

function startStaffLoaderMinimumDuration() {
    window.setTimeout(() => {
        staffLoaderDelayComplete = true;
        hideStaffLoaderWhenReady();
    }, 2500);
}

if (document.readyState === 'complete') startStaffLoaderMinimumDuration();
else window.addEventListener('load', startStaffLoaderMinimumDuration, { once: true });

function setStaffView(view) {
    if (view === 'requests') loadStaffRequests();
    document.querySelectorAll('[data-staff-view]').forEach(button => {
        const active = button.dataset.staffView === view;
        button.classList.toggle('is-active', active);
        button.setAttribute('aria-current', active ? 'page' : 'false');
    });
    document.querySelectorAll('.staff-view').forEach(panel => {
        panel.hidden = panel.id !== `staff${view[0].toUpperCase()}${view.slice(1)}View`;
    });
    if (view === 'membership' && !staffSignaturePad && !document.getElementById('staffMembershipAddPane').hidden) {
        requestAnimationFrame(() => {
            if (!staffSignaturePad && !document.getElementById('staffMembershipAddPane').hidden) {
                staffSignaturePad = initDigitalSignature('staffSignatureCanvas', 'clearStaffSignature');
            }
        });
    }
}

function setStaffMembershipAction(action) {
    document.querySelectorAll('[data-staff-membership-action]').forEach(button => {
        const active = button.dataset.staffMembershipAction === action;
        button.classList.toggle('is-active', active);
        button.setAttribute('aria-current', active ? 'page' : 'false');
    });
    document.querySelectorAll('.staff-membership-pane').forEach(pane => {
        pane.hidden = pane.id !== ({ add: 'staffMembershipAddPane', renewal: 'staffRenewalPane', change: 'staffChangePlanPane' })[action];
    });
    if (action === 'add' && !staffSignaturePad) {
        requestAnimationFrame(() => {
            if (!staffSignaturePad && !document.getElementById('staffMembershipAddPane').hidden) {
                staffSignaturePad = initDigitalSignature('staffSignatureCanvas', 'clearStaffSignature');
            }
        });
    }
}

async function searchStaffMembers(query, resultsId, selectedId, onSelect, activeOnly, isCurrent) {
    const results = document.getElementById(resultsId);
    const selected = document.getElementById(selectedId);
    selected.hidden = true;
    selected.replaceChildren();
    onSelect(null);
    const normalized = query.trim();
    if (!normalized) { results.replaceChildren(); return; }
    if (normalized.length < 2 || normalized.length > 80) { results.textContent = 'Enter 2–80 characters to search.'; return; }
    results.textContent = 'Searching members...';
    const rpcName = activeOnly ? 'staff_search_active_members' : 'staff_search_members';
    const { data, error } = await staffClient.rpc(rpcName, { p_query: normalized });
    if (!isCurrent()) return;
    if (error) { results.textContent = error.message; return; }
    results.replaceChildren();
    if (!data?.length) { results.textContent = 'No members found for this search.'; return; }
    data.forEach(member => {
        const button = document.createElement('button'); button.type = 'button'; button.className = 'staff-member-result';
        const details = document.createElement('span');
        const name = document.createElement('strong'); name.textContent = member.full_name;
        const meta = document.createElement('small'); meta.textContent = `${member.plan || 'No plan'} · ${member.email || 'No Gmail'} · Expires ${member.expiry_date || 'not set'}`;
        details.append(name, meta);
        const status = document.createElement('span'); status.className = `staff-member-status ${String(member.status || '').toLowerCase()}`; status.textContent = member.status || 'Unknown';
        button.append(details, status);
        button.addEventListener('click', () => {
            onSelect(member);
            const selected = document.getElementById(selectedId); selected.replaceChildren(); selected.hidden = false;
            const title = document.createElement('strong'); title.textContent = member.full_name;
            const info = document.createElement('span'); info.textContent = `${member.plan || 'No plan'} · ${formatStaffPeso(member.plan_price)} · Expires ${member.expiry_date || 'not set'}`;
            selected.append(title, info);
            results.querySelectorAll('.staff-member-result').forEach(item => item.classList.toggle('is-selected', item === button));
        });
        results.append(button);
    });
}

function confirmStaffMembershipChange(title, details, confirmLabel) {
    const dialog = document.getElementById('staffMembershipConfirmation');
    document.getElementById('staffMembershipConfirmationTitle').textContent = title;
    document.getElementById('staffMembershipConfirmButton').textContent = confirmLabel;
    const summary = document.getElementById('staffMembershipConfirmationDetails');
    summary.replaceChildren();
    for (const [label, value] of details) {
        const term = document.createElement('dt');
        const description = document.createElement('dd');
        term.textContent = label;
        description.textContent = value;
        summary.append(term, description);
    }
    dialog.returnValue = '';
    dialog.showModal();
    return new Promise(resolve => {
        dialog.addEventListener('close', () => resolve(dialog.returnValue === 'confirm'), { once: true });
    });
}

async function submitStaffMembershipChange(eventType) {
    const isRenewal = eventType === 'renewal';
    const member = isRenewal ? staffSelectedRenewalMember : staffSelectedPlanChangeMember;
    const status = document.getElementById(isRenewal ? 'staffRenewalStatus' : 'staffChangeStatus');
    const select = document.getElementById(isRenewal ? 'staffRenewalPlan' : 'staffChangePlan');
    if (!member) { status.textContent = 'Search for and select a member first.'; return; }
    const [plan, priceText, daysText] = select.value.split('|');
    const { startDate, expiryDate } = staffMembershipDates(Number(daysText));
    const confirmed = await confirmStaffMembershipChange(
        isRenewal ? 'Renew membership' : 'Change membership plan',
        [
            ['Member', member.full_name],
            ['Current plan', member.plan || 'No plan'],
            ['Current expiry', member.expiry_date || 'Not set'],
            ['New plan', plan],
            ['Payment', formatStaffPeso(Number(priceText))],
            ['Starts', startDate],
            ['New expiry', expiryDate],
        ],
        isRenewal ? 'Confirm renewal' : 'Confirm plan change'
    );
    if (!confirmed) return;
    const receipt = `IG-${isRenewal ? 'SR' : 'SC'}-${crypto.randomUUID().replaceAll('-', '').slice(0, 16).toUpperCase()}`;
    status.textContent = isRenewal ? 'Recording renewal payment...' : 'Saving membership plan change...';
    const button = document.getElementById(isRenewal ? 'staffRenewMembership' : 'staffSavePlanChange'); button.disabled = true;
    try {
        const { data, error } = await staffClient.rpc('admin_record_membership_change', {
            p_member_id: member.id,
            p_event_type: eventType,
            p_new_plan: plan,
            p_new_price: Number(priceText),
            p_new_start_date: startDate,
            p_new_expiry_date: expiryDate,
            p_customer_name: member.full_name,
            p_mobile: member.mobile,
            p_receipt_number: receipt,
        });
        if (error) throw error;
        status.textContent = isRenewal
            ? `${member.full_name}'s membership renewed through ${data.expiry_date}.`
            : `${member.full_name}'s plan changed to ${plan}.`;
        if (isRenewal) staffSelectedRenewalMember = null; else staffSelectedPlanChangeMember = null;
        document.getElementById(isRenewal ? 'staffRenewalSelected' : 'staffChangeSelected').hidden = true;
        document.getElementById(isRenewal ? 'staffRenewalResults' : 'staffChangeResults').replaceChildren();
        document.getElementById(isRenewal ? 'staffRenewalSearch' : 'staffChangeSearch').value = '';
    } catch (error) { status.textContent = error.message || 'Could not save the membership transaction.'; }
    finally { button.disabled = false; }
}

function staffSaleUnits(product) {
    const unit = product.unit || 'item';
    if (unit === 'gram') return [['gram', 'g'], ['kilogram', 'kg'], ['ounce', 'oz'], ['pound', 'lb']];
    if (unit === 'milliliter') return [['milliliter', 'ml'], ['liter', 'L'], ['fluid_ounce', 'fl oz']];
    if (unit === 'piece') return [['piece', 'pcs']];
    if (unit === 'box') return [['box', 'boxes']];
    return [['item', 'item']];
}

function formatStaffPeso(value) {
    return new Intl.NumberFormat('en-PH', { style: 'currency', currency: 'PHP' }).format(Number(value || 0));
}

function staffProductAvailable(product) { return Number(product.stock || 0) > 0 && !productIsExpired(product); }

function staffSupplementForm(product) {
    if (['powder', 'capsule', 'tablet', 'drinkable', 'other'].includes(product.supplement_form)) return product.supplement_form;
    if (product.unit === 'gram') return 'powder';
    if (product.unit === 'milliliter') return 'drinkable';
    return 'other';
}

function groupStaffProducts(products) {
    const groups = new Map();
    products.forEach(product => {
        const isMerch = product.category === 'merchandise';
        const key = isMerch ? `merch:${product.name.trim().toLowerCase()}` : `supplement:${product.id}`;
        if (!groups.has(key)) groups.set(key, { key, name: product.name, category: product.category, variants: [] });
        groups.get(key).variants.push(product);
    });
    const preferredSizes = ['XS', 'Small', 'Medium', 'Large', 'XL', 'XXL', 'XXXL', 'One Size'];
    return [...groups.values()].map(group => {
        group.variants.sort((a, b) => {
            const left = preferredSizes.indexOf(a.size || 'One Size');
            const right = preferredSizes.indexOf(b.size || 'One Size');
            if (left >= 0 || right >= 0) return (left < 0 ? 99 : left) - (right < 0 ? 99 : right);
            return String(a.size || '').localeCompare(String(b.size || ''));
        });
        return group;
    }).sort((a, b) => a.category.localeCompare(b.category) || a.name.localeCompare(b.name));
}

function renderStaffProductCatalog() {
    const target = document.getElementById('staffProductCatalog');
    target.replaceChildren();
    const query = (document.getElementById('staffInventorySearch')?.value || '').trim().toLowerCase();
    const availableOnly = Boolean(document.getElementById('staffAvailableOnly')?.checked);
    const selectedCategory = document.getElementById('staffInventoryCategory').value;
    const visibleGroups = staffProductGroups.map(group => ({
        ...group,
        variants: group.variants.filter(product => {
            if (selectedCategory !== 'all' && group.category !== selectedCategory) return false;
            if (availableOnly && !staffProductAvailable(product)) return false;
            if (!query) return true;
            return [group.name, group.category, product.size, product.supplement_type, product.supplement_form]
                .some(value => String(value || '').toLowerCase().includes(query));
        })
    })).filter(group => group.variants.length);
    const visibleProducts = visibleGroups.reduce((total, group) => total + group.variants.length, 0);
    const visibleAvailable = visibleGroups.reduce((total, group) => total + group.variants.filter(staffProductAvailable).length, 0);
    document.getElementById('staffInventoryResultCount').textContent =
        `Showing ${visibleProducts} of ${staffProducts.length} product variants · ${visibleAvailable} in stock`;
    if (!visibleGroups.length) {
        const empty = document.createElement('p');
        empty.className = 'staff-empty-catalog';
        empty.textContent = query || availableOnly || selectedCategory !== 'all'
            ? 'No products match these filters. Try another category or clear a filter.'
            : 'No active products are listed.';
        target.append(empty);
        return;
    }
    for (const [category, heading] of [['supplement', 'Supplements'], ['merchandise', 'Merchandise']]) {
        const items = visibleGroups.filter(group => group.category === category);
        if (!items.length) continue;
        const section = document.createElement('section'); section.className = 'staff-catalog-section';
        const title = document.createElement('div'); title.className = 'staff-catalog-section-title';
        const label = document.createElement('h4'); label.textContent = heading;
        const itemCount = items.reduce((total, group) => total + group.variants.length, 0);
        const count = document.createElement('span'); count.textContent = `${itemCount} ${itemCount === 1 ? 'variant' : 'variants'}`;
        title.append(label, count); section.append(title);
        const forms = category === 'supplement'
            ? [['powder', 'Powders'], ['capsule', 'Capsules'], ['tablet', 'Tablets'], ['drinkable', 'Liquids / drinks'], ['other', 'Other supplements']]
            : [...new Set(items.flatMap(group => group.variants.map(product => product.size || 'One size')))]
                .sort((a, b) => {
                    const preferred = ['XS', 'Small', 'Medium', 'Large', 'XL', 'XXL', 'XXXL', 'One size'];
                    const left = preferred.findIndex(size => size.toLowerCase() === a.toLowerCase());
                    const right = preferred.findIndex(size => size.toLowerCase() === b.toLowerCase());
                    if (left >= 0 || right >= 0) return (left < 0 ? 99 : left) - (right < 0 ? 99 : right);
                    return a.localeCompare(b);
                }).map(size => [size, size]);
        for (const [form, formLabel] of forms) {
        const formItems = category === 'supplement'
            ? items.filter(group => staffSupplementForm(group.variants[0]) === form)
            : items.map(group => ({ ...group, variants: group.variants.filter(product => (product.size || 'One size') === form) })).filter(group => group.variants.length);
        if (!formItems.length && items.length) continue;
        if (!formItems.length && form !== forms[0][0]) continue;
        if (formItems.length) {
            const subheading = document.createElement('h5'); subheading.className = 'staff-catalog-form-title';
            const variantCount = category === 'merchandise' ? formItems.reduce((total, group) => total + group.variants.length, 0) : formItems.length;
            subheading.textContent = `${formLabel} (${variantCount})`; section.append(subheading);
        }
        const list = document.createElement('div'); list.className = 'staff-inventory-list';
        if (!items.length) {
            const empty = document.createElement('p'); empty.className = 'staff-empty-catalog'; empty.textContent = `No ${heading.toLowerCase()} are listed.`; list.append(empty);
        }
        formItems.forEach(group => group.variants.forEach(product => {
            const available = staffProductAvailable(product);
            const row = document.createElement('article'); row.className = `staff-inventory-row ${available ? 'is-available' : 'is-unavailable'}`;
            const imageSource = catalogProductPhoto(product);
            const photoWrap = document.createElement('span'); photoWrap.className = 'staff-inventory-photo';
            if (imageSource) { const photo = document.createElement('img'); photo.src = imageSource; photo.alt = ''; photo.loading = 'lazy'; photoWrap.append(photo); }
            else photoWrap.innerHTML = category === 'supplement' ? '<i class="fas fa-capsules" aria-hidden="true"></i>' : '<i class="fas fa-shirt" aria-hidden="true"></i>';
            const identity = document.createElement('div'); identity.className = 'staff-inventory-identity';
            const name = document.createElement('strong'); name.textContent = group.name;
            const details = document.createElement('span'); details.textContent = category === 'merchandise' ? '' : formLabel;
            identity.append(name, details);
            const stockBlock = document.createElement('div'); stockBlock.className = 'staff-inventory-stock';
            const stock = document.createElement('strong'); stock.textContent = `${Number(product.stock ?? 0).toLocaleString('en-PH')} ${product.stock_unit || product.unit}`;
            const badge = document.createElement('span'); badge.className = `staff-stock-badge ${available ? 'available' : 'unavailable'}`; badge.textContent = productIsExpired(product) ? 'Expired' : available ? 'In stock' : 'Out of stock';
            stockBlock.append(stock, badge);
            const quote = productPriceQuote(productCheckoutPrice(product), product.unit);
            const price = document.createElement('div'); price.className = 'staff-inventory-price';
            const priceLabel = document.createElement('span'); priceLabel.textContent = activeProductDiscount(product) ? 'Promo price' : 'Price';
            const priceAmount = document.createElement('strong'); priceAmount.textContent = `${formatStaffPeso(quote.amount)} / ${quote.quantity} ${quote.unit}`;
            price.append(priceLabel, priceAmount);
            row.append(photoWrap, identity, stockBlock, price); list.append(row);
        }));
        section.append(list);
        }
        target.append(section);
    }
}

function updateStaffSaleSummary() {
    const product = getSelectedStaffSaleProduct();
    const quantity = Number(document.getElementById('staffSaleQuantity').value) || 0;
    const unit = document.getElementById('staffSaleUnit').value;
    const factors = { gram: 1, kilogram: 1000, ounce: 28.349523125, pound: 453.59237, milliliter: 1, liter: 1000, fluid_ounce: 29.5735295625, item: 1, piece: 1, box: 1 };
    const total = product ? productCheckoutPrice(product) * quantity * (factors[unit] || 1) : 0;
    document.getElementById('staffSaleTotal').textContent = formatStaffPeso(total);
    const info = document.getElementById('staffSaleStockInfo');
    if (info) info.textContent = product
        ? `Available: ${product.stock} ${product.stock_unit || product.unit} · Selling: ${quantity} ${unit}` : '';
}

async function loadStaffProducts() {
    const select = document.getElementById('staffSaleProduct');
    const { data, error } = await staffClient.from('products')
        .select('product_id,name,category,selling_price,stock_quantity,is_active,image_path,supplement_form,supplement_type,expiry_date,promo_price,promo_starts_at,promo_ends_at')
        .eq('is_active', true).order('name');
    if (error) throw error;
    staffProducts = (data || []).map(row => {
        const unit = row.category === 'supplement' ? (row.supplement_form === 'drinkable' ? 'milliliter'
            : row.supplement_form === 'capsule' || row.supplement_form === 'tablet' ? 'piece' : 'gram') : 'item';
        return { ...row, ...mapProductOffer(row), id: row.product_id, unit, stock_unit: unit,
            stock: Number(row.stock_quantity), price: Number(row.selling_price) };
    });
    staffProductGroups = groupStaffProducts(staffProducts);
    renderStaffProductCatalog();
    select.replaceChildren(new Option(staffProductGroups.length ? 'Select a product' : 'No active products available', ''));
    staffProductGroups.forEach(group => {
        const available = group.variants.some(staffProductAvailable);
        const totalStock = group.variants.filter(staffProductAvailable).reduce((total, product) => total + Number(product.stock), 0);
        const stockUnit = group.variants[0]?.stock_unit || group.variants[0]?.unit || 'units';
        const stockLabel = available ? `${totalStock} ${stockUnit} in stock` : 'Unavailable';
        const expiryDate = group.category === 'supplement' ? group.variants[0].expiryDate : null;
        const option = new Option(`${group.category === 'supplement' ? 'Supplement' : 'Merchandise'} - ${group.name} - ${stockLabel}${expiryDate ? ` - Expires ${expiryDate}` : ''}`, group.key);
        option.disabled = !available;
        select.add(option);
    });
    updateStaffSaleUnits();
}

function getSelectedStaffSaleProduct() {
    const group = staffProductGroups.find(item => item.key === document.getElementById('staffSaleProduct').value);
    if (!group) return null;
    if (group.category === 'merchandise') {
        const selectedId = document.getElementById('staffSaleSize').value;
        return group.variants.find(product => product.id === selectedId) || null;
    }
    return group.variants[0] || null;
}

function updateStaffSaleUnits() {
    const group = staffProductGroups.find(item => item.key === document.getElementById('staffSaleProduct').value);
    const sizeGroup = document.getElementById('staffSaleSizeGroup');
    const sizeSelect = document.getElementById('staffSaleSize');
    sizeSelect.replaceChildren();
    sizeGroup.hidden = !group || group.category !== 'merchandise';
    if (group?.category === 'merchandise') {
        group.variants.forEach(product => {
            const available = staffProductAvailable(product);
            const label = `${product.size || 'One size'} - ${formatStaffPeso(productCheckoutPrice(product))}${product.expiryDate ? ` - Expires ${product.expiryDate}` : ''}${available ? ` - ${product.stock} in stock` : ' - Unavailable'}`;
            const option = new Option(label, product.id); option.disabled = !available; sizeSelect.add(option);
        });
        const firstAvailable = [...sizeSelect.options].find(option => !option.disabled);
        if (firstAvailable) sizeSelect.value = firstAvailable.value;
    }
    const product = group?.category === 'merchandise'
        ? group.variants.find(item => item.id === sizeSelect.value)
        : group?.variants[0];
    const unitSelect = document.getElementById('staffSaleUnit');
    unitSelect.replaceChildren();
    (product ? staffSaleUnits(product) : []).forEach(([value, label]) => unitSelect.add(new Option(label, value)));
    updateStaffSaleSummary();
}

async function refreshStaffProductSales() {
    const { data, error } = await staffClient.rpc('staff_list_own_product_sales');
    if (error) throw error;
    const target = document.getElementById('staffSalesHistory');
    target.replaceChildren();
    if (!data?.length) { const empty = document.createElement('p'); empty.className = 'staff-help'; empty.textContent = 'No product sales recorded yet.'; target.append(empty); return; }
    data.forEach(sale => {
        const card = document.createElement('article'); card.className = 'staff-sale-record';
        const heading = document.createElement('div'); heading.className = 'staff-sale-record-heading';
        const name = document.createElement('strong'); name.textContent = sale.customer_name;
        const total = document.createElement('strong'); total.textContent = formatStaffPeso(sale.total);
        heading.append(name, total);
        const detail = document.createElement('p'); detail.textContent = (sale.items || []).map(item => `${item.item_name} · ${item.quantity} ${item.unit}`).join(', ');
        const meta = document.createElement('small'); meta.textContent = `${sale.receipt_number} · ${new Date(sale.sold_at).toLocaleString('en-PH', { timeZone: 'Asia/Manila' })}`;
        card.append(heading, detail, meta); target.append(card);
    });
}

async function submitStaffProductSale(event) {
    event.preventDefault();
    if (staffSaleBusy) return;
    const status = document.getElementById('staffSalesStatus');
    const product = getSelectedStaffSaleProduct();
    if (!product || !staffProductAvailable(product)) { status.textContent = 'Choose an available product and size.'; return; }
    const quantity = Number(document.getElementById('staffSaleQuantity').value);
    staffSaleBusy = true;
    const button = document.getElementById('staffCompleteSale'); button.disabled = true;
    status.textContent = 'Recording sale…';
    try {
        const receipt = `IG-ST-${crypto.randomUUID().replaceAll('-', '').slice(0, 16).toUpperCase()}`;
        const { data, error } = await staffClient.rpc('record_walk_in_sale', {
            p_receipt_number: receipt,
            p_customer_name: document.getElementById('staffSaleCustomer').value.trim(),
            p_product_id: product.id,
            p_quantity: quantity,
            p_quantity_unit: document.getElementById('staffSaleUnit').value,
        });
        if (error) throw error;
        status.textContent = `Sale completed · ${data.receipt_number} · ${formatStaffPeso(data.total)}`;
        document.getElementById('staffSaleForm').reset();
        document.getElementById('staffSaleQuantity').value = '1';
        await Promise.all([loadStaffProducts(), refreshStaffProductSales()]);
    } catch (error) { status.textContent = error.message || 'Could not complete the sale.'; }
    finally { staffSaleBusy = false; button.disabled = false; }
}

function localDateString(date) {
    const parts = new Intl.DateTimeFormat('en', { timeZone: 'Asia/Manila', year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(date);
    return ['year', 'month', 'day'].map(type => parts.find(part => part.type === type).value).join('-');
}
function staffMembershipDates(days, now = new Date()) {
    const startDate = localDateString(now);
    const [year, month, day] = startDate.split('-').map(Number);
    const expiryDate = new Date(Date.UTC(year, month - 1, day + days)).toISOString().slice(0, 10);
    return { startDate, expiryDate };
}
function validPersonName(value) {
    const name = String(value || '').trim();
    return name.length > 0 && name.length <= 150 && /\p{L}/u.test(name) && !/[\p{N}\p{Cc}\p{Cf}]/u.test(name);
}
function composeWalkinMemberName(firstName, middleInitial, lastName) {
    const first = String(firstName || '').trim().replace(/\s+/g, ' ');
    const middle = String(middleInitial || '').trim();
    const last = String(lastName || '').trim().replace(/\s+/g, ' ');
    if (!validPersonName(first) || !validPersonName(last)) {
        throw new Error('Enter the member’s first and last names using letters only; numbers are not allowed.');
    }
    if (first.length > 70 || last.length > 70) {
        throw new Error('First and last names must each be 70 characters or fewer.');
    }
    if (middle && !/^\p{L}\.?$/u.test(middle)) {
        throw new Error('Enter one letter for the middle initial, optionally followed by a period.');
    }
    const fullName = [first, middle ? `${middle.replace('.', '').toUpperCase()}.` : '', last].filter(Boolean).join(' ');
    if (fullName.length > 150) throw new Error('The combined name must be 150 characters or fewer.');
    return fullName;
}

async function submitStaffWalkin(event) {
    event.preventDefault();
    const status = document.getElementById('staffWalkinStatus');
    const button = document.getElementById('createWalkinMember');
    if (!staffSignaturePad || staffSignaturePad.isEmpty()) { status.textContent = 'The member signature is required.'; return; }
    const [plan, priceText, daysText] = document.getElementById('walkinPlan').value.split('|');
    const price = Number(priceText); const days = Number(daysText);
    const { startDate, expiryDate } = staffMembershipDates(days);
    const birthDate = document.getElementById('walkinBirthDate').value;
    const [year, month, day] = startDate.split('-').map(Number);
    const [birthYear, birthMonth, birthDay] = birthDate.split('-').map(Number);
    let age = year - birthYear;
    if (month < birthMonth || (month === birthMonth && day < birthDay)) age--;
    const body = {
        fullName: '',
        email: document.getElementById('walkinEmail').value.trim(),
        password: document.getElementById('walkinPassword').value,
        mobile: `0${document.getElementById('walkinMobile').value}`,
        dateOfBirth: birthDate, age, sex: document.getElementById('walkinSex').value,
        emergencyName: document.getElementById('walkinEmergencyName').value.trim(),
        emergencyRelationship: document.getElementById('walkinEmergencyRelationship').value.trim(),
        emergencyContact: `0${document.getElementById('walkinEmergencyPhone').value}`,
        plan, planPrice: price, startDate, expiryDate,
        signatureData: staffSignaturePad.toDataURL(), fitnessGoals: [], healthConditions: [],
        staffWalkinRegistration: true,
    };
    button.disabled = true; status.textContent = 'Creating member account and recording payment…';
    try {
        body.fullName = composeWalkinMemberName(
            document.getElementById('walkinFirstName').value,
            document.getElementById('walkinMiddleInitial').value,
            document.getElementById('walkinLastName').value
        );
        if (!validPersonName(body.fullName) || !validPersonName(body.emergencyName)) {
            throw new Error('Names must contain letters and cannot contain numbers. Check the member and emergency contact names.');
        }
        if (!newPasswordValid(body.password, 8)) throw new Error(newPasswordMessage(8));
        if (body.password !== document.getElementById('walkinConfirmPassword').value) throw new Error('Passwords do not match.');
        const { data, error } = await staffClient.functions.invoke('admin-create-member', { body });
        if (error) {
            const detail = error.context?.json ? await error.context.json().catch(() => null) : null;
            throw new Error(detail?.error || error.message);
        }
        status.textContent = `Member registered and paid · ${data.full_name} · receipt ${data.receipt_number}`;
        document.getElementById('staffWalkinForm').reset();
        staffSignaturePad.clear();
    } catch (error) { status.textContent = error.message || 'Could not register the walk-in member.'; }
    finally { button.disabled = false; }
}
async function refreshStaffAttendance() {
    if (staffAttendanceRefreshing || !staffUser) return;
    staffAttendanceRefreshing = true;
    try {
        const { data, error } = await staffClient.rpc('staff_list_attendance');
        if (error) throw error;
        const rows = document.getElementById('staffAttendanceRows');
        rows.replaceChildren();
        if (!data?.length) {
            const row = rows.insertRow();
            const cell = row.insertCell();
            cell.colSpan = 3;
            cell.textContent = 'No attendance records yet.';
        }
        for (const visit of data || []) {
            const row = document.createElement('tr');
            const incomplete = attendanceVisitIncomplete(visit.time_in, visit.time_out);
            for (const [index, value] of [visit.member_name, visit.time_in, visit.time_out].entries()) {
                const cell = document.createElement('td');
                cell.textContent = index === 0 ? value || 'Unknown member' : value
                    ? new Date(value).toLocaleString('en-PH', { timeZone: 'Asia/Manila', month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit' })
                    : index === 2 ? (incomplete ? 'Incomplete' : 'Still checked in') : '—';
                if (index === 2 && !value) cell.classList.add(incomplete ? 'staff-visit-incomplete' : 'staff-visit-open');
                row.append(cell);
            }
            rows.append(row);
        }
    } finally {
        staffAttendanceRefreshing = false;
    }
}
async function recordStaffAttendance(value) {
    if (staffBusy || !staffUser) return false;
    staffBusy = true;
    try {
        const identifier = value.trim();
        if (pendingStaffScan && pendingStaffScan.identifier !== identifier) throw new Error('Retry the previous member scan first to confirm its result.');
        pendingStaffScan ||= { identifier, requestId: crypto.randomUUID() };
        const { data, error } = await staffClient.rpc('record_attendance_scan', {
            p_identifier: identifier, p_request_id: pendingStaffScan.requestId
        });
        if (error) { if (error.code) pendingStaffScan = null; throw error; }
        pendingStaffScan = null;
        staffStatus.classList.remove('error');
        staffStatus.classList.add('staff-scan-result');
        const scanTime = new Date().toLocaleTimeString('en-PH', { timeZone: 'Asia/Manila', hour: 'numeric', minute: '2-digit' });
        staffStatus.textContent = data.member_name + (data.action === 'duplicate' ? ' — Already scanned just now' : data.action === 'check_out' ? ' — Checked out' : ' — Checked in') + ` · ${scanTime}`;
        document.getElementById('staffIdentifier').value = '';
        staffSelectedAttendanceMember = null;
        document.getElementById('staffAttendanceSubmit').textContent = 'Find member';
        await refreshStaffAttendance().catch(error => console.warn('Attendance was recorded, but history did not refresh:', error));
        return true;
    } catch (error) { staffStatus.classList.remove('staff-scan-result'); staffStatus.classList.add('error'); staffStatus.textContent = error.message; return false; }
    finally { staffBusy = false; }
}
function clearStaffAttendanceSelection() {
    staffSelectedAttendanceMember = null;
    staffAttendanceSearchRevision++;
    document.getElementById('staffAttendanceResults').replaceChildren();
    document.getElementById('staffAttendanceSubmit').textContent = 'Find member';
}

async function submitStaffAttendanceLookup(event) {
    event.preventDefault();
    if (staffBusy) return;
    const value = document.getElementById('staffIdentifier').value.trim();
    const results = document.getElementById('staffAttendanceResults');
    if (value.length < 2 || value.length > 80) { results.textContent = 'Enter 2–80 characters to search.'; return; }
    const revision = ++staffAttendanceSearchRevision;
    results.textContent = 'Searching members…';
    try {
        const { data, error } = await staffClient.rpc('staff_search_members', { p_query: value });
        if (revision !== staffAttendanceSearchRevision) return;
        if (error) throw error;
        results.replaceChildren();
        if (!data?.length) { results.textContent = 'No matching members.'; return; }
        for (const member of data) {
            const button = document.createElement('button');
            button.type = 'button'; button.className = 'staff-member-result';
            const details = document.createElement('span');
            details.className = 'staff-member-result-copy';
            details.textContent = `${member.full_name} · ${member.email || 'No email'} · ${member.plan || 'No plan'} · ${member.status || 'Unknown'}`;
            const action = document.createElement('span');
            action.className = 'staff-member-result-action';
            action.textContent = 'Record attendance';
            button.append(details, action);
            button.addEventListener('click', async () => {
                if (staffBusy) return;
                button.disabled = true;
                action.textContent = 'Recording…';
                const recorded = await recordStaffAttendance(member.id);
                if (recorded) results.replaceChildren();
                else {
                    button.disabled = false;
                    action.textContent = pendingStaffScan?.identifier === member.id ? 'Retry attendance' : 'Record attendance';
                }
            });
            results.append(button);
        }
    } catch (error) { if (revision === staffAttendanceSearchRevision) results.textContent = error.message || 'Could not search members.'; }
}
const staffIdentifier = document.getElementById('staffIdentifier');
const staffScanForm = document.getElementById('staffScanForm');
let staffAttendanceLookupTimer;
staffIdentifier.addEventListener('input', () => {
    clearTimeout(staffAttendanceLookupTimer);
    clearStaffAttendanceSelection();
    const length = staffIdentifier.value.trim().length;
    if (length >= 2 && length <= 80) {
        staffAttendanceLookupTimer = setTimeout(() => staffScanForm.requestSubmit(), 250);
    }
});
staffScanForm.addEventListener('submit', event => {
    clearTimeout(staffAttendanceLookupTimer);
    submitStaffAttendanceLookup(event);
});
document.getElementById('refreshStaffAttendance').onclick = () => refreshStaffAttendance().catch(error => { staffStatus.textContent = error.message; });
document.getElementById('staffLogout').onclick = async () => {
    try {
        const { error } = await staffClient.rpc('admin_log_session_event', { p_event: 'sign_out_requested' });
        if (error) console.error('Could not record staff sign-out:', error);
    } catch (error) { console.error('Could not record staff sign-out:', error); }
    window.stopAccountSessionMonitor?.(staffClient);
    await staffClient.auth.signOut({ scope: 'local' });
    localStorage.removeItem('irongrind_session'); sessionStorage.removeItem('irongrind_session');
    location.replace('index.html?role=admin');
};
document.querySelectorAll('[data-staff-view]').forEach(button => button.addEventListener('click', () => setStaffView(button.dataset.staffView)));
document.querySelectorAll('[data-staff-membership-action]').forEach(button => button.addEventListener('click', () => setStaffMembershipAction(button.dataset.staffMembershipAction)));
function bindStaffMembershipSearch(prefix, onSelect, activeOnly = false) {
    const input = document.getElementById(`${prefix}Search`);
    const resultsId = `${prefix}Results`;
    const selectedId = `${prefix}Selected`;
    let timer;
    let revision = 0;
    function runSearch(query) {
        const current = ++revision;
        const isCurrent = () => current === revision;
        searchStaffMembers(query, resultsId, selectedId, onSelect, activeOnly, isCurrent).catch(error => {
            if (isCurrent()) document.getElementById(resultsId).textContent = error.message || 'Could not search members.';
        });
    }
    function searchNow() {
        clearTimeout(timer);
        runSearch(input.value);
    }
    input.addEventListener('input', () => {
        clearTimeout(timer);
        runSearch('');
        if (input.value.trim().length >= 2) timer = setTimeout(searchNow, 250);
    });
    input.addEventListener('keydown', event => {
        if (event.key !== 'Enter') return;
        event.preventDefault();
        searchNow();
    });
    document.getElementById(`${prefix}SearchButton`).addEventListener('click', searchNow);
}
bindStaffMembershipSearch('staffRenewal', member => { staffSelectedRenewalMember = member; });
bindStaffMembershipSearch('staffChange', member => { staffSelectedPlanChangeMember = member; }, true);
document.getElementById('staffRenewMembership').addEventListener('click', () => submitStaffMembershipChange('renewal'));
document.getElementById('staffSavePlanChange').addEventListener('click', () => submitStaffMembershipChange('plan_change'));
function filterStaffRequests() {
    const filterBar = document.querySelector('#staffRequestsView .staff-request-filters');
    const filterBarTop = filterBar?.getBoundingClientRect().top;
    const query = (document.getElementById('staffRequestSearch')?.value || '').trim().toLowerCase();
    const type = document.getElementById('staffRequestType')?.value || 'all';
    const cards = document.querySelectorAll('#staffRequestList .staff-request-card');
    let visible = 0;
    cards.forEach(card => {
        card.hidden = !card.dataset.searchText.includes(query) || (type !== 'all' && card.dataset.requestType !== type);
        if (!card.hidden) visible++;
    });
    document.getElementById('staffRequestsStatus').textContent = visible ? `${visible} pending request(s).` : 'No matching pending requests.';
    if (filterBar && Number.isFinite(filterBarTop)) {
        requestAnimationFrame(() => {
            const shift = filterBar.getBoundingClientRect().top - filterBarTop;
            if (Math.abs(shift) > 1) window.scrollBy({ top: shift, behavior: 'instant' });
        });
    }
}

function setStaffRequestType(type) {
    const select = document.getElementById('staffRequestType');
    if (!select || !['all', 'registration', 'renewal', 'plan_change'].includes(type)) return;
    select.value = type;
    document.querySelectorAll('.staff-request-type-buttons [data-request-type]').forEach(button => {
        const active = button.dataset.requestType === type;
        button.classList.toggle('is-active', active);
        button.setAttribute('aria-pressed', String(active));
    });
    filterStaffRequests();
}

function openStaffRequestForm(request) {
    const dialog = document.getElementById('staffRequestFormDialog');
    const content = document.getElementById('staffRequestFormContent');
    if (!dialog || !content) return;
    document.getElementById('staffRequestFormTitle').textContent = request.full_name || 'Request details';
    content.replaceChildren();

    const displayValue = value => {
        if (Array.isArray(value)) return value.length ? value.join(', ') : 'Not provided';
        if (value && typeof value === 'object') return Object.values(value).filter(Boolean).join(' · ') || 'Not provided';
        if (value === null || value === undefined || String(value).trim() === '') return 'Not provided';
        return String(value);
    };
    const addSection = (title, fields) => {
        const section = document.createElement('section'); section.className = 'staff-request-form-section';
        const heading = document.createElement('h3'); heading.textContent = title;
        const list = document.createElement('dl');
        fields.forEach(([label, value]) => {
            const row = document.createElement('div'); row.className = 'staff-request-detail-row';
            const term = document.createElement('dt'); term.textContent = label;
            const description = document.createElement('dd'); description.textContent = displayValue(value);
            row.append(term, description); list.append(row);
        });
        section.append(heading, list); content.append(section);
    };
    const requestLabel = request.application_type === 'renewal' ? 'Renewal' : request.application_type === 'plan_change' ? 'Plan change' : 'Registration';
    const emergency = request.emergency_contact_data && typeof request.emergency_contact_data === 'object' ? request.emergency_contact_data : {};
    const height = request.height ? `${request.height} ${request.height_unit || ''}`.trim() : '';
    const submitted = request.submitted_at ? new Date(request.submitted_at).toLocaleString('en-PH', { timeZone: 'Asia/Manila' }) : '';

    addSection('Membership request', [
        ['Request type', requestLabel], ['Membership plan', request.plan], ['Amount', formatStaffPeso(request.plan_price)],
        ['Submitted', submitted], ['Requested start date', request.start_date], ['Requested end date', request.end_date]
    ]);
    addSection('Member information', [
        ['Full name', request.full_name], ['Email', request.email], ['Mobile number', request.mobile],
        ['Date of birth', request.date_of_birth], ['Age', request.age], ['Sex', request.sex],
        ['Height', height], ['Weight (kg)', request.weight_kg]
    ]);
    addSection('Emergency contact', [
        ['Name', emergency.name], ['Relationship', emergency.relationship], ['Contact number', emergency.contact || emergency.mobile]
    ]);
    addSection('Fitness and health', [
        ['Fitness goals', request.fitness_goals], ['Health conditions', request.health_conditions],
        ['Other medical details', request.other_medical_conditions]
    ]);

    if (typeof request.signature_path === 'string' && request.signature_path.startsWith('data:image/')) {
        const section = document.createElement('section'); section.className = 'staff-request-form-section';
        const heading = document.createElement('h3'); heading.textContent = 'Member signature';
        const image = document.createElement('img'); image.className = 'staff-request-signature'; image.src = request.signature_path; image.alt = `Signature of ${request.full_name || 'member'}`;
        section.append(heading, image); content.append(section);
    }
    dialog.showModal();
}

async function loadStaffRequests() {
    const list = document.getElementById('staffRequestList');
    const status = document.getElementById('staffRequestsStatus');
    status.textContent = 'Loading requests...';
    try {
        const { data, error } = await staffClient.rpc('staff_pending_membership_requests');
        if (error) throw error;
        list.replaceChildren();
        const newestFirst = [...(data || [])].sort((a, b) => {
            const submittedAt = value => {
                const parsed = Date.parse(value || '');
                return Number.isFinite(parsed) ? parsed : 0;
            };
            return submittedAt(b.submitted_at) - submittedAt(a.submitted_at);
        });
        for (const request of newestFirst) {
            const card = document.createElement('article'); card.className = `staff-request-card staff-request-card--${request.application_type}`;
            card.dataset.searchText = `${request.full_name} ${request.plan}`.toLowerCase();
            card.dataset.requestType = request.application_type;
            const requestLabel = request.application_type === 'plan_change' ? 'Plan change' : request.application_type === 'renewal' ? 'Renewal' : 'Registration';
            const heading = document.createElement('div'); heading.className = 'staff-request-card-heading';
            const name = document.createElement('h3'); name.textContent = request.full_name;
            const typeBadge = document.createElement('span'); typeBadge.className = 'staff-request-kind'; typeBadge.textContent = requestLabel;
            heading.append(name, typeBadge);
            const details = document.createElement('p'); details.className = 'staff-request-plan';
            details.textContent = `${requestLabel} · ${request.plan} · ${formatStaffPeso(request.plan_price)}`;
            const date = document.createElement('small'); date.className = 'staff-request-date';
            const dateIcon = document.createElement('i'); dateIcon.className = 'fas fa-clock'; dateIcon.setAttribute('aria-hidden', 'true');
            const dateText = document.createElement('span'); dateText.textContent = `Submitted ${new Date(request.submitted_at).toLocaleString('en-PH', { timeZone: 'Asia/Manila' })}`;
            date.append(dateIcon, dateText);
            const actions = document.createElement('div'); actions.className = 'staff-form-actions';
            const viewButton = document.createElement('button'); viewButton.type = 'button';
            viewButton.className = 'staff-request-view-button'; viewButton.innerHTML = '<i class="fas fa-eye" aria-hidden="true"></i> View form';
            viewButton.addEventListener('click', () => openStaffRequestForm(request));
            actions.append(viewButton);
            for (const [decision, label] of [['approved', 'Approve'], ['rejected', 'Reject']]) {
                const button = document.createElement('button'); button.type = 'button';
                button.className = decision === 'approved' ? 'btn-primary' : 'btn-logout'; button.textContent = label;
                button.addEventListener('click', async () => {
                    const prompt = decision === 'approved'
                        ? `Approve ${request.full_name}'s ${request.application_type} for ${formatStaffPeso(request.plan_price)}? Confirm their in-person payment has been received.`
                        : `Reject ${request.full_name}'s ${request.application_type} request?`;
                    if (!window.confirm(prompt)) return;
                    actions.querySelectorAll('button').forEach(b => { b.disabled = true; });
                    try {
                        const { error } = await staffClient.rpc('review_membership_request', { p_application_id: request.id, p_decision: decision });
                        if (error) throw error;
                        await loadStaffRequests();
                        status.textContent = `Request ${decision}.`;
                    } catch (error) {
                        status.textContent = error.message || 'Could not review the request.';
                        actions.querySelectorAll('button').forEach(b => { b.disabled = false; });
                    }
                });
                actions.append(button);
            }
            card.append(heading, details, date, actions);
            list.append(card);
        }
        filterStaffRequests();
    } catch (error) { status.textContent = `Could not load requests: ${error.message}`; }
}
document.getElementById('refreshStaffRequests').addEventListener('click', loadStaffRequests);

document.getElementById('staffSaleProduct').addEventListener('change', updateStaffSaleUnits);
document.getElementById('staffInventorySearch').addEventListener('input', renderStaffProductCatalog);
document.getElementById('staffAvailableOnly').addEventListener('change', renderStaffProductCatalog);
document.getElementById('staffInventoryCategory').addEventListener('change', renderStaffProductCatalog);
document.getElementById('staffSaleSize').addEventListener('change', updateStaffSaleSummary);
document.getElementById('staffSaleQuantity').addEventListener('input', updateStaffSaleSummary);
document.getElementById('staffSaleUnit').addEventListener('change', updateStaffSaleSummary);
document.getElementById('staffSaleForm').addEventListener('submit', submitStaffProductSale);
document.getElementById('refreshStaffSales').addEventListener('click', async () => {
    const status = document.getElementById('staffSalesStatus'); status.textContent = 'Refreshing…';
    try { await Promise.all([loadStaffProducts(), refreshStaffProductSales()]); status.textContent = ''; }
    catch (error) { status.textContent = error.message; }
});
document.getElementById('walkinMiddleInitial').addEventListener('input', event => {
    const input = event.currentTarget;
    const uppercase = input.value.toUpperCase();
    if (/^\p{L}\.?$/u.test(uppercase) && input.value !== uppercase) {
        input.value = uppercase;
    }
});
document.getElementById('staffWalkinForm').addEventListener('submit', submitStaffWalkin);
window.setInterval(() => {
    if (!staffUser || document.hidden || staffBusy) return;
    refreshStaffAttendance().catch(error => console.warn('Could not refresh staff attendance:', error));
}, 30000);
document.addEventListener('visibilitychange', () => {
    if (staffUser && !document.hidden) {
        refreshStaffAttendance().catch(error => console.warn('Could not refresh staff attendance:', error));
    }
});
(async () => {
    try {
        const { data: { user }, error } = await staffClient.auth.getUser();
        if (error || !user) return location.replace('index.html?role=admin');
        const { data: profile, error: profileError } = await staffClient.from('authorized_accounts').select('role,is_active,full_name').eq('auth_user_id', user.id).single();
        if (profileError || profile?.role !== 'staff' || !profile.is_active) return location.replace('index.html?role=admin');
        staffUser = user;
        document.getElementById('staffIdentity').textContent = profile.full_name;
        const results = await Promise.allSettled([refreshStaffAttendance(), loadStaffProducts(), refreshStaffProductSales()]);
        if (results[0].status === 'rejected') staffStatus.textContent = results[0].reason.message;
        if (results[1].status === 'rejected') document.getElementById('staffSalesStatus').textContent = results[1].reason.message;
        if (results[2].status === 'rejected') document.getElementById('staffSalesHistory').textContent = results[2].reason.message;
        staffLoaderStartupComplete = true;
        hideStaffLoaderWhenReady();
    } catch (error) {
        staffStatus.textContent = error.message;
        staffLoaderStartupComplete = true;
        hideStaffLoaderWhenReady();
    }
})();
