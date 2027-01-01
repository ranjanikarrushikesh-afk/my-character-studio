-- Parlour Saathi / Dev only
-- Migration 18: enforce registered Customer account for every booking.
-- Requires the authoritative Migration 17 customer account; booking identity is read from that account.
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
     or to_regclass('public.customer_accounts') is null then
    raise exception 'Preflight failed: one or more booking tables are missing.';
  end if;
  if not exists (select 1 from information_schema.columns where table_schema='public' and table_name='customer_accounts' and column_name in ('user_id','full_name','phone') group by table_schema, table_name having count(*) = 3)
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='appointments' and column_name='customer_user_id')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='customers' and column_name='user_id')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='business_hours' and column_name='break_start')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='appointment_services' and column_name='duration_minutes') then
    raise exception 'Preflight failed: booking columns differ from the audited Dev schema.';
  end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.appointments'::regclass
      and conname='appointments_no_overlapping_bookings'
      and contype='x'
  ) then
    raise exception 'Preflight failed: expected appointment overlap exclusion constraint is missing.';
  end if;
end
$preflight$;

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
  v_customer_account public.customer_accounts%rowtype;
  v_hours public.business_hours%rowtype;
  v_customer_id uuid;
  v_existing_user_id uuid;
  v_appointment_id uuid;
  v_phone text;
  v_name text;
  v_duration integer;
  v_total numeric;
  v_end_time time;
  v_service_count integer;
  v_now_local timestamp without time zone := now() at time zone 'Asia/Kolkata';
begin
  if v_user_id is null then
    raise exception 'Please sign in as a customer before booking.' using errcode = '28000';
  end if;

  -- UI mode checks are not an authorization boundary. Require a registered
  -- platform Customer account and use its registration data as the booking identity.
  select ca.* into v_customer_account
  from public.customer_accounts ca
  where ca.user_id = v_user_id;

  if not found then
    raise exception 'Complete Customer account registration before booking.' using errcode = '42501';
  end if;

  v_name := btrim(v_customer_account.full_name);
  v_phone := regexp_replace(coalesce(v_customer_account.phone, ''), '[^0-9]', '', 'g');
  if p_parlour_id is null or p_booking_date is null or p_start_time is null then
    raise exception 'Parlour, booking date and start time are required.' using errcode = '22004';
  end if;
  if v_name is null or length(v_name) < 2 or length(v_name) > 120 then
    raise exception 'Enter a valid customer name (maximum 120 characters).' using errcode = '22023';
  end if;
  -- p_customer_name and p_customer_phone remain in the function signature for
  -- compatibility, but caller-supplied identity fields are deliberately ignored.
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
  is 'Creates a pending booking only for a registered Customer account; derives customer identity from customer_accounts and validates published parlour, active same-branch services, opening hours, break, and slot conflicts.';

commit;

select jsonb_build_object(
  'database', current_database(),
  'migration', '18_registered_customer_booking_enforcement',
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
