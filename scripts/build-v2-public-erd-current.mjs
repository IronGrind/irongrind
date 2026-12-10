import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

// Public V2 relations, checked against the linked schema on 2026-12-07.
// This presentation diagram shows selected columns; auth.users is external.
const output = join('Documentations', 'Chapter 3 Diagrams');
mkdirSync(output, { recursive: true });
const base = '05-gym-erd-v2-current';
const cardWidth = 540;
const cardHeight = 270;
const cards = [
  { name: 'authorized_accounts', group: 'ACCOUNTS', x: 60, y: 180,
    fields: ['id', 'auth_user_id', 'username', 'role', 'is_active'] },
  { name: 'membership_plans', group: 'MEMBERSHIP', x: 680, y: 180,
    fields: ['id', 'name', 'price', 'duration_days', 'promo_price'] },
  { name: 'products', group: 'INVENTORY', x: 1300, y: 180,
    fields: ['id', 'name', 'category', 'selling_price', 'promo_price'] },
  { name: 'product_batches', group: 'INVENTORY', x: 1920, y: 180,
    fields: ['id', 'product_id', 'batch_code', 'expiry_date', 'stock_quantity'] },
  { name: 'activity_logs', group: 'AUDIT', x: 60, y: 570,
    fields: ['id', 'actor_account_id', 'actor_member_id', 'device_id', 'action'] },
  { name: 'members', group: 'MEMBERSHIP', x: 680, y: 570,
    fields: ['id', 'auth_user_id', 'plan_id', 'application_status', 'membership_status', 'expiry_date', 'requested_price'] },
  { name: 'sales', group: 'SALES', x: 1300, y: 570,
    fields: ['id', 'member_id', 'recorded_by', 'sold_at'] },
  { name: 'sale_items', group: 'SALES', x: 1920, y: 570,
    fields: ['id', 'sale_id', 'product_id', 'plan_id', 'batch_id', 'discount_amount'] },
  { name: 'devices', group: 'ATTENDANCE', x: 60, y: 960,
    fields: ['id', 'paired_by', 'device_label', 'pairing_status', 'expires_at'] },
  { name: 'membership_history', group: 'MEMBERSHIP', x: 680, y: 960,
    fields: ['id', 'member_id', 'plan_id', 'event_type', 'request_type', 'reviewed_by'] },
  { name: 'attendance', group: 'ATTENDANCE', x: 1300, y: 960,
    fields: ['id', 'member_id', 'phone_pairing_id', 'time_in', 'time_out'] },
  { name: 'reports', group: 'REPORTS', x: 1920, y: 960,
    fields: ['id', 'report_type', 'period_start', 'period_end', 'generated_by', 'source_links'] },
  { name: 'member_archives', group: 'MEMBERSHIP', x: 680, y: 1350,
    fields: ['member_id', 'original_email', 'original_username', 'profile_details_before_cleanup'] },
];
const relations = [
  ['activity_logs', 'authorized_accounts', 'actor_account_id'],
  ['activity_logs', 'members', 'actor_member_id'],
  ['activity_logs', 'devices', 'device_id'],
  ['attendance', 'authorized_accounts', 'recorded_by / checked_out_by'],
  ['attendance', 'members', 'member_id'],
  ['attendance', 'devices', 'phone_pairing_id'],
  ['authorized_accounts', 'members', 'reviewed_by', true],
  ['devices', 'authorized_accounts', 'paired_by'],
  ['member_archives', 'members', 'member_id'],
  ['members', 'membership_plans', 'plan_id'],
  ['membership_history', 'members', 'member_id'],
  ['membership_history', 'membership_plans', 'plan_id'],
  ['membership_history', 'authorized_accounts', 'recorded_by / reviewed_by'],
  ['product_batches', 'products', 'product_id'],
  ['reports', 'authorized_accounts', 'generated_by'],
  ['sale_items', 'product_batches', 'batch_id + product_id'],
  ['sale_items', 'membership_plans', 'plan_id'],
  ['sale_items', 'products', 'product_id'],
  ['sale_items', 'sales', 'sale_id'],
  ['sales', 'members', 'member_id'],
  ['sales', 'authorized_accounts', 'recorded_by'],
];
// The relationship for members.reviewed_by is declared on members, so orient it
// from members to authorized_accounts in the rendered diagram.
relations[6] = ['members', 'authorized_accounts', 'reviewed_by'];

const colors = {
  ACCOUNTS: '#735064', MEMBERSHIP: '#8c3650', INVENTORY: '#786324',
  AUDIT: '#615688', SALES: '#98531f', ATTENDANCE: '#1f7384', REPORTS: '#2d7159',
};
const byName = new Map(cards.map(card => [card.name, card]));
for (const [from, to] of relations) {
  if (!byName.has(from) || !byName.has(to)) throw new Error(`Unknown relation: ${from} -> ${to}`);
}
if (cards.length !== 13 || relations.length !== 21) throw new Error('ERD inventory changed');
const escape = value => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;')
  .replaceAll('>', '&gt;').replaceAll('"', '&quot;');

function edgePath(a, b, index) {
  const ax = a.x + cardWidth / 2, ay = a.y + cardHeight / 2;
  const bx = b.x + cardWidth / 2, by = b.y + cardHeight / 2;
  const deltaX = bx - ax, deltaY = by - ay;
  const offset = ((index % 5) - 2) * 13;
  if (Math.abs(deltaX) > Math.abs(deltaY)) {
    const direction = Math.sign(deltaX);
    const x1 = ax + direction * cardWidth / 2;
    const x2 = bx - direction * cardWidth / 2;
    return `M ${x1} ${ay + offset} C ${(x1 + x2) / 2} ${ay + offset}, ${(x1 + x2) / 2} ${by + offset}, ${x2} ${by + offset}`;
  }
  const direction = Math.sign(deltaY);
  const y1 = ay + direction * cardHeight / 2;
  const y2 = by - direction * cardHeight / 2;
  return `M ${ax + offset} ${y1} C ${ax + offset} ${(y1 + y2) / 2}, ${bx + offset} ${(y1 + y2) / 2}, ${bx + offset} ${y2}`;
}

const svg = [];
svg.push('<svg xmlns="http://www.w3.org/2000/svg" width="2520" height="1785" viewBox="0 0 2520 1785" role="img" aria-labelledby="title desc">');
svg.push('<title id="title">IronGrind V2 public schema ERD</title>');
svg.push('<desc id="desc">Thirteen public tables and twenty-one public-table connector pairs representing twenty-three declared foreign keys. Selected columns shown.</desc>');
svg.push('<defs><marker id="arrow" markerWidth="9" markerHeight="9" refX="7" refY="4.5" orient="auto"><path d="M 1 1 L 7 4.5 L 1 8" fill="none" stroke="#a7adba" stroke-width="1.7"/></marker></defs>');
svg.push('<rect width="2520" height="1785" fill="#f7f7f8"/>');
svg.push('<text x="60" y="71" font-family="Segoe UI,Arial" font-size="43" font-weight="700" fill="#18202d">IronGrind V2 · Public Schema ERD</text>');
svg.push('<text x="60" y="112" font-family="Segoe UI,Arial" font-size="22" fill="#536071">13 current tables · Selected columns · Relationships point to the referenced table</text>');
for (const [index, [from, to, column]] of relations.entries()) {
  svg.push(`<path data-from="${escape(from)}" data-to="${escape(to)}" data-column="${escape(column)}" d="${edgePath(byName.get(from), byName.get(to), index)}" fill="none" stroke="#a7adba" stroke-width="2.7" opacity=".62" marker-end="url(#arrow)"/>`);
}
for (const card of cards) {
  const color = colors[card.group];
  svg.push(`<g data-table="${card.name}"><rect x="${card.x}" y="${card.y}" width="${cardWidth}" height="${cardHeight}" rx="18" fill="#fff" stroke="${color}" stroke-width="3"/>`);
  svg.push(`<path d="M ${card.x + 18} ${card.y} H ${card.x + cardWidth - 18} Q ${card.x + cardWidth} ${card.y} ${card.x + cardWidth} ${card.y + 18} V ${card.y + 62} H ${card.x} V ${card.y + 18} Q ${card.x} ${card.y} ${card.x + 18} ${card.y}" fill="${color}"/>`);
  svg.push(`<text x="${card.x + 22}" y="${card.y + 41}" font-family="Consolas,monospace" font-size="${card.name.length > 22 ? 24 : 27}" font-weight="700" fill="#fff">${escape(card.name)}</text>`);
  svg.push(`<text x="${card.x + 24}" y="${card.y + 88}" font-family="Segoe UI,Arial" font-size="16" font-weight="700" fill="${color}">${card.group}</text>`);
  card.fields.forEach((field, index) => svg.push(`<text x="${card.x + 24}" y="${card.y + 121 + index * 25}" font-family="Consolas,monospace" font-size="20" fill="#26303d">${escape(field)}</text>`));
  svg.push('</g>');
}
svg.push('<g><rect x="1300" y="1350" width="1160" height="270" rx="18" fill="#eef5f1" stroke="#2d7159" stroke-width="2"/>');
svg.push('<text x="1330" y="1395" font-family="Segoe UI,Arial" font-size="25" font-weight="700" fill="#245d48">How reports connect to records</text>');
svg.push('<text x="1330" y="1433" font-family="Segoe UI,Arial" font-size="19" fill="#26303d">reports.source_links is validated JSON, not a declared foreign key.</text>');
svg.push('<text x="1330" y="1467" font-family="Segoe UI,Arial" font-size="19" fill="#26303d">It identifies sales, sale_items, products, members, and membership_history.</text>');
svg.push('<text x="1330" y="1501" font-family="Segoe UI,Arial" font-size="19" fill="#26303d">No separate report_sources table exists.</text>');
svg.push('<text x="1330" y="1556" font-family="Segoe UI,Arial" font-size="18" fill="#536071">Supabase auth.users is managed outside the public schema and is not drawn.</text></g>');
svg.push('<text x="60" y="1738" font-family="Segoe UI,Arial" font-size="19" fill="#536071">Solid arrows = declared public-table references. Multiple columns to the same table share one arrow. No PK/FK tags appear inside boxes.</text>');
svg.push('</svg>');
writeFileSync(join(output, `${base}.svg`), svg.join('\n'), 'utf8');

const xml = [];
xml.push('<mxfile host="app.diagrams.net"><diagram name="V2 public schema"><mxGraphModel grid="1" page="1" pageWidth="2520" pageHeight="1785"><root><mxCell id="0"/><mxCell id="1" parent="0"/>');
for (const card of cards) {
  xml.push(`<mxCell id="${card.name}" value="${escape(card.name)}&#xa;${card.fields.map(escape).join('&#xa;')}" style="rounded=1;whiteSpace=wrap;html=1;fillColor=#ffffff;strokeColor=${colors[card.group]};fontFamily=Consolas;fontSize=19;align=left;spacingLeft=18;verticalAlign=middle;" vertex="1" parent="1"><mxGeometry x="${card.x}" y="${card.y}" width="${cardWidth}" height="${cardHeight}" as="geometry"/></mxCell>`);
}
for (const [index, [from, to, column]] of relations.entries()) {
  xml.push(`<mxCell id="relationship-${index}" value="${escape(column)}" style="edgeStyle=orthogonalEdgeStyle;rounded=1;html=1;endArrow=open;strokeColor=#a7adba;fontSize=14;" edge="1" parent="1" source="${from}" target="${to}"><mxGeometry relative="1" as="geometry"/></mxCell>`);
}
xml.push('<mxCell id="report-note" value="reports.source_links: validated JSON references to sales, sale_items, products, members, and membership_history. Not a declared foreign key." style="rounded=1;whiteSpace=wrap;html=1;fillColor=#eef5f1;strokeColor=#2d7159;fontSize=20;align=left;spacingLeft=20;" vertex="1" parent="1"><mxGeometry x="1300" y="1350" width="1160" height="270" as="geometry"/></mxCell>');
xml.push('</root></mxGraphModel></diagram></mxfile>');
writeFileSync(join(output, `${base}.drawio`), xml.join(''), 'utf8');
console.log(`Wrote ${cards.length} tables and ${relations.length} public-table connector pairs.`);
