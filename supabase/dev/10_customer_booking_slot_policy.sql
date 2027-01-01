-- Parlour Saathi / Dev only
-- Migration 10: enforce the published booking-slot policy inside the customer booking RPC.
-- Customer identity is derived from auth.uid(); no unverified phone is linked to an existing guest record.
-- Does not change table grants, RLS policies, Storage, or existing rows.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
begin
  if to_regclass('public.appointments') is null
     or to_regclass('public.customers') is null
     or to_regclass('public.parlours') is null
     or to_regclass('public.business_hours') is null
     or to_regclass('public.services') is null
     or to_regclass('public.appointment_services') is null
     or to_regclass('public.organizations') is null then
    raise exception 'Preflight failed: one or more booking tables are missing.';
  end if;
  if not exists (select 1 from information_schema.columns where table_schema='public' and table_name='parlours' and column_name='default_duration' and data_type in ('smallint','integer','bigint'))
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='parlours' and column_name='auto_generate_slots' and data_type='boolean')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='parlours' and column_name='slots' and data_type='jsonb') then
    raise exception 'Preflight failed: parlour booking-slot settings are missing or have unexpected data types.';
  end if;
  if not exists (select 1 from information_schema.columns where table_schema='public' and table_name='appointments' and column_name='customer_user_id')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='customers' and column_name='user_id')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='business_hours' and column_name='break_start')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='appointment_services' and column_name='duration_minutes') then
    raise exception 'Preflight failed: booking columns differ from the audited Dev schema.';
  end if;
  if to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)') is null then
    raise exception 'Preflight failed: expected customer booking RPC signature is unavailable.';
  end if;
  if to_regprocedure('public.has_parlour_role(uuid,text[])') is null
     or to_regprocedure('public.has_organization_role(uuid,text[])') is null then
    raise exception 'Preflight failed: active branch and organization authorization helpers are missing.';
  end if;
  if not exists (
    select 1
    from pg_proc p
    join pg_roles r on r.oid=p.proowner
    where p.oid=to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)')
      and r.rolname='postgres'
      and p.prosecdef is true
      and p.prorettype='uuid'::regtype
      and 'search_path=pg_catalog, public, auth, pg_temp'=any(coalesce(p.proconfig,array[]::text[]))
  ) then
    raise exception 'Preflight failed: existing customer booking RPC owner, return type, SECURITY DEFINER or fixed search_path differs from the audited Dev function.';
  end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.appointments'::regclass
      and conname='appointments_no_overlapping_bookings'
      and contype='x'
      and convalidated is true
  ) then
    raise exception 'Preflight failed: expected validated appointment overlap exclusion constraint is missing.';
  end if;
end
$preflight$;

-- Parse owner-configured slot labels without allowing malformed legacy values to abort booking.
create or replace function public.try_parse_booking_slot(p_slot text)
returns time without time zone
language plpgsql
immutable
set search_path = pg_catalog, public, pg_temp
as $slot$
begin
  if p_slot is null or length(btrim(p_slot)) > 24 then return null; end if;
  -- Validate the complete label before casting; malformed text must never reach the time parser.
  if btrim(p_slot) !~* '^(([01]?[0-9]|2[0-3]):[0-5][0-9]|(0?[1-9]|1[0-2]):[0-5][0-9][[:space:]]*(AM|PM))$' then
    return null;
  end if;
  return btrim(p_slot)::time without time zone;
exception when others then
  return null;
end
$slot$;
revoke all on function public.try_parse_booking_slot(text) from public, anon, authenticated;

do $slot_parser_test$
begin
  if public.try_parse_booking_slot('09:00 AM') is distinct from time '09:00'
     or public.try_parse_booking_slot('02:15 PM') is distinct from time '14:15'
     or public.try_parse_booking_slot('14:15') is distinct from time '14:15'
     or public.try_parse_booking_slot('not-a-time') is not null
     or public.try_parse_booking_slot(null) is not null then
    raise exception 'Migration 10 stopped: booking slot parser self-test failed.';
  end if;
end
$slot_parser_test$;

create or replace function public.create_customer_booking(
  p_parlour_id uuid,
  p_service_ids uuid[],
  p_booking_date date,
  p_start_time time,
  p_customer_name text,
  p_customer_phone text default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_user_id uuid := auth.uid();
  v_parlour public.parlours%rowtype;
  v_hours public.business_hours%rowtype;
  v_customer_id uuid;
  v_existing_user_id uuid;
  v_appointment_id uuid;
  v_phone text;
  v_name text := btrim(coalesce(p_customer_name, ''));
  v_duration integer;
  v_total numeric;
  v_end_time time;
  v_service_count integer;
  v_slot_interval integer;
  v_allowed_slot boolean := false;
  v_now_local timestamp without time zone := now() at time zone 'Asia/Kolkata';
begin
  if v_user_id is null then
    raise exception 'Please sign in as a customer before booking.' using errcode = '28000';
  end if;
  if p_parlour_id is null or p_booking_date is null or p_start_time is null then
    raise exception 'Parlour, booking date and start time are required.' using errcode = '22004';
  end if;
  if v_name = '' or length(v_name) > 120 then
    raise exception 'Enter a valid customer name (maximum 120 characters).' using errcode = '22023';
  end if;
  v_phone := regexp_replace(coalesce(p_customer_phone, ''), '\D', '', 'g');
  if length(v_phone) <> 10 then
    raise exception 'Enter a valid 10-digit mobile number.' using errcode = '22023';
  end if;
  if length(coalesce(p_notes, '')) > 1000 then
    raise exception 'Booking notes are too long.' using errcode = '22023';
  end if;
  if coalesce(cardinality(p_service_ids), 0) = 0
     or cardinality(p_service_ids) > 20
     or array_position(p_service_ids, null) is not null then
    raise exception 'Select between 1 and 20 valid services.' using errcode = '22023';
  end if;
  if (select count(distinct x) from unnest(p_service_ids) x) <> cardinality(p_service_ids) then
    raise exception 'Duplicate services are not allowed.' using errcode = '22023';
  end if;
  if p_booking_date < v_now_local::date
     or (p_booking_date = v_now_local::date and p_start_time <= v_now_local::time) then
    raise exception 'Choose a future booking date and time.' using errcode = '22023';
  end if;

  select p.* into v_parlour
  from public.parlours p
  left join public.organizations o on o.id = p.organization_id
  where p.id = p_parlour_id
    and p.status = 'published'
    and (p.organization_id is null or o.status = 'active');
  if not found then
    raise exception 'This parlour is not currently available for booking.' using errcode = 'P0002';
  end if;

  select count(*), coalesce(sum(s.duration_minutes), 0), coalesce(sum(s.price), 0)
    into v_service_count, v_duration, v_total
  from public.services s
  where s.parlour_id = p_parlour_id
    and s.is_active is true
    and s.id = any(p_service_ids);

  if v_service_count <> cardinality(p_service_ids) then
    raise exception 'One or more selected services are unavailable at this parlour.' using errcode = '22023';
  end if;
  if v_duration < 1 or v_duration > 720 then
    raise exception 'The selected service duration is invalid.' using errcode = '22023';
  end if;
  v_end_time := p_start_time + make_interval(mins => v_duration);
  if v_end_time <= p_start_time then
    raise exception 'The selected services extend beyond the same day.' using errcode = '22023';
  end if;

  select bh.* into v_hours
  from public.business_hours bh
  where bh.parlour_id = p_parlour_id
    and bh.day_of_week = extract(dow from p_booking_date)::integer;
  if not found or v_hours.is_open is not true
     or v_hours.opening_time is null or v_hours.closing_time is null
     or p_start_time < v_hours.opening_time
     or v_end_time > v_hours.closing_time then
    raise exception 'The selected time is outside this parlour opening hours.' using errcode = '22023';
  end if;
  if v_hours.break_start is not null and v_hours.break_end is not null
     and p_start_time < v_hours.break_end and v_end_time > v_hours.break_start then
    raise exception 'The selected time overlaps the parlour break.' using errcode = '22023';
  end if;

  -- Enforce the same slot policy as the customer UI at the trusted database boundary.
  -- A configured non-empty list is authoritative, even when auto-generation is enabled.
  if v_parlour.slots is not null and jsonb_typeof(v_parlour.slots) is distinct from 'array' then
    raise exception 'This parlour has invalid booking-slot configuration. Please contact the parlour.' using errcode = '22023';
  end if;
  if date_part('second', p_start_time) <> 0 then
    raise exception 'Choose one of the published booking times.' using errcode = '22023';
  end if;
  if coalesce(jsonb_array_length(v_parlour.slots), 0) > 0 then
    select exists (
      select 1
      from jsonb_array_elements(v_parlour.slots) as configured(slot)
      where public.try_parse_booking_slot(configured.slot #>> '{}') = p_start_time
    ) into v_allowed_slot;
    if not v_allowed_slot then
      raise exception 'That time is not one of this parlour''s published booking slots.' using errcode = '22023';
    end if;
  elsif v_parlour.auto_generate_slots is false then
    raise exception 'This parlour has no published booking slots for online booking.' using errcode = '22023';
  else
    v_slot_interval := greatest(5, least(720, coalesce(v_parlour.default_duration, 30)));
    if mod(
      (extract(epoch from (p_start_time - v_hours.opening_time)) / 60)::integer,
      v_slot_interval
    ) <> 0 then
      raise exception 'Choose a time aligned to this parlour''s configured slot interval.' using errcode = '22023';
    end if;
  end if;

  -- Never claim an existing guest phone record for a new account without phone verification.
  select c.id, c.user_id into v_customer_id, v_existing_user_id
  from public.customers c
  where c.parlour_id = p_parlour_id and c.phone = v_phone
  for update;

  if found then
    if v_existing_user_id is distinct from v_user_id then
      raise exception 'This mobile number is already associated with a guest record. Contact the parlour to verify and link the account before booking.' using errcode = '42501';
    end if;
    update public.customers
    set name = v_name
    where id = v_customer_id;
  else
    insert into public.customers (parlour_id, user_id, name, phone)
    values (p_parlour_id, v_user_id, v_name, v_phone)
    returning id into v_customer_id;
  end if;

  insert into public.appointments (
    parlour_id, customer_id, customer_user_id, appointment_date,
    start_time, end_time, total_amount, status, notes
  ) values (
    p_parlour_id, v_customer_id, v_user_id, p_booking_date,
    p_start_time, v_end_time, v_total, 'pending', nullif(btrim(coalesce(p_notes, '')), '')
  )
  returning id into v_appointment_id;

  insert into public.appointment_services (
    appointment_id, service_id, service_price, duration_minutes
  )
  select v_appointment_id, s.id, s.price, s.duration_minutes
  from public.services s
  where s.parlour_id = p_parlour_id
    and s.is_active is true
    and s.id = any(p_service_ids);

  return v_appointment_id;
exception
  when exclusion_violation then
    raise exception 'This time slot has just been booked. Please choose another available time.' using errcode = '23P01';
end;
$function$;

revoke all on function public.create_customer_booking(uuid, uuid[], date, time, text, text, text) from public, anon;
grant execute on function public.create_customer_booking(uuid, uuid[], date, time, text, text, text) to authenticated;

comment on function public.create_customer_booking(uuid, uuid[], date, time, text, text, text)
  is 'Creates a pending booking for the authenticated customer; validates published parlour, active same-branch services, opening hours, break, configured/generated booking slots, and slot conflicts. Does not link an unverified phone to an existing guest record.';

do $verify_rpc$
declare
  v_oid oid := to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)');
  v_cfg text[];
begin
  if v_oid is null then
    raise exception 'Migration 10 verification failed: customer booking RPC is missing.';
  end if;
  select p.proconfig into v_cfg from pg_proc p where p.oid=v_oid;
  if not (select p.prosecdef from pg_proc p where p.oid=v_oid)
     or not ('search_path=pg_catalog, public, auth, pg_temp'=any(coalesce(v_cfg,array[]::text[]))) then
    raise exception 'Migration 10 verification failed: customer booking RPC must be SECURITY DEFINER with a fixed search_path.';
  end if;
  if not exists (
    select 1
    from pg_proc p
    join pg_roles r on r.oid=p.proowner
    where p.oid=v_oid
      and r.rolname='postgres'
      and p.prorettype='uuid'::regtype
  ) then
    raise exception 'Migration 10 verification failed: customer booking RPC owner or return type is incorrect.';
  end if;
  if has_function_privilege('anon',v_oid,'EXECUTE')
     or not has_function_privilege('authenticated',v_oid,'EXECUTE')
     or exists (
       select 1 from aclexplode(coalesce((select p.proacl from pg_proc p where p.oid=v_oid),acldefault('f',(select p.proowner from pg_proc p where p.oid=v_oid)))) ax
       where ax.grantee=0 and ax.privilege_type='EXECUTE'
     ) then
    raise exception 'Migration 10 verification failed: customer booking RPC execute grants are not restricted to authenticated/service owner, with no anon or PUBLIC access.';
  end if;
  if has_function_privilege('anon','public.try_parse_booking_slot(text)','EXECUTE')
     or has_function_privilege('authenticated','public.try_parse_booking_slot(text)','EXECUTE')
     or exists (
       select 1 from aclexplode(coalesce((select p.proacl from pg_proc p where p.oid=to_regprocedure('public.try_parse_booking_slot(text)')),
         acldefault('f',(select p.proowner from pg_proc p where p.oid=to_regprocedure('public.try_parse_booking_slot(text)'))))) ax
       where ax.grantee=0 and ax.privilege_type='EXECUTE'
     ) then
    raise exception 'Migration 10 verification failed: private slot parser is executable by browser roles.';
  end if;
  if position('try_parse_booking_slot' in pg_get_functiondef(v_oid))=0
     or position('auto_generate_slots' in pg_get_functiondef(v_oid))=0
     or position('default_duration' in pg_get_functiondef(v_oid))=0 then
    raise exception 'Migration 10 verification failed: server-side slot policy is incomplete.';
  end if;
end
$verify_rpc$;

commit;

select jsonb_build_object(
  'database', current_database(),
  'migration', '10_customer_booking_slot_policy',
  'slot_helper_present', to_regprocedure('public.try_parse_booking_slot(text)') is not null,
  'slot_helper_anon_execute', has_function_privilege('anon','public.try_parse_booking_slot(text)','EXECUTE'),
  'slot_helper_authenticated_execute', has_function_privilege('authenticated','public.try_parse_booking_slot(text)','EXECUTE'),
  'slot_policy_enforced', position('try_parse_booking_slot' in pg_get_functiondef(to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)'))) > 0,
  'function', (
    select jsonb_build_object(
      'signature', p.oid::regprocedure::text,
      'security_definer', p.prosecdef,
      'search_path', p.proconfig,
      'anon_execute', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'authenticated_execute', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'public_execute', exists (
        select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) ax
        where ax.grantee = 0 and ax.privilege_type = 'EXECUTE'
      )
    )
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname='create_customer_booking'
  ),
  'existing_appointment_rows_changed', false,
  'table_policies_changed', false,
  'table_grants_changed', false,
  'storage_changed', false
)::text as migration_verification;
 then
    return null;
  end if;
  return btrim(p_slot)::time without time zone;
exception when others then
  return null;
end
$slot$;

revoke all on function public.try_parse_booking_slot(text) from public, anon, authenticated;

do $slot_parser_test$
begin
  if public.try_parse_booking_slot('09:00 AM') is distinct from time '09:00'
     or public.try_parse_booking_slot('02:15 PM') is distinct from time '14:15'
     or public.try_parse_booking_slot('14:15') is distinct from time '14:15'
     or public.try_parse_booking_slot('not-a-time') is not null
     or public.try_parse_booking_slot(null) is not null then
    raise exception 'Migration 10 stopped: booking slot parser self-test failed.';
  end if;
end
$slot_parser_test$;

create or replace function public.create_customer_booking(
  p_parlour_id uuid,
  p_service_ids uuid[],
  p_booking_date date,
  p_start_time time,
  p_customer_name text,
  p_customer_phone text default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_user_id uuid := auth.uid();
  v_parlour public.parlours%rowtype;
  v_hours public.business_hours%rowtype;
  v_customer_id uuid;
  v_existing_user_id uuid;
  v_appointment_id uuid;
  v_phone text;
  v_name text := btrim(coalesce(p_customer_name, ''));
  v_duration integer;
  v_total numeric;
  v_end_time time;
  v_service_count integer;
  v_slot_interval integer;
  v_allowed_slot boolean := false;
  v_now_local timestamp without time zone := now() at time zone 'Asia/Kolkata';
begin
  if v_user_id is null then
    raise exception 'Please sign in as a customer before booking.' using errcode = '28000';
  end if;
  if p_parlour_id is null or p_booking_date is null or p_start_time is null then
    raise exception 'Parlour, booking date and start time are required.' using errcode = '22004';
  end if;
  if v_name = '' or length(v_name) > 120 then
    raise exception 'Enter a valid customer name (maximum 120 characters).' using errcode = '22023';
  end if;
  v_phone := regexp_replace(coalesce(p_customer_phone, ''), '\D', '', 'g');
  if length(v_phone) <> 10 then
    raise exception 'Enter a valid 10-digit mobile number.' using errcode = '22023';
  end if;
  if length(coalesce(p_notes, '')) > 1000 then
    raise exception 'Booking notes are too long.' using errcode = '22023';
  end if;
  if coalesce(cardinality(p_service_ids), 0) = 0
     or cardinality(p_service_ids) > 20
     or array_position(p_service_ids, null) is not null then
    raise exception 'Select between 1 and 20 valid services.' using errcode = '22023';
  end if;
  if (select count(distinct x) from unnest(p_service_ids) x) <> cardinality(p_service_ids) then
    raise exception 'Duplicate services are not allowed.' using errcode = '22023';
  end if;
  if p_booking_date < v_now_local::date
     or (p_booking_date = v_now_local::date and p_start_time <= v_now_local::time) then
    raise exception 'Choose a future booking date and time.' using errcode = '22023';
  end if;

  select p.* into v_parlour
  from public.parlours p
  left join public.organizations o on o.id = p.organization_id
  where p.id = p_parlour_id
    and p.status = 'published'
    and (p.organization_id is null or o.status = 'active');
  if not found then
    raise exception 'This parlour is not currently available for booking.' using errcode = 'P0002';
  end if;

  select count(*), coalesce(sum(s.duration_minutes), 0), coalesce(sum(s.price), 0)
    into v_service_count, v_duration, v_total
  from public.services s
  where s.parlour_id = p_parlour_id
    and s.is_active is true
    and s.id = any(p_service_ids);

  if v_service_count <> cardinality(p_service_ids) then
    raise exception 'One or more selected services are unavailable at this parlour.' using errcode = '22023';
  end if;
  if v_duration < 1 or v_duration > 720 then
    raise exception 'The selected service duration is invalid.' using errcode = '22023';
  end if;
  v_end_time := p_start_time + make_interval(mins => v_duration);
  if v_end_time <= p_start_time then
    raise exception 'The selected services extend beyond the same day.' using errcode = '22023';
  end if;

  select bh.* into v_hours
  from public.business_hours bh
  where bh.parlour_id = p_parlour_id
    and bh.day_of_week = extract(dow from p_booking_date)::integer;
  if not found or v_hours.is_open is not true
     or v_hours.opening_time is null or v_hours.closing_time is null
     or p_start_time < v_hours.opening_time
     or v_end_time > v_hours.closing_time then
    raise exception 'The selected time is outside this parlour opening hours.' using errcode = '22023';
  end if;
  if v_hours.break_start is not null and v_hours.break_end is not null
     and p_start_time < v_hours.break_end and v_end_time > v_hours.break_start then
    raise exception 'The selected time overlaps the parlour break.' using errcode = '22023';
  end if;

  -- Enforce the same slot policy as the customer UI at the trusted database boundary.
  -- A configured non-empty list is authoritative, even when auto-generation is enabled.
  if v_parlour.slots is not null and jsonb_typeof(v_parlour.slots) is distinct from 'array' then
    raise exception 'This parlour has invalid booking-slot configuration. Please contact the parlour.' using errcode = '22023';
  end if;
  if date_part('second', p_start_time) <> 0 then
    raise exception 'Choose one of the published booking times.' using errcode = '22023';
  end if;
  if coalesce(jsonb_array_length(v_parlour.slots), 0) > 0 then
    select exists (
      select 1
      from jsonb_array_elements(v_parlour.slots) as configured(slot)
      where public.try_parse_booking_slot(configured.slot #>> '{}') = p_start_time
    ) into v_allowed_slot;
    if not v_allowed_slot then
      raise exception 'That time is not one of this parlour''s published booking slots.' using errcode = '22023';
    end if;
  elsif v_parlour.auto_generate_slots is false then
    raise exception 'This parlour has no published booking slots for online booking.' using errcode = '22023';
  else
    v_slot_interval := greatest(5, least(720, coalesce(v_parlour.default_duration, 30)));
    if mod(
      (extract(epoch from (p_start_time - v_hours.opening_time)) / 60)::integer,
      v_slot_interval
    ) <> 0 then
      raise exception 'Choose a time aligned to this parlour''s configured slot interval.' using errcode = '22023';
    end if;
  end if;

  -- Never claim an existing guest phone record for a new account without phone verification.
  select c.id, c.user_id into v_customer_id, v_existing_user_id
  from public.customers c
  where c.parlour_id = p_parlour_id and c.phone = v_phone
  for update;

  if found then
    if v_existing_user_id is distinct from v_user_id then
      raise exception 'This mobile number is already associated with a guest record. Contact the parlour to verify and link the account before booking.' using errcode = '42501';
    end if;
    update public.customers
    set name = v_name
    where id = v_customer_id;
  else
    insert into public.customers (parlour_id, user_id, name, phone)
    values (p_parlour_id, v_user_id, v_name, v_phone)
    returning id into v_customer_id;
  end if;

  insert into public.appointments (
    parlour_id, customer_id, customer_user_id, appointment_date,
    start_time, end_time, total_amount, status, notes
  ) values (
    p_parlour_id, v_customer_id, v_user_id, p_booking_date,
    p_start_time, v_end_time, v_total, 'pending', nullif(btrim(coalesce(p_notes, '')), '')
  )
  returning id into v_appointment_id;

  insert into public.appointment_services (
    appointment_id, service_id, service_price, duration_minutes
  )
  select v_appointment_id, s.id, s.price, s.duration_minutes
  from public.services s
  where s.parlour_id = p_parlour_id
    and s.is_active is true
    and s.id = any(p_service_ids);

  return v_appointment_id;
exception
  when exclusion_violation then
    raise exception 'This time slot has just been booked. Please choose another available time.' using errcode = '23P01';
end;
$function$;

revoke all on function public.create_customer_booking(uuid, uuid[], date, time, text, text, text) from public, anon;
grant execute on function public.create_customer_booking(uuid, uuid[], date, time, text, text, text) to authenticated;

comment on function public.create_customer_booking(uuid, uuid[], date, time, text, text, text)
  is 'Creates a pending booking for the authenticated customer; validates published parlour, active same-branch services, opening hours, break, configured/generated booking slots, and slot conflicts. Does not link an unverified phone to an existing guest record.';

do $verify_rpc$
declare
  v_oid oid := to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)');
  v_cfg text[];
begin
  if v_oid is null then
    raise exception 'Migration 10 verification failed: customer booking RPC is missing.';
  end if;
  select p.proconfig into v_cfg from pg_proc p where p.oid=v_oid;
  if not (select p.prosecdef from pg_proc p where p.oid=v_oid)
     or not ('search_path=pg_catalog, public, auth, pg_temp'=any(coalesce(v_cfg,array[]::text[]))) then
    raise exception 'Migration 10 verification failed: customer booking RPC must be SECURITY DEFINER with a fixed search_path.';
  end if;
  if not exists (
    select 1
    from pg_proc p
    join pg_roles r on r.oid=p.proowner
    where p.oid=v_oid
      and r.rolname='postgres'
      and p.prorettype='uuid'::regtype
  ) then
    raise exception 'Migration 10 verification failed: customer booking RPC owner or return type is incorrect.';
  end if;
  if has_function_privilege('anon',v_oid,'EXECUTE')
     or not has_function_privilege('authenticated',v_oid,'EXECUTE')
     or exists (
       select 1 from aclexplode(coalesce((select p.proacl from pg_proc p where p.oid=v_oid),acldefault('f',(select p.proowner from pg_proc p where p.oid=v_oid)))) ax
       where ax.grantee=0 and ax.privilege_type='EXECUTE'
     ) then
    raise exception 'Migration 10 verification failed: customer booking RPC execute grants are not restricted to authenticated/service owner, with no anon or PUBLIC access.';
  end if;
  if has_function_privilege('anon','public.try_parse_booking_slot(text)','EXECUTE')
     or has_function_privilege('authenticated','public.try_parse_booking_slot(text)','EXECUTE')
     or exists (
       select 1 from aclexplode(coalesce((select p.proacl from pg_proc p where p.oid=to_regprocedure('public.try_parse_booking_slot(text)')),
         acldefault('f',(select p.proowner from pg_proc p where p.oid=to_regprocedure('public.try_parse_booking_slot(text)'))))) ax
       where ax.grantee=0 and ax.privilege_type='EXECUTE'
     ) then
    raise exception 'Migration 10 verification failed: private slot parser is executable by browser roles.';
  end if;
  if position('try_parse_booking_slot' in pg_get_functiondef(v_oid))=0
     or position('auto_generate_slots' in pg_get_functiondef(v_oid))=0
     or position('default_duration' in pg_get_functiondef(v_oid))=0 then
    raise exception 'Migration 10 verification failed: server-side slot policy is incomplete.';
  end if;
end
$verify_rpc$;

commit;

select jsonb_build_object(
  'database', current_database(),
  'migration', '10_customer_booking_slot_policy',
  'slot_helper_present', to_regprocedure('public.try_parse_booking_slot(text)') is not null,
  'slot_helper_anon_execute', has_function_privilege('anon','public.try_parse_booking_slot(text)','EXECUTE'),
  'slot_helper_authenticated_execute', has_function_privilege('authenticated','public.try_parse_booking_slot(text)','EXECUTE'),
  'slot_policy_enforced', position('try_parse_booking_slot' in pg_get_functiondef(to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)'))) > 0,
  'function', (
    select jsonb_build_object(
      'signature', p.oid::regprocedure::text,
      'security_definer', p.prosecdef,
      'search_path', p.proconfig,
      'anon_execute', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'authenticated_execute', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'public_execute', exists (
        select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) ax
        where ax.grantee = 0 and ax.privilege_type = 'EXECUTE'
      )
    )
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname='create_customer_booking'
  ),
  'existing_appointment_rows_changed', false,
  'table_policies_changed', false,
  'table_grants_changed', false,
  'storage_changed', false
)::text as migration_verification;
