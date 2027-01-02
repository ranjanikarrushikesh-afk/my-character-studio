-- Migration 21: Optional cancellation reasons for customer and parlour-side cancellation.
-- Apply after Migration 17 in the Dev project. Compatible with later Migrations 18 and 19; keep the two-argument RPC intact.
alter table public.appointments
  add column if not exists cancellation_reason text;

alter table public.appointments
  drop constraint if exists appointments_cancellation_reason_length_check;
alter table public.appointments
  add constraint appointments_cancellation_reason_length_check
  check (cancellation_reason is null or length(cancellation_reason) <= 500);

create or replace function public.cancel_customer_booking(
  p_appointment_id uuid,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_user_id uuid := auth.uid();
  v_appointment public.appointments%rowtype;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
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
  if length(coalesce(v_reason, '')) > 500 then
    raise exception 'Cancellation reason is too long.' using errcode = '22023';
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
  set status = 'cancelled',
      cancellation_reason = v_reason
  where id = v_appointment.id
  returning * into v_appointment;

  return jsonb_build_object(
    'appointment_id', v_appointment.id,
    'status', v_appointment.status,
    'cancellation_reason', v_appointment.cancellation_reason,
    'cancelled', true
  );
end;
$function$;

-- Keep the legacy one-argument customer RPC safe for any older client still calling it.
create or replace function public.cancel_customer_booking(p_appointment_id uuid)
returns jsonb
language sql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
  select public.cancel_customer_booking(p_appointment_id, null::text);
$function$;

create or replace function public.cancel_owner_booking(
  p_parlour_id uuid,
  p_appointment_id uuid,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_user_id uuid := auth.uid();
  v_org_id uuid;
  v_appointment public.appointments%rowtype;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if v_user_id is null then
    raise exception 'Authentication required.' using errcode = '28000';
  end if;
  if p_parlour_id is null or p_appointment_id is null then
    raise exception 'Parlour and appointment are required.' using errcode = '22004';
  end if;
  if length(coalesce(v_reason, '')) > 500 then
    raise exception 'Cancellation reason is too long.' using errcode = '22023';
  end if;

  select p.organization_id into v_org_id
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
    raise exception 'You do not have permission to cancel bookings for this parlour.' using errcode = '42501';
  end if;

  select a.* into v_appointment
  from public.appointments a
  where a.id = p_appointment_id
    and a.parlour_id = p_parlour_id
  for update;

  if not found then
    raise exception 'Appointment not found in this parlour.' using errcode = '42501';
  end if;
  if v_appointment.status not in ('pending','confirmed') then
    raise exception 'Only pending or confirmed appointments can be cancelled.' using errcode = '22023';
  end if;

  update public.appointments
  set status = 'cancelled',
      cancellation_reason = v_reason
  where id = v_appointment.id
  returning * into v_appointment;

  return jsonb_build_object(
    'appointment_id', v_appointment.id,
    'status', v_appointment.status,
    'cancellation_reason', v_appointment.cancellation_reason,
    'cancelled', true
  );
end;
$function$;

revoke all on function public.cancel_customer_booking(uuid, text) from public, anon;
revoke all on function public.cancel_customer_booking(uuid) from public, anon;
revoke all on function public.cancel_owner_booking(uuid, uuid, text) from public, anon;
grant execute on function public.cancel_customer_booking(uuid, text) to authenticated;
grant execute on function public.cancel_customer_booking(uuid) to authenticated;
grant execute on function public.cancel_owner_booking(uuid, uuid, text) to authenticated;

comment on function public.cancel_customer_booking(uuid, text)
  is 'Allows a registered customer to cancel their own eligible future booking with an optional reason.';
comment on function public.cancel_owner_booking(uuid, uuid, text)
  is 'Allows an authorized parlour owner, manager, receptionist or organization admin to cancel a booking with an optional reason.';
