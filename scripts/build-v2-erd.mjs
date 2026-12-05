import { writeFileSync } from 'node:fs';
import { join } from 'node:path';

// Public V2 schema, verified against the linked project on December 5, 2026.
// Auth and private security tables are outside this application ERD.
const output = join('Documentations', 'Chapter 3 Diagrams');
const cards = [
  ['authorized_accounts', 45, 175, 'Accounts', ['id', 'auth_user_id', 'full_name', 'username', 'role', 'is_active']],
  ['membership_plans', 535, 175, 'Membership', ['id', 'name', 'price', 'duration_days', 'promo_price', 'is_active']],
  ['members', 1025, 175, 'Membership', ['id', 'auth_user_id', 'full_name', 'plan_id', 'application_status', 'expiry_date']],
  ['attendance', 1515, 175, 'Attendance', ['id', 'member_id', 'phone_pairing_id', 'time_in', 'time_out', 'recorded_by']],
  ['activity_logs', 45, 545, 'Audit', ['id', 'actor_auth_user_id', 'action', 'entity_type', 'entity_id', 'occurred_at']],
  ['membership_request_history', 535, 545, 'Membership', ['id', 'member_id', 'request_type', 'status', 'plan_id', 'submitted_at']],
  ['membership_history', 1025, 545, 'Membership', ['id', 'member_id', 'event_type', 'plan_id', 'amount', 'recorded_at']],
  ['attendance_phone_pairings', 1515, 545, 'Attendance', ['id', 'paired_by', 'device_label', 'paired_at', 'expires_at', 'revoked_at']],
  ['generated_reports', 45, 915, 'Reports', ['id', 'report_type', 'period_start', 'period_end', 'generated_by', 'generated_at']],
  ['sales', 535, 915, 'Sales', ['id', 'member_id', 'sold_at', 'recorded_by', 'legacy_details']],
  ['sale_items', 1025, 915, 'Sales', ['id', 'sale_id', 'product_id', 'plan_id', 'quantity', 'unit_price']],
  ['products', 1515, 915, 'Inventory', ['product_id', 'name', 'selling_price', 'stock_quantity', 'expiry_date', 'batch_group_id']],
].map(([name,x,y,group,fields]) => ({name,x,y,w:430,h:235,group,fields}));
const byName = new Map(cards.map(card => [card.name,card]));
const links = [
  ['attendance','member_id','members'],['attendance','recorded_by','authorized_accounts'],
  ['attendance','checked_out_by','authorized_accounts'],['attendance','phone_pairing_id','attendance_phone_pairings'],
  ['attendance_phone_pairings','paired_by','authorized_accounts'],
  ['generated_reports','generated_by','authorized_accounts'],
  ['members','plan_id','membership_plans'],['members','reviewed_by','authorized_accounts'],
  ['membership_history','member_id','members'],['membership_history','plan_id','membership_plans'],
  ['membership_history','recorded_by','authorized_accounts'],
  ['membership_request_history','member_id','members'],['membership_request_history','plan_id','membership_plans'],
  ['membership_request_history','reviewed_by','authorized_accounts'],
  ['products','batch_group_id','products'],
  ['sale_items','sale_id','sales'],['sale_items','product_id','products'],
  ['sale_items','plan_id','membership_plans'],['sales','member_id','members'],
  ['sales','recorded_by','authorized_accounts'],
].map(([source,column,target])=>({source,column,target}));
const sources = [
  ['generated_reports','sales'],['generated_reports','products'],['generated_reports','members']
].map(([source,target])=>({source,target}));
const escape = value => String(value).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
const palette = {Accounts:'#73455a',Membership:'#7d2440',Attendance:'#1c7080',Audit:'#5c4f83',Reports:'#31624a',Sales:'#7c4b1d',Inventory:'#605222'};
const center = card => [card.x+card.w/2,card.y+card.h/2];
function pathFor(a,b,offset=0) {
  const [ax,ay]=center(a), [bx,by]=center(b);
  if (a===b) return `M ${a.x+a.w-28} ${a.y+45} C ${a.x+a.w+95} ${a.y-100}, ${a.x+a.w+95} ${a.y+190}, ${a.x+a.w-28} ${a.y+185}`;
  const horizontal=Math.abs(ax-bx)>Math.abs(ay-by);
  if (horizontal) {
    const sign=bx>ax?1:-1, x1=ax+sign*a.w/2, x2=bx-sign*b.w/2;
    return `M ${x1} ${ay+offset} C ${(x1+x2)/2} ${ay+offset}, ${(x1+x2)/2} ${by+offset}, ${x2} ${by+offset}`;
  }
  const sign=by>ay?1:-1, y1=ay+sign*a.h/2, y2=by-sign*b.h/2;
  return `M ${ax+offset} ${y1} C ${ax+offset} ${(y1+y2)/2}, ${bx+offset} ${(y1+y2)/2}, ${bx+offset} ${y2}`;
}
const svg=[];
svg.push(`<svg xmlns="http://www.w3.org/2000/svg" width="1980" height="1220" viewBox="0 0 1980 1220" role="img" aria-labelledby="title desc">`);
svg.push(`<title id="title">IronGrind V2 application entity relationship diagram</title><desc id="desc">Twelve public tables with twenty declared table relationships and three report query-source links. Authentication and private security tables are documented separately.</desc>`);
svg.push(`<defs><marker id="arrow" markerWidth="7" markerHeight="7" refX="6" refY="3.5" orient="auto"><path d="M0 0 L7 3.5 L0 7" fill="none" stroke="#9a7180" stroke-width="1.3"/></marker></defs>`);
svg.push(`<rect width="1980" height="1220" fill="#faf8f7"/><text x="45" y="62" font-family="Segoe UI,Arial" font-size="34" font-weight="700" fill="#241c21">IronGrind V2 · Entity Relationship Diagram</text>`);
svg.push(`<text x="45" y="94" font-family="Segoe UI,Arial" font-size="16" fill="#635a61">12 public tables · 20 declared relationships · report source links shown as dashed lines</text>`);
svg.push(`<rect x="30" y="132" width="1920" height="1050" rx="24" fill="#fff" stroke="#e6dfe2"/>`);
for (const [i,link] of links.entries()) {
  const a=byName.get(link.source),b=byName.get(link.target);
  svg.push(`<path data-source="${link.source}" data-column="${link.column}" data-target="${link.target}" d="${pathFor(a,b,((i%5)-2)*9)}" fill="none" stroke="#ae7e8d" stroke-width="1.7" opacity=".55" marker-end="url(#arrow)"/>`);
}
for (const link of sources) svg.push(`<path data-source="${link.source}" data-target="${link.target}" data-kind="query-source" d="${pathFor(byName.get(link.source),byName.get(link.target))}" fill="none" stroke="#397960" stroke-width="2.3" stroke-dasharray="9 7" opacity=".65"/>`);
for (const card of cards) {
  const color=palette[card.group];
  svg.push(`<g data-table="${card.name}"><rect x="${card.x}" y="${card.y}" width="${card.w}" height="${card.h}" rx="14" fill="#fff" stroke="${color}" stroke-width="2"/>`);
  svg.push(`<path d="M${card.x+1} ${card.y+48} V${card.y+14} Q${card.x+1} ${card.y+1} ${card.x+14} ${card.y+1} H${card.x+card.w-14} Q${card.x+card.w-1} ${card.y+1} ${card.x+card.w-1} ${card.y+14} V${card.y+48} Z" fill="${color}"/>`);
  svg.push(`<text x="${card.x+17}" y="${card.y+31}" font-family="Consolas,monospace" font-size="${card.name.length>24?18:21}" font-weight="700" fill="#fff">${escape(card.name)}</text>`);
  svg.push(`<text x="${card.x+18}" y="${card.y+75}" font-family="Segoe UI,Arial" font-size="13" font-weight="700" fill="${color}">${escape(card.group.toUpperCase())}</text>`);
  card.fields.forEach((field,i)=>svg.push(`<text x="${card.x+18}" y="${card.y+101+i*24}" font-family="Consolas,monospace" font-size="16" fill="#332c31">${escape(field)}</text>`));
  svg.push(`</g>`);
}
svg.push(`<text x="45" y="1203" font-family="Segoe UI,Arial" font-size="14" fill="#635a61">Solid lines = declared relationships · Dashed green lines = reports read source records · Selected fields shown · Supabase Auth is managed separately.</text></svg>`);
writeFileSync(join(output,'05-gym-erd-v2-grouped.svg'),svg.join('\n'),'utf8');
const xml=[];
xml.push(`<mxfile host="app.diagrams.net"><diagram name="IronGrind V2 ERD"><mxGraphModel grid="1" page="1" pageWidth="1980" pageHeight="1220"><root><mxCell id="0"/><mxCell id="1" parent="0"/>`);
for (const card of cards) xml.push(`<mxCell id="${card.name}" value="${escape(card.name)}&#xa;${card.fields.map(escape).join('&#xa;')}" style="rounded=1;whiteSpace=wrap;html=1;fillColor=#ffffff;strokeColor=${palette[card.group]};fontFamily=Consolas;fontSize=17;align=left;spacingLeft=16;" vertex="1" parent="1"><mxGeometry x="${card.x}" y="${card.y}" width="${card.w}" height="${card.h}" as="geometry"/></mxCell>`);
for (const [i,link] of links.entries()) xml.push(`<mxCell id="link-${i}" value="${escape(link.column)}" style="edgeStyle=orthogonalEdgeStyle;rounded=1;html=1;endArrow=open;strokeColor=#ae7e8d;fontSize=12;" edge="1" parent="1" source="${link.source}" target="${link.target}"><mxGeometry relative="1" as="geometry"/></mxCell>`);
for (const [i,link] of sources.entries()) xml.push(`<mxCell id="source-${i}" value="reads" style="edgeStyle=orthogonalEdgeStyle;rounded=1;html=1;dashed=1;strokeColor=#397960;fontSize=12;" edge="1" parent="1" source="${link.source}" target="${link.target}"><mxGeometry relative="1" as="geometry"/></mxCell>`);
xml.push(`</root></mxGraphModel></diagram></mxfile>`);
writeFileSync(join(output,'05-gym-erd-v2-grouped.drawio'),xml.join(''),'utf8');
console.log(`Updated V2 ERD: ${cards.length} tables, ${links.length} declared links, ${sources.length} report sources.`);
