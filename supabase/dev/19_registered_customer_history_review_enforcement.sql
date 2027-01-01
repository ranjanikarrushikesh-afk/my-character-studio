-- Parlour Saathi / Dev only
-- Migration 19: enforce registered Customer capability for history, cancellation and review submission.
-- Depends on Migration 17 customer_accounts. Migration 18 separately protects new bookings.
-- Preserves existing appointment/review ownership rules and function signatures.
-- No existing rows, table grants, RLS policies or Storage objects are changed.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
begin
  if to_regclass('public.customer_accounts') is null
     or to_regclass('public.appointments') is null
     or to_regclass('public.customers') is null
     or to_regclass('public.reviews') is null then
    raise exception 'Migration 19 preflight failed: customer registry, booking or review tables are missing.';
  end if;
  if to_regprocedure('public.get_my_customer_appointments(integer,integer)') is null
     or to_regprocedure('public.cancel_customer_booking(uuid)') is null
     or to_regprocedure('public.submit_customer_review(uuid,uuid,integer,text)') is null then
    raise exception 'Migration 19 preflight failed: expected Customer RPC signatures are missing.';
  end if;
  if not exists (select 1 from information_schema.columns where table_schema='public' and table_name='customer_accounts' and column_name='user_id')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='appointments' and column_name='customer_user_id')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='customers' and column_name='user_id') then
    raise exception 'Migration 19 preflight failed: Customer identity columns do not match the audited Dev schema.';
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
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_user_id uuid := v_user_id;
begin
  if v_user_id is null then
    raise exception 'Authentication required.' using errcode = '28000';
  end if;
  if not exists (select 1 from public.customer_accounts ca where ca.user_id = v_user_id) then
    raise exception 'Complete Customer account registration before viewing bookings.' using errcode = '42501';
  end if;
  return query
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
  where v_user_id is not null
    and (
      a.customer_user_id = v_user_id
      or exists (
        select 1 from public.customers c
        where c.id = a.customer_id
          and c.parlour_id = a.parlour_id
          and c.user_id = v_user_id
      )
    )
  order by a.appointment_date desc, a.start_time desc, a.id
  limit greatest(1, least(coalesce(p_limit, 100), 200))
  offset greatest(coalesce(p_offset, 0), 0);
$function$
end;
$function$;

create or replace function public.cancel_customer_booking(p_appointment_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_user_id uuid := v_user_id;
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
  if not exists (select 1 from public.customer_accounts ca where ca.user_id = v_user_id) then
    raise exception 'Complete Customer account registration before cancelling bookings.' using errcode = '42501';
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

create or replace function public.submit_customer_review(
  p_parlour_id uuid,
  p_appointment_id uuid,
  p_rating integer,
  p_comment text default null
)
returns table (
  id uuid,
  parlour_id uuid,
  appointment_id uuid,
  customer_user_id uuid,
  rating integer,
  comment text,
  is_approved boolean,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_user_id uuid := auth.uid();
  v_review public.reviews%rowtype;
  v_owns_appointment boolean;
begin
  if v_user_id is null then
    raise exception 'Authentication required.' using errcode = '28000';
  end if;
  if not exists (select 1 from public.customer_accounts ca where ca.user_id = v_user_id) then
    raise exception 'Complete Customer account registration before submitting a review.' using errcode = '42501';
  end if;
  if p_parlour_id is null or p_appointment_id is null then
    raise exception 'Parlour and appointment are required.' using errcode = '22004';
  end if;
  if p_rating is null or p_rating < 1 or p_rating > 5 then
    raise exception 'Rating must be between 1 and 5.' using errcode = '22023';
  end if;
  if length(coalesce(p_comment, '')) > 2000 then
    raise exception 'Review comment is too long.' using errcode = '22023';
  end if;

  select exists (
    select 1
    from public.appointments a
    left join public.customers c
      on c.id = a.customer_id and c.parlour_id = a.parlour_id
    where a.id = p_appointment_id
      and a.parlour_id = p_parlour_id
      and a.status = 'completed'
      and (a.customer_user_id = v_user_id or c.user_id = v_user_id)
  ) into v_owns_appointment;

  if not v_owns_appointment then
    raise exception 'Only the customer of a completed appointment can review it.' using errcode = '42501';
  end if;

  insert into public.reviews (
    parlour_id, appointment_id, customer_user_id, rating, comment, is_approved
  ) values (
    p_parlour_id, p_appointment_id, v_user_id, p_rating,
    nullif(btrim(coalesce(p_comment, '')), ''), false
  )
  returning * into v_review;

  return query
    select v_review.id, v_review.parlour_id, v_review.appointment_id,
           v_review.customer_user_id, v_review.rating, v_review.comment,
           v_review.is_approved, v_review.created_at;
exception
  when unique_violation then
    raise exception 'DUPLICATE_REVIEW' using errcode = '23505';
end;
$function$;

revoke all on function public.get_my_customer_appointments(integer,integer) from public, anon, authenticated;
grant execute on function public.get_my_customer_appointments(integer,integer) to authenticated;
revoke all on function public.cancel_customer_booking(uuid) from public, anon, authenticated;
grant execute on function public.cancel_customer_booking(uuid) to authenticated;
revoke all on function public.submit_customer_review(uuid,uuid,integer,text) from public, anon, authenticated;
grant execute on function public.submit_customer_review(uuid,uuid,integer,text) to authenticated;

do $verify$
declare
  v_history text;
  v_cancel text;
  v_review text;
begin
  select pg_get_functiondef(to_regprocedure('public.get_my_customer_appointments(integer,integer)')) into v_history;
  select pg_get_functiondef(to_regprocedure('public.cancel_customer_booking(uuid)')) into v_cancel;
  select pg_get_functiondef(to_regprocedure('public.submit_customer_review(uuid,uuid,integer,text)')) into v_review;
  if position('customer_accounts' in v_history)=0
     or position('Complete Customer account registration before viewing bookings.' in v_history)=0
     or position('customer_accounts' in v_cancel)=0
     or position('Complete Customer account registration before cancelling bookings.' in v_cancel)=0
     or position('customer_accounts' in v_review)=0
     or position('Complete Customer account registration before submitting a review.' in v_review)=0 then
    raise exception 'Migration 19 verification failed: one or more Customer RPC registration gates are missing.';
  end if;
  if has_function_privilege('anon','public.get_my_customer_appointments(integer,integer)','EXECUTE')
     or has_function_privilege('anon','public.cancel_customer_booking(uuid)','EXECUTE')
     or has_function_privilege('anon','public.submit_customer_review(uuid,uuid,integer,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.get_my_customer_appointments(integer,integer)','EXECUTE')
     or not has_function_privilege('authenticated','public.cancel_customer_booking(uuid)','EXECUTE')
     or not has_function_privilege('authenticated','public.submit_customer_review(uuid,uuid,integer,text)','EXECUTE') then
    raise exception 'Migration 19 verification failed: Customer RPC execute grants are incorrect.';
  end if;
  if position('a.customer_user_id = v_user_id' in v_history)=0
     or position('c.user_id = v_user_id' in v_history)=0
     or position('a.customer_user_id = v_user_id' in v_cancel)=0
     or position('c.user_id = v_user_id' in v_cancel)=0
     or position('a.status = ''completed''' in v_review)=0
     or position('is_approved' in v_review)=0 then
    raise exception 'Migration 19 verification failed: original ownership or moderation protections were not preserved.';
  end if;
end
$verify$;

select jsonb_build_object(
  'migration','19_registered_customer_history_cancel_review_enforcement',
  'database',current_database(),
  'registered_customer_gate',true,
  'history_ownership_preserved',true,
  'cancellation_rules_preserved',true,
  'review_ownership_and_moderation_preserved',true,
  'existing_rows_changed',false,
  'table_grants_changed',false,
  'table_policies_changed',false,
  'storage_changed',false
)::text as migration_19_verification;

commit;
