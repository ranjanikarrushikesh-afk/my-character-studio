-- Parlour Saathi Dev — Migration 05
-- Atomic owner-side booking create/update/status RPC.
-- Execute ONLY in Parlour-Saathi-Dev. No table grants, RLS, Storage, or existing rows are changed.

begin;

do $preflight$
declare
  v_missing text[];
begin
  select array_agg(x.name order by x.name)
    into v_missing
  from (values
    ('appointments.id'), ('appointments.parlour_id'), ('appointments.customer_id'),
    ('appointments.appointment_date'), ('appointments.start_time'), ('appointments.end_time'),
    ('appointments.total_amount'), ('appointments.status'), ('appointments.notes'),
    ('customers.id'), ('customers.parlour_id'), ('customers.user_id'), ('customers.name'), ('customers.phone'),
    ('services.id'), ('services.parlour_id'), ('services.name'), ('services.price'),
    ('services.duration_minutes'), ('services.is_active'),
    ('appointment_services.id'), ('appointment_services.appointment_id'),
    ('appointment_services.service_id'), ('appointment_services.service_price'),
    ('appointment_services.duration_minutes'),
    ('business_hours.parlour_id'), ('business_hours.day_of_week'), ('business_hours.is_open'),
    ('business_hours.opening_time'), ('business_hours.closing_time'),
    ('business_hours.break_start'), ('business_hours.break_end'),
    ('parlours.id'), ('parlours.organization_id'), ('parlours.status'),
    ('organizations.id'), ('organizations.status')
  ) as x(name)
  where not exists (
    select 1
    from information_schema.columns c
    where c.table_schema = 'public'
      and c.table_name = split_part(x.name, '.', 1)
      and c.column_name = split_part(x.name, '.', 2)
  );

  if coalesce(array_length(v_missing, 1), 0) > 0 then
    raise exception 'Migration 05 preflight failed; missing columns: %', array_to_string(v_missing, ', ');
  end if;

  if to_regprocedure('public.has_parlour_role(uuid,text[])') is null
     or to_regprocedure('public.has_organization_role(uuid,text[])') is null then
    raise exception 'Migration 05 preflight failed; expected active-membership authorization helpers are missing.';
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'appointments_no_overlapping_bookings'
      and conrelid = 'public.appointments'::regclass
      and contype = 'x'
  ) then
    raise exception 'Migration 05 preflight failed; expected appointment overlap exclusion constraint is missing.';
  end if;

  if not exists (
    select 1 from pg_indexes
    where schemaname = 'public'
      and tablename = 'customers'
      and indexdef ilike '%(parlour_id, phone)%'
      and indexdef ilike '%unique%'
  ) then
    raise exception 'Migration 05 preflight failed; unique customer (parlour_id, phone) index is missing.';
  end if;
end
$preflight$;

create or replace function public.save_owner_booking(
  p_parlour_id uuid,
  p_appointment_id uuid,
  p_customer_name text,
  p_customer_phone text,
  p_appointment_date date,
  p_start_time time without time zone,
  p_end_time time without time zone,
  p_total_amount numeric,
  p_status text,
  p_notes text,
  p_services jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_user_id uuid;
  v_org_id uuid;
  v_customer_id uuid;
  v_appointment public.appointments%rowtype;
  v_is_update boolean := false;
  v_status_only boolean := false;
  v_service_ids uuid[];
  v_service_count integer := 0;
  v_db_service_count integer := 0;
  v_duration integer := 0;
  v_amount numeric := 0;
  v_expected_end time without time zone;
  v_day integer;
  v_hours public.business_hours%rowtype;
  v_now_local timestamp without time zone;
  v_phone text;
  v_status text;
  v_services_match boolean := false;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Authentication required.';
  end if;

  if p_parlour_id is null then
    raise exception 'A valid parlour is required.';
  end if;

  select p.organization_id
    into v_org_id
  from public.parlours p
  join public.organizations o on o.id = p.organization_id
  where p.id = p_parlour_id
    and p.status <> 'suspended'
    and o.status = 'active'
  for share of p, o;

  if not found then
    raise exception 'This parlour is unavailable or its organization is inactive.';
  end if;

  if not (
    public.has_organization_role(v_org_id, array['org_owner','org_admin']::text[])
    or public.has_parlour_role(p_parlour_id, array['owner','manager','receptionist']::text[])
  ) then
    raise exception 'You do not have permission to manage bookings for this parlour.';
  end if;

  if p_customer_name is null or length(btrim(p_customer_name)) < 2
     or length(btrim(p_customer_name)) > 120 then
    raise exception 'Enter a valid customer name (2–120 characters).';
  end if;

  v_phone := regexp_replace(coalesce(p_customer_phone, ''), '[^0-9]', '', 'g');
  if v_phone !~ '^[6-9][0-9]{9}$' then
    raise exception 'Enter a valid 10-digit Indian mobile number.';
  end if;

  if p_appointment_date is null or p_start_time is null or p_end_time is null
     or p_end_time <= p_start_time then
    raise exception 'Enter a valid appointment date and time range.';
  end if;

  v_status := lower(btrim(coalesce(p_status, 'pending')));
  if v_status not in ('pending','confirmed','completed','cancelled') then
    raise exception 'Invalid appointment status.';
  end if;
  if length(coalesce(p_notes, '')) > 1000 then
    raise exception 'Booking notes are too long.';
  end if;

  if p_appointment_id is not null then
    select a.*
      into v_appointment
    from public.appointments a
    where a.id = p_appointment_id
      and a.parlour_id = p_parlour_id
    for update;

    if not found then
      raise exception 'The appointment was not found in this parlour.';
    end if;
    v_is_update := true;

    if v_appointment.status in ('completed','cancelled') then
      raise exception 'Completed or cancelled appointments cannot be edited.';
    end if;
    if (v_appointment.status = 'pending' and v_status = 'completed')
       or (v_appointment.status = 'confirmed' and v_status = 'pending') then
      raise exception 'This appointment status transition is not allowed.';
    end if;

    select coalesce(
      array_agg(s.service_id order by s.service_id),
      array[]::uuid[]
    )
      into v_service_ids
    from public.appointment_services s
    where s.appointment_id = p_appointment_id;

    if jsonb_typeof(p_services) = 'array' then
      begin
        select coalesce(array_agg((e.value->>'service_id')::uuid order by (e.value->>'service_id')::uuid), array[]::uuid[])
          into v_service_ids
        from jsonb_array_elements(p_services) e(value);
        v_services_match := v_service_ids = (
          select coalesce(array_agg(s.service_id order by s.service_id), array[]::uuid[])
          from public.appointment_services s
          where s.appointment_id = p_appointment_id
        );
      exception when others then
        v_services_match := false;
      end;
    end if;

    -- Status buttons submit the existing booking unchanged. Preserve historical service snapshots
    -- (including services since deactivated) instead of recalculating them from today's catalog.
    v_status_only :=
      v_services_match
      and v_appointment.appointment_date = p_appointment_date
      and v_appointment.start_time = p_start_time
      and v_appointment.end_time = p_end_time
      and coalesce(v_appointment.notes, '') = coalesce(p_notes, '')
      and exists (
        select 1 from public.customers c
        where c.id = v_appointment.customer_id
          and c.parlour_id = p_parlour_id
          and c.phone = v_phone
          and c.name = btrim(p_customer_name)
      );

    if v_status_only then
      if v_status = 'completed' then
        v_now_local := now() at time zone 'Asia/Kolkata';
        if (v_appointment.appointment_date + v_appointment.end_time) > v_now_local then
          raise exception 'An appointment can be completed only after its scheduled end time.';
        end if;
      end if;

      update public.appointments
      set status = v_status
      where id = p_appointment_id
        and parlour_id = p_parlour_id;

      return jsonb_build_object(
        'appointment_id', p_appointment_id,
        'customer_id', v_appointment.customer_id,
        'status', v_status,
        'total_amount', v_appointment.total_amount,
        'updated', true,
        'status_only', true
      );
    end if;
  end if;

  if jsonb_typeof(p_services) <> 'array' then
    raise exception 'Select at least one service.';
  end if;

  select count(*)::integer
    into v_service_count
  from jsonb_array_elements(p_services);

  if v_service_count < 1 or v_service_count > 20 then
    raise exception 'Select between 1 and 20 services.';
  end if;

  begin
    select array_agg((e.value->>'service_id')::uuid order by (e.value->>'service_id')::uuid)
      into v_service_ids
    from jsonb_array_elements(p_services) e(value);
  exception when others then
    raise exception 'The selected service list contains an invalid service ID.';
  end;

  if coalesce(array_length(v_service_ids, 1), 0) <> v_service_count
     or (select count(distinct x) from unnest(v_service_ids) x) <> v_service_count then
    raise exception 'Each selected service must be valid and unique.';
  end if;

  select count(*)::integer,
         coalesce(sum(s.duration_minutes), 0)::integer,
         coalesce(sum(s.price), 0)::numeric
    into v_db_service_count, v_duration, v_amount
  from public.services s
  where s.parlour_id = p_parlour_id
    and s.is_active = true
    and s.id = any(v_service_ids);

  if v_db_service_count <> v_service_count then
    raise exception 'One or more selected services are inactive or do not belong to this parlour.';
  end if;

  if v_duration < 1 or v_duration > 720 then
    raise exception 'The selected services have an invalid total duration.';
  end if;
  if v_status in ('completed','cancelled') then
    raise exception 'To complete or cancel an existing booking, use its status action without changing booking details.';
  end if;

  v_expected_end := p_start_time + make_interval(mins => v_duration);
  if v_expected_end <= p_start_time or v_expected_end > time '23:59:59.999999'
     or p_end_time <> v_expected_end then
    raise exception 'Appointment end time does not match the selected services.';
  end if;

  -- New bookings and actual schedule edits must be in the future (India local time).
  v_now_local := now() at time zone 'Asia/Kolkata';
  if (p_appointment_date + p_start_time) <= v_now_local then
    raise exception 'New bookings and rescheduled appointments must be in the future.';
  end if;

  v_day := extract(dow from p_appointment_date)::integer;
  select h.*
    into v_hours
  from public.business_hours h
  where h.parlour_id = p_parlour_id
    and h.day_of_week = v_day;

  if not found or not v_hours.is_open
     or v_hours.opening_time is null or v_hours.closing_time is null then
    raise exception 'The parlour is closed on the selected day.';
  end if;

  if p_start_time < v_hours.opening_time
     or p_end_time > v_hours.closing_time then
    raise exception 'The selected appointment is outside parlour working hours.';
  end if;

  if v_hours.break_start is not null and v_hours.break_end is not null
     and v_hours.break_end > v_hours.break_start
     and p_start_time < v_hours.break_end
     and p_end_time > v_hours.break_start then
    raise exception 'The selected appointment overlaps the parlour break.';
  end if;

  -- Resolve customer only inside this branch. Never set/change customers.user_id from client input.
  insert into public.customers (parlour_id, name, phone)
  values (p_parlour_id, btrim(p_customer_name), v_phone)
  on conflict (parlour_id, phone)
  do update set name = excluded.name
  returning id into v_customer_id;

  if v_is_update then
    update public.appointments
    set customer_id = v_customer_id,
        appointment_date = p_appointment_date,
        start_time = p_start_time,
        end_time = p_end_time,
        total_amount = v_amount,
        status = v_status,
        notes = nullif(btrim(coalesce(p_notes, '')), '')
    where id = p_appointment_id
      and parlour_id = p_parlour_id;

    delete from public.appointment_services
    where appointment_id = p_appointment_id;

    insert into public.appointment_services
      (appointment_id, service_id, service_price, duration_minutes)
    select p_appointment_id, s.id, s.price, s.duration_minutes
    from public.services s
    where s.parlour_id = p_parlour_id
      and s.is_active = true
      and s.id = any(v_service_ids);
  else
    insert into public.appointments
      (parlour_id, customer_id, appointment_date, start_time, end_time, total_amount, status, notes)
    values
      (p_parlour_id, v_customer_id, p_appointment_date, p_start_time, p_end_time, v_amount, v_status,
       nullif(btrim(coalesce(p_notes, '')), ''))
    returning * into v_appointment;

    p_appointment_id := v_appointment.id;

    insert into public.appointment_services
      (appointment_id, service_id, service_price, duration_minutes)
    select p_appointment_id, s.id, s.price, s.duration_minutes
    from public.services s
    where s.parlour_id = p_parlour_id
      and s.is_active = true
      and s.id = any(v_service_ids);
  end if;

  return jsonb_build_object(
    'appointment_id', p_appointment_id,
    'customer_id', v_customer_id,
    'status', v_status,
    'total_amount', v_amount,
    'updated', v_is_update,
    'status_only', false
  );

exception
  when exclusion_violation then
    raise exception 'This time slot is no longer available. Please choose another time.';
end
$function$;

revoke all on function public.save_owner_booking(
  uuid, uuid, text, text, date, time without time zone, time without time zone,
  numeric, text, text, jsonb
) from public, anon, authenticated;

grant execute on function public.save_owner_booking(
  uuid, uuid, text, text, date, time without time zone, time without time zone,
  numeric, text, text, jsonb
) to authenticated;

do $verify$
declare
  v_oid oid;
  v_secdef boolean;
  v_search_path text[];
  v_anon boolean;
  v_public boolean;
  v_authenticated boolean;
begin
  v_oid := to_regprocedure(
    'public.save_owner_booking(uuid,uuid,text,text,date,time without time zone,time without time zone,numeric,text,text,jsonb)'
  );
  if v_oid is null then
    raise exception 'Migration 05 verification failed: function signature not found.';
  end if;

  select p.prosecdef,
         coalesce(p.proconfig, array[]::text[])
    into v_secdef, v_search_path
  from pg_proc p
  where p.oid = v_oid;

  select has_function_privilege('anon', v_oid, 'EXECUTE'),
         has_function_privilege('public', v_oid, 'EXECUTE'),
         has_function_privilege('authenticated', v_oid, 'EXECUTE')
    into v_anon, v_public, v_authenticated;

  if not v_secdef
     or not ('search_path=pg_catalog, public, auth, pg_temp' = any(v_search_path))
     or v_anon or not v_authenticated then
    raise exception 'Migration 05 verification failed: SECURITY DEFINER, search_path, or execute ACL mismatch.';
  end if;
end
$verify$;

select jsonb_build_object(
  'migration', '05_owner_booking_rpc',
  'database', current_database(),
  'function', 'save_owner_booking(uuid,uuid,text,text,date,time,time,numeric,text,text,jsonb)',
  'security_definer', (select prosecdef from pg_proc where oid = to_regprocedure('public.save_owner_booking(uuid,uuid,text,text,date,time without time zone,time without time zone,numeric,text,text,jsonb)')),
  'search_path', (select proconfig from pg_proc where oid = to_regprocedure('public.save_owner_booking(uuid,uuid,text,text,date,time without time zone,time without time zone,numeric,text,text,jsonb)')),
  'anon_execute', has_function_privilege('anon', to_regprocedure('public.save_owner_booking(uuid,uuid,text,text,date,time without time zone,time without time zone,numeric,text,text,jsonb)'), 'EXECUTE'),
  'public_execute', exists (
    select 1 from pg_proc p, lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) ax
    where p.oid = to_regprocedure('public.save_owner_booking(uuid,uuid,text,text,date,time without time zone,time without time zone,numeric,text,text,jsonb)')
      and ax.grantee = 0 and ax.privilege_type = 'EXECUTE'
  ),
  'authenticated_execute', has_function_privilege('authenticated', to_regprocedure('public.save_owner_booking(uuid,uuid,text,text,date,time without time zone,time without time zone,numeric,text,text,jsonb)'), 'EXECUTE'),
  'table_grants_changed', false,
  'table_policies_changed', false,
  'storage_changed', false,
  'existing_appointment_rows_changed', false
) as migration_05_verification;

commit;
