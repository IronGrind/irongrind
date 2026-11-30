-- A linked member uses the account profile for identity. Existing consumers
-- of members keep reading the same columns, including staff and scanner RPCs.
create function private.apply_member_profile_identity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    account_identity record;
begin
    if new.auth_user_id is null then
        return new;
    end if;

    if tg_op = 'INSERT' or new.auth_user_id is distinct from old.auth_user_id then
        -- Serialize attachment with updates to the profile. Existing member
        -- updates already lock the member row, so avoid locking in reverse order.
        select p.full_name, p.email, p.username into account_identity
        from public.profiles p where p.id = new.auth_user_id
        for share;
    else
        select p.full_name, p.email, p.username into account_identity
        from public.profiles p where p.id = new.auth_user_id;
    end if;

    if found then
        new.full_name := coalesce(nullif(btrim(account_identity.full_name), ''), new.full_name);
        new.email := account_identity.email;
        new.username := account_identity.username;
    end if;

    return new;
end;
$$;

create function private.sync_member_profile_identity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    update public.members m
    set full_name = coalesce(nullif(btrim(new.full_name), ''), m.full_name),
        email = new.email,
        username = new.username,
        updated_at = now()
    where m.auth_user_id = new.id
      and (m.full_name, m.email, m.username) is distinct from
          (coalesce(nullif(btrim(new.full_name), ''), m.full_name), new.email, new.username);
    return new;
end;
$$;

revoke all on function private.apply_member_profile_identity() from public, anon, authenticated, service_role;
revoke all on function private.sync_member_profile_identity() from public, anon, authenticated, service_role;

create trigger apply_member_profile_identity
before insert or update of auth_user_id, full_name, email, username on public.members
for each row execute function private.apply_member_profile_identity();

create trigger sync_member_profile_identity_on_insert
after insert on public.profiles
for each row execute function private.sync_member_profile_identity();

create trigger sync_member_profile_identity_on_update
after update of full_name, email, username on public.profiles
for each row
when ((old.full_name, old.email, old.username) is distinct from (new.full_name, new.email, new.username))
execute function private.sync_member_profile_identity();

update public.members m
set full_name = coalesce(nullif(btrim(p.full_name), ''), m.full_name),
    email = p.email,
    username = p.username,
    updated_at = now()
from public.profiles p
where p.id = m.auth_user_id
  and (m.full_name, m.email, m.username) is distinct from
      (coalesce(nullif(btrim(p.full_name), ''), m.full_name), p.email, p.username);

create or replace function public.sync_auth_user_email()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    if new.email is distinct from old.email then
        update public.profiles set email = new.email where id = new.id;
        if not found then
            update public.members set email = new.email where auth_user_id = new.id;
        end if;
    end if;
    return new;
end;
$$;

create or replace function public.update_own_member_personal_info(p_profile jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := auth.uid();
    v_member_id uuid;
    v_full_name text;
    v_mobile text;
    v_dob date;
    v_sex text;
    v_height numeric;
    v_height_unit text;
    v_weight numeric;
    v_emergency_contact jsonb;
    v_fitness_goals text[];
    v_health_conditions text[];
begin
    if v_user_id is null then
        raise exception 'Authentication required';
    end if;
    if jsonb_typeof(p_profile) is distinct from 'object' then
        raise exception 'Profile information must be an object';
    end if;

    v_full_name := nullif(btrim(p_profile ->> 'full_name'), '');
    v_mobile := nullif(btrim(p_profile ->> 'mobile'), '');
    v_dob := nullif(p_profile ->> 'date_of_birth', '')::date;
    v_sex := nullif(btrim(p_profile ->> 'sex'), '');
    v_height := nullif(p_profile ->> 'height', '')::numeric;
    v_height_unit := nullif(p_profile ->> 'height_unit', '');
    v_weight := nullif(p_profile ->> 'weight_kg', '')::numeric;
    v_emergency_contact := case
        when jsonb_typeof(p_profile -> 'emergency_contact') = 'object' then p_profile -> 'emergency_contact'
        else '{}'::jsonb
    end;

    if v_full_name is null then
        raise exception 'Full name is required';
    end if;
    if v_dob is null or v_dob > current_date then
        raise exception 'Enter a valid date of birth';
    end if;
    if v_mobile is not null and v_mobile !~ '^09[0-9]{9}$' then
        raise exception 'Enter a valid PH mobile number';
    end if;
    if nullif(btrim(v_emergency_contact ->> 'contact'), '') is not null
        and btrim(v_emergency_contact ->> 'contact') !~ '^09[0-9]{9}$' then
        raise exception 'Enter a valid emergency contact number';
    end if;
    if v_height is not null and v_height <= 0 then
        raise exception 'Height must be greater than zero';
    end if;
    if v_weight is not null and v_weight <= 0 then
        raise exception 'Weight must be greater than zero';
    end if;
    if v_height is not null and (v_height_unit is null or v_height_unit not in ('cm', 'in', 'ft')) then
        raise exception 'Choose a valid height unit';
    end if;

    select coalesce(array_agg(value), '{}'::text[])
    into v_fitness_goals
    from jsonb_array_elements_text(
        case when jsonb_typeof(p_profile -> 'fitness_goals') = 'array'
            then p_profile -> 'fitness_goals' else '[]'::jsonb end
    ) as goals(value);

    select coalesce(array_agg(value), '{}'::text[])
    into v_health_conditions
    from jsonb_array_elements_text(
        case when jsonb_typeof(p_profile -> 'health_conditions') = 'array'
            then p_profile -> 'health_conditions' else '[]'::jsonb end
    ) as conditions(value);

    -- Acquire the profile lock before the member lock, like Auth email updates.
    update public.profiles
    set full_name = v_full_name
    where id = v_user_id;

    update public.members
    set full_name = v_full_name,
        mobile = v_mobile,
        date_of_birth = v_dob,
        age = extract(year from age(current_date, v_dob))::smallint,
        sex = v_sex,
        height = v_height,
        height_unit = case when v_height is null then null else v_height_unit end,
        weight_kg = v_weight,
        emergency_contact = v_emergency_contact,
        fitness_goals = v_fitness_goals,
        health_conditions = v_health_conditions,
        other_medical_conditions = coalesce(p_profile ->> 'other_medical_conditions', ''),
        updated_at = now()
    where auth_user_id = v_user_id
    returning id into v_member_id;

    if v_member_id is null then
        raise exception 'No member record is linked to this account';
    end if;
end;
$$;
