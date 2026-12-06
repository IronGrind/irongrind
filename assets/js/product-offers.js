function productBusinessDate() {
    const parts = new Intl.DateTimeFormat('en-PH', {
        timeZone: 'Asia/Manila', year: 'numeric', month: '2-digit', day: '2-digit'
    }).formatToParts(new Date());
    return ['year', 'month', 'day'].map(type => parts.find(part => part.type === type).value).join('-');
}

async function fetchProductCatalog(client, activeOnly = false) {
    const selectProducts = columns => {
        let query = client.from('products').select(columns).order('name');
        if (activeOnly) query = query.eq('is_active', true);
        return query;
    };
    const result = await selectProducts('*, product_batches(id,batch_code,expiry_date,stock_quantity,received_at)');
    if (!result.error) return result;
    // During the schema rollout the old catalog has no batch relationship.
    if (result.error.code === 'PGRST200' || result.error.code === '42P01') {
        return selectProducts('*');
    }
    return result;
}

function productBatchSummary(row, date = productBusinessDate()) {
    const hasBatchTable = Array.isArray(row.product_batches);
    const batches = hasBatchTable ? row.product_batches : [{
        id: row.product_id, batch_code: row.batch_code || null,
        expiry_date: row.expiry_date || null,
        stock_quantity: Number(row.stock_quantity ?? row.stock) || 0,
        received_at: row.received_at || null
    }];
    const ordered = [...batches].sort((a, b) =>
        (a.expiry_date || '9999-12-31').localeCompare(b.expiry_date || '9999-12-31')
        || String(a.received_at || '').localeCompare(String(b.received_at || '')));
    const available = ordered.filter(batch => !batch.expiry_date || batch.expiry_date >= date);
    const expired = ordered.filter(batch => batch.expiry_date && batch.expiry_date < date);
    return {
        batches: ordered,
        stock: available.reduce((total, batch) => total + Number(batch.stock_quantity || 0), 0),
        expiredStock: expired.reduce((total, batch) => total + Number(batch.stock_quantity || 0), 0),
        expiryDate: available.find(batch => batch.expiry_date && Number(batch.stock_quantity) > 0)?.expiry_date
            || (available.length ? null : expired[0]?.expiry_date || null),
        batchCode: available[0]?.batch_code || ordered[0]?.batch_code || ''
    };
}

function productManilaDate(value) {
    const parsed = typeof value === 'number' ? value : Date.parse(value || '');
    if (!Number.isFinite(parsed)) return null;
    const parts = new Intl.DateTimeFormat('en-PH', {
        timeZone: 'Asia/Manila', year: 'numeric', month: '2-digit', day: '2-digit'
    }).formatToParts(new Date(parsed));
    return ['year', 'month', 'day'].map(type => parts.find(part => part.type === type).value).join('-');
}

function mapProductOffer(row) {
    const regularPrice = Number(row.selling_price ?? row.price_per_unit ?? row.price);
    const promoPrice = row.promo_price == null ? null : Number(row.promo_price);
    const v2Discount = Number.isFinite(regularPrice) && regularPrice > 0 && Number.isFinite(promoPrice)
        ? Math.max(0, Math.min(100, (regularPrice - promoPrice) / regularPrice * 100)) : null;
    return {
        expiryDate: row.expiry_date || null,
        promoPercent: row.promo_discount_percent == null ? v2Discount : Number(row.promo_discount_percent),
        promoStartDate: row.promo_start_date || productManilaDate(row.promo_starts_at),
        promoEndDate: row.promo_end_date || (row.promo_ends_at
            ? productManilaDate(Date.parse(row.promo_ends_at) - 1) : null),
        promoStartsAt: row.promo_starts_at || null,
        promoEndsAt: row.promo_ends_at || null
    };
}

function productIsExpired(product, date = productBusinessDate()) {
    if (Array.isArray(product.batches)) return Number(product.stock || 0) <= 0 && Number(product.expiredStock || 0) > 0;
    return Boolean(product.expiryDate && product.expiryDate < date);
}

function activeProductDiscount(product, date = productBusinessDate()) {
    if (product.promoStartsAt && product.promoEndsAt) {
        const now = Date.now();
        return Date.parse(product.promoStartsAt) <= now && now < Date.parse(product.promoEndsAt)
            ? Number(product.promoPercent) || 0 : 0;
    }
    return product.promoStartDate && product.promoEndDate
        && product.promoStartDate <= date && product.promoEndDate >= date ? Number(product.promoPercent) || 0 : 0;
}

function productCheckoutPrice(product) {
    return product.price * (1 - activeProductDiscount(product) / 100);
}
