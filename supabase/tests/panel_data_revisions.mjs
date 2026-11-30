import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

const db = new PGlite();
const scripts = [
    '20261130000003_membership_plan_catalog.sql',
    '20261130000004_generated_report_source_links.sql',
    '20261130000005_product_expiry_and_promotional_rates.sql'
];
const readMigration = name => readFile(new URL(`../migrations/${name}`, import.meta.url), 'utf8');
const baseline = await readMigration('20261105043517_remote_schema.sql');
const member = '11111111-1111-4111-8111-111111111111';

try {
    await db.exec(`
        create schema auth;
        create schema private;
        create role anon;
        create role authenticated;
        create role service_role;
        create function auth.uid() returns uuid language sql as $$ select '${member}'::uuid $$;
        create function private.is_admin() returns boolean language sql as $$ select current_setting('test.role', true) = 'admin' $$;
        create function private.is_staff() returns boolean language sql as $$ select current_setting('test.role', true) = 'staff' $$;
        create table public.members (id uuid primary key, plan varchar(30), plan_price numeric);
        create table public.membership_applications (plan varchar(30));
        create table public.generated_reports (id bigint generated always as identity primary key, report_type text, report_data jsonb);
        insert into public.members values ('${member}', 'Monthly', 750);
        insert into public.membership_applications values ('Half Month');
        insert into public.generated_reports(report_type, report_data) values ('members', '[{"id":"${member}"},{"id":"local-only"}]');
    `);
    for (const table of ['products', 'sales', 'sale_items']) {
        const definition = baseline.match(new RegExp(`CREATE TABLE IF NOT EXISTS "public"\\."${table}" \\([\\s\\S]*?\\n\\);`));
        assert.ok(definition, `Missing table definition for ${table}`);
        await db.exec(definition[0] + ` alter table public.${table} add primary key (id);`);
    }
    for (const name of scripts) await db.exec(await readMigration(name));

    assert.equal((await db.query('select count(*)::int as count from membership_plans')).rows[0].count, 3);
    assert.equal(Number((await db.query("select plan_price from members where plan = 'Monthly'")).rows[0].plan_price), 750);
    await assert.rejects(db.exec("insert into membership_applications values ('Unsupported')"), /foreign key constraint/);
    assert.equal((await db.query('select member_id from generated_report_sources where report_id = 1')).rows[0].member_id, member);

    const today = "(now() at time zone 'Asia/Manila')::date";
    const product = (await db.query(`
        insert into products (name, category, price, stock, price_per_unit, unit, stock_unit, merch_type,
            expiry_date, promo_discount_percent, promo_start_date, promo_end_date)
        values ('Fixture', 'merchandise', 100, 3, 100, 'item', 'item', 'apparel', ${today}, 20, ${today}, ${today})
        returning id
    `)).rows[0].id;
    await assert.rejects(db.query('update products set promo_end_date = null where id = $1', [product]), /promotional_rate_check/);
    await db.exec("select set_config('test.role', 'staff', false)");
    const sale = (await db.query("select record_walk_in_sale('test1','Fixture customer',$1,2,'item') as sale", [product])).rows[0].sale;
    assert.equal(sale.total, 160);
    assert.equal(sale.discount_percent, 20);
    assert.equal(sale.stock, 1);
    await db.query('update sales set member_id = $1 where id = $2', [member, sale.id]);
    await db.query("insert into generated_reports (report_type, report_data) values ('sales', $1)", [JSON.stringify([{ id: 'test1' }, { id: 'test1' }])]);
    const links = (await db.query('select sale_id, product_id, member_id from generated_report_sources where report_id = 2')).rows;
    assert.deepEqual(new Set(links.flatMap(Object.values).filter(Boolean)), new Set([sale.id, product, member]));
    assert.equal(links.length, 3);

    await db.query(`update products set expiry_date = ${today} - 1 where id = $1`, [product]);
    await assert.rejects(db.query("select record_walk_in_sale('test2','Fixture customer',$1,1,'item')", [product]), /expired/);
    await db.exec("select set_config('test.role', 'admin', false)");
    await assert.rejects(db.query("select restock_product($1,1,'item')", [product]), /expired/);
    await db.query(`update products set expiry_date = null, promo_start_date = ${today} - 2, promo_end_date = ${today} - 1 where id = $1`, [product]);
    const regularSale = (await db.query("select record_walk_in_sale('test3','Fixture customer',$1,1,'item') as sale", [product])).rows[0].sale;
    assert.equal(regularSale.total, 100);
    assert.equal(regularSale.discount_percent, 0);
    assert.equal(Number((await db.query('select discount_percent from sale_items where id = $1', [sale.sale_item_id])).rows[0].discount_percent), 20);
    console.log('Passed: existing plan charges, plan references, report backfill and source links, expiry enforcement and promo checkout.');
} finally {
    await db.close();
}
