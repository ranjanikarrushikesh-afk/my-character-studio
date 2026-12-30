-- Parlour Saathi / Dev only
-- Migration 03: customer appointment history and safe self-cancellation.
-- No table grants, RLS policies, Storage objects, or existing appointment rows are changed.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
begin
  if to_regclass('public.appointments') is null
     or to_regclass('public.customers') is null
     or to_regclass('public.parlours') is null
     or to_regclass('public.appointment_services') is null
     or to_regclass('public.services') is null then
    raise exception 'Preflight failed: one or more required booking tables are missing.';
  end if;
  if not exists (select 1 from information_schema.columns where table_schema='public' and table_name='appointments' and column_name='customer_user_id')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='customers' and column_name='user_id')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='appointments' and column_name='appointment_date')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='appointment_services' and column_name='service_price') then
    raise exception 'Preflight failed: booking ownership or snapshot columns differ from the audited Dev schema.';
  end if;
end
$preflight$;

create or replace function public.get_my_customer_appointments(
  p_limit integer default 100,
  p_offset integer default 0
)
returns table (
  appointment_id uuid,
  parlour_id uuid,
  parlour_name text,
  appointment_date date,
  start_time time,
  end_time time,
  total_amount numeric,
  status text,
  notes text,
  services jsonb
)
language sql
stable
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
  select
    a.id as appointment_id,
    a.parlour_id,
    p.name as parlour_name,
    a.appointment_date,
    a.start_time,
    a.end_time,
    a.total_amount,
    a.status,
    a.notes,
    coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'service_id', aps.service_id,
          'name', coalesce(s.name, 'Service'),
          'service_price', aps.service_price,
          'duration_minutes', aps.duration_minutes
        ) order by s.name, aps.service_id
      )
      from public.appointment_services aps
      left join public.services s
        on s.id = aps.service_id and s.parlour_id = a.parlour_id
      where aps.appointment_id = a.id
    ), '[]'::jsonb) as services
  from public.appointments a
  join public.parlours p on p.id = a.parlour_id
  where auth.uid() is not null
    and (
      a.customer_user_id = auth.uid()
      or exists (
        select 1 from public.customers c
        where c.id = a.customer_id
          and c.parlour_id = a.parlour_id
          and c.user_id = auth.uid()
      )
    )
  order by a.appointment_date desc, a.start_time desc, a.id
  limit greatest(1, least(coalesce(p_limit, 100), 200))
  offset greatest(coalesce(p_offset, 0), 0);
$function$;

create or replace function public.cancel_customer_booking(p_appointment_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_user_id uuid := auth.uid();
  v_appointment public.appointments%rowtype;
  v_now_local timestamp without time zone := now() at time zone 'Asia/Kolkata';
begin
  if v_user_id is null then
    raise exception 'Authentication required.' using errcode = '28000';
  end if;
  if p_appointment_id is null then
    raise exception 'Appointment is required.' using errcode = '22004';
  end if;

  select a.* into v_appointment
  from public.appointments a
  where a.id = p_appointment_id
    and (
      a.customer_user_id = v_user_id
      or exists (
        select 1 from public.customers c
        where c.id = a.customer_id
          and c.parlour_id = a.parlour_id
          and c.user_id = v_user_id
      )
    )
  for update;

  if not found then
    raise exception 'Appointment not found for this customer.' using errcode = '42501';
  end if;

  if v_appointment.status not in ('pending', 'confirmed') then
    raise exception 'Only pending or confirmed appointments can be cancelled.' using errcode = '22023';
  end if;

  if v_appointment.appointment_date < v_now_local::date
     or (v_appointment.appointment_date = v_now_local::date
         and v_appointment.start_time <= v_now_local::time) then
    raise exception 'Past or already-started appointments cannot be cancelled.' using errcode = '22023';
  end if;

  update public.appointments
  set status = 'cancelled'
  where id = v_appointment.id
  returning * into v_appointment;

  return jsonb_build_object(
    'appointment_id', v_appointment.id,
    'status', v_appointment.status,
    'cancelled', true
  );
end;
$function$;

revoke all on function public.get_my_customer_appointments(integer, integer) from public, anon;
grant execute on function public.get_my_customer_appointments(integer, integer) to authenticated;

revoke all on function public.cancel_customer_booking(uuid) from public, anon;
grant execute on function public.cancel_customer_booking(uuid) to authenticated;

comment on function public.get_my_customer_appointments(integer, integer)
  is 'Returns only the authenticated customer own appointments with service snapshots.';
comment on function public.cancel_customer_booking(uuid)
  is 'Allows a customer to cancel only their own future pending/confirmed appointment in India local time.';

commit;

select jsonb_build_object(
  'database', current_database(),
  'migration', '03_customer_history_cancel_rpc',
  'functions', coalesce((
    select jsonb_agg(jsonb_build_object(
      'signature', p.oid::regprocedure::text,
      'security_definer', p.prosecdef,
      'search_path', p.proconfig,
      'anon_execute', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'authenticated_execute', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'public_execute', exists (
        select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) ax
        where ax.grantee = 0 and ax.privilege_type = 'EXECUTE'
      )
    ) order by p.proname)
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname='public'
      and p.proname in ('get_my_customer_appointments','cancel_customer_booking')
  ), '[]'::jsonb),
  'appointment_rows_changed', false,
  'table_policies_changed', false,
  'table_grants_changed', false,
  'storage_changed', false
)::text as migration_verification;
