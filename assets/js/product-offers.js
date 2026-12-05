function productBusinessDate() {
    const parts = new Intl.DateTimeFormat('en-PH', {
        timeZone: 'Asia/Manila', year: 'numeric', month: '2-digit', day: '2-digit'
    }).formatToParts(new Date());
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
        promoStartDate: row.promo_start_date || null,
        promoEndDate: row.promo_end_date || null,
        promoStartsAt: row.promo_starts_at || null,
        promoEndsAt: row.promo_ends_at || null
    };
}

function productIsExpired(product, date = productBusinessDate()) {
    return Boolean(product.expiryDate && product.expiryDate < date);
}

function activeProductDiscount(product, date = productBusinessDate()) {
    if (product.promoStartsAt && product.promoEndsAt) {
        const now = Date.now();
        return Date.parse(product.promoStartsAt) <= now && now <= Date.parse(product.promoEndsAt)
            ? Number(product.promoPercent) || 0 : 0;
    }
    return product.promoStartDate && product.promoEndDate
        && product.promoStartDate <= date && product.promoEndDate >= date ? Number(product.promoPercent) || 0 : 0;
}

function productCheckoutPrice(product) {
    return product.price * (1 - activeProductDiscount(product) / 100);
}
