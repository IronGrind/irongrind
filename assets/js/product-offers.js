function productBusinessDate() {
    const parts = new Intl.DateTimeFormat('en-PH', {
        timeZone: 'Asia/Manila', year: 'numeric', month: '2-digit', day: '2-digit'
    }).formatToParts(new Date());
    return ['year', 'month', 'day'].map(type => parts.find(part => part.type === type).value).join('-');
}

function mapProductOffer(row) {
    return {
        expiryDate: row.expiry_date || null,
        promoPercent: row.promo_discount_percent == null ? null : Number(row.promo_discount_percent),
        promoStartDate: row.promo_start_date || null,
        promoEndDate: row.promo_end_date || null
    };
}

function productIsExpired(product, date = productBusinessDate()) {
    return Boolean(product.expiryDate && product.expiryDate < date);
}

function activeProductDiscount(product, date = productBusinessDate()) {
    return product.promoStartDate && product.promoEndDate
        && product.promoStartDate <= date && product.promoEndDate >= date ? Number(product.promoPercent) || 0 : 0;
}

function productCheckoutPrice(product) {
    return product.price * (1 - activeProductDiscount(product) / 100);
}
