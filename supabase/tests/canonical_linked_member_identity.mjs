import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

const db = new PGlite();
const linked = '10000000-0000-4000-8000-000000000001';
const applicant = '10000000-0000-4000-8000-000000000002';
const migration = await readFile(new URL('../migrations/20261130000002_canonical_linked_member_identity.sql', import.meta.url), 'utf8');

try {
    await db.exec(`
        create role anon;
        create role authenticated;
        create role service_role;
        create schema auth;
        create schema private;
        create function auth.uid() returns uuid language sql stable as
        $$ select nullif(current_setting('test.account_id', true), '')::uuid $$;
        create table auth.users (id uuid primary key, email text);
        create table public.profiles (
            id uuid primary key references auth.users(id) on delete cascade,
            full_name varchar(150) not null, email varchar(254), username varchar(30)
        );
        create table public.members (
            id uuid primary key default gen_random_uuid(),
            auth_user_id uuid unique references auth.users(id) on delete set null,
            full_name varchar(150) not null, email varchar(254), username varchar(30),
            mobile text, date_of_birth date, age smallint, sex text, height numeric,
            height_unit text, weight_kg numeric, emergency_contact jsonb,
            fitness_goals text[], health_conditions text[], other_medical_conditions text,
            updated_at timestamptz default now()
        );
        create table public.membership_applications (full_name text, email text, username text);
        alter table public.members enable row level security;
        grant update (full_name, username), select on public.profiles to authenticated;
        insert into auth.users values ('${linked}', 'original@example.test'), ('${applicant}', 'applicant@example.test');
        insert into profiles values
            ('${linked}', 'Profile Name', 'original@example.test', 'profile_username'),
            ('${applicant}', 'Applicant', 'applicant@example.test', null);
        insert into members (auth_user_id, full_name) values ('${linked}', 'Previous Name'), (null, 'Walk-in');
        insert into membership_applications values ('Submitted Name', 'submitted@example.test', 'submitted_username');
    `);

    await db.exec(migration);
    await db.exec(`
        create trigger on_auth_user_email_updated after update of email on auth.users
        for each row execute function public.sync_auth_user_email();
    `);
    const identity = async (account = linked) => (await db.query(
        'select full_name, email, username from members where auth_user_id = $1', [account]
    )).rows[0];
    assert.deepEqual(await identity(), {
        full_name: 'Profile Name', email: 'original@example.test', username: 'profile_username'
    });

    await db.exec(`set role authenticated; update profiles set username = 'new_username' where id = '${linked}'; reset role`);
    await db.exec(`update auth.users set email = 'current@example.test' where id = '${linked}'`);
    await db.exec(`update members set full_name = 'Outdated Name', username = null where auth_user_id = '${linked}'`);
    assert.deepEqual(await identity(), {
        full_name: 'Profile Name', email: 'current@example.test', username: 'new_username'
    });

    const form = JSON.stringify({ full_name: 'Updated Name', date_of_birth: '2000-01-01', mobile: '09123456789' });
    await db.query("select set_config('test.account_id', $1, false)", [linked]);
    await db.query('select public.update_own_member_personal_info($1)', [form]);
    assert.equal((await identity()).full_name, 'Updated Name');
    assert.equal((await db.query('select mobile from members where auth_user_id = $1', [linked])).rows[0].mobile, '09123456789');
    await db.query("select set_config('test.account_id', $1, false)", [applicant]);
    await assert.rejects(db.query('select public.update_own_member_personal_info($1)', [form]), /No member record/);
    assert.equal((await db.query('select full_name from profiles where id = $1', [applicant])).rows[0].full_name, 'Applicant');

    await db.query('insert into members (auth_user_id, full_name) values ($1, $2)', [applicant, 'Previously Submitted']);
    assert.equal((await identity(applicant)).full_name, 'Applicant');
    await db.query('update profiles set username = null where id = $1', [linked]);
    assert.equal((await identity()).username, null);
    await db.query('delete from auth.users where id = $1', [linked]);
    assert.equal((await db.query("select email from members where auth_user_id is null and full_name = 'Updated Name'")).rows[0].email, 'current@example.test');
    await db.exec("update members set email = 'walk-in@example.test' where full_name = 'Walk-in'");
    assert.equal((await db.query("select email from members where full_name = 'Walk-in'")).rows[0].email, 'walk-in@example.test');
    assert.deepEqual((await db.query('select * from membership_applications')).rows[0], {
        full_name: 'Submitted Name', email: 'submitted@example.test', username: 'submitted_username'
    });
    console.log('Passed: identity backfill, profile propagation, account email and profile edits, new membership, walk-ins, and application history.');
} finally {
    await db.close();
}
