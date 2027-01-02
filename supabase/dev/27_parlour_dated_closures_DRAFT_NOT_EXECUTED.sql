-- Parlour Saathi / Dev only
-- Migration 27: dated full-day and partial-day parlour closures.
-- DRAFT ONLY — NOT EXECUTED. Requires live Dev preflight and review first.
-- Additive: creates one new table, RPCs and a trigger; does not update/delete existing rows,
-- bookings, Auth users, memberships, business hours, grants on existing tables, or Storage.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
begin
  if current_database() <> 'postgres' then
    raise exception 'Unexpected database identity; stop and verify Parlour-Saathi-Dev.';
  end if;
  if to_regclass('public.parlours') is null
     or to_regclass('public.appointments') is null
     or to_regprocedure('public.has_parlour_role(uuid,text[])') is null
     or to_regprocedure('public.has_organization_role(uuid,text[])') is null then
    raise exception 'Migration 27 preflight failed: required base tables or authorization helpers are missing.';
  end if;
  if to_regclass('public.parlour_closures') is not null then
    raise exception 'Migration 27 stopped: public.parlour_closures already exists; inspect it before proceeding.';
  end if;
  if to_regprocedure('public.create_parlour_closure(uuid,date,time without time zone,time without time zone,text)') is not null
     or to_regprocedure('public.deactivate_parlour_closure(uuid,uuid)') is not null then
    raise exception 'Migration 27 stopped: one or more closure RPC signatures already exist.';
  end if;
end
$preflight$;

create table public.parlour_closures (
  id uuid primary key default gen_random_uuid(),
  parlour_id uuid not null references public.parlours(id) on delete cascade,
  closure_date date not null,
  start_time time without time zone,
  end_time time without time zone,
  reason text,
  is_active boolean not null default true,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint parlour_closures_valid_window check (
    (start_time is null and end_time is null)
    or
    (start_time is not null and end_time is not null and end_time > start_time)
  ),
  constraint parlour_closures_reason_length check (
    reason is null or length(btrim(reason)) <= 160
  )
);

create index parlour_closures_active_date_idx
  on public.parlour_closures (parlour_id, closure_date)
  where is_active is true;

alter table public.parlour_closures enable row level security;
revoke all on table public.parlour_closures from public, anon, authenticated;
-- Intentionally no browser table grants and no RLS policies.
-- All access is through narrowly scoped SECURITY DEFINER RPCs below.

create or replace function public.enforce_parlour_closure_on_appointment()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
begin
  perform 1 from public.parlours p where p.id = new.parlour_id for update;
  if new.status in ('pending', 'confirmed') then
    if exists (
      select 1
      from public.parlour_closures c
      where c.parlour_id = new.parlour_id
        and c.closure_date = new.appointment_date
        and c.is_active is true
        and (
          (c.start_time is null and c.end_time is null)
          or
          (new.start_time < c.end_time and new.end_time > c.start_time)
        )
    ) then
      raise exception 'This parlour is closed for the selected date or time. Please choose another slot.'
        using errcode = '23P01';
    end if;
  end if;
  return new;
end
$function$;

revoke all on function public.enforce_parlour_closure_on_appointment() from public, anon, authenticated;

create trigger trg_enforce_parlour_closure_on_appointment
before insert or update of parlour_id, appointment_date, start_time, end_time, status
on public.appointments
for each row execute function public.enforce_parlour_closure_on_appointment();

create or replace function public.create_parlour_closure(
  p_parlour_id uuid,
  p_closure_date date,
  p_start_time time without time zone default null,
  p_end_time time without time zone default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_org_id uuid;
  v_id uuid;
begin
  if v_uid is null then raise exception 'Authentication required.' using errcode = '28000'; end if;
  if p_parlour_id is null or p_closure_date is null then
    raise exception 'Parlour and closure date are required.' using errcode = '22004';
  end if;
  if (p_start_time is null) <> (p_end_time is null)
     or (p_start_time is not null and p_end_time <= p_start_time) then
    raise exception 'Provide both partial-closure times, with end after start; leave both empty for a full-day closure.'
      using errcode = '22023';
  end if;
  if p_closure_date < (now() at time zone 'Asia/Kolkata')::date then
    raise exception 'Past dates cannot be newly closed.' using errcode = '22023';
  end if;
  if length(btrim(coalesce(p_reason, ''))) > 160 then
    raise exception 'Closure reason is too long.' using errcode = '22023';
  end if;

  select p.organization_id into v_org_id
  from public.parlours p
  where p.id = p_parlour_id and p.status <> 'suspended'
  for update;
  if not found then raise exception 'Parlour is unavailable.'; end if;

  if not (
    public.has_parlour_role(p_parlour_id, array['owner']::text[])
    or (
      v_org_id is not null
      and public.has_organization_role(v_org_id, array['org_owner','org_admin']::text[])
    )
  ) then
    raise exception 'Only the parlour Owner or organization Owner/Admin can manage closures.' using errcode = '42501';
  end if;

  if exists (
    select 1 from public.appointments a
    where a.parlour_id = p_parlour_id
      and a.appointment_date = p_closure_date
      and a.status in ('pending', 'confirmed')
      and ((p_start_time is null and p_end_time is null)
        or (a.start_time < p_end_time and a.end_time > p_start_time))
  ) then
    raise exception 'This closure overlaps an existing pending or confirmed booking. Existing bookings have been preserved; resolve them before closing this time.' using errcode = '23P01';
  end if;

  insert into public.parlour_closures
    (parlour_id, closure_date, start_time, end_time, reason, created_by)
  values
    (p_parlour_id, p_closure_date, p_start_time, p_end_time,
     nullif(btrim(coalesce(p_reason, '')), ''), v_uid)
  returning id into v_id;

  return v_id;
end
$function$;

create or replace function public.deactivate_parlour_closure(
  p_parlour_id uuid,
  p_closure_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_org_id uuid;
  v_rows integer;
begin
  if v_uid is null then raise exception 'Authentication required.' using errcode = '28000'; end if;
  select p.organization_id into v_org_id
  from public.parlours p
  where p.id = p_parlour_id and p.status <> 'suspended';
  if not found then raise exception 'Parlour is unavailable.'; end if;

  if not (
    public.has_parlour_role(p_parlour_id, array['owner']::text[])
    or (
      v_org_id is not null
      and public.has_organization_role(v_org_id, array['org_owner','org_admin']::text[])
    )
  ) then
    raise exception 'Only the parlour Owner or organization Owner/Admin can manage closures.' using errcode = '42501';
  end if;

  update public.parlour_closures
     set is_active = false, updated_at = now()
   where id = p_closure_id and parlour_id = p_parlour_id and is_active is true;
  get diagnostics v_rows = row_count;
  return v_rows = 1;
end
$function$;

create or replace function public.list_owner_parlour_closures(p_parlour_id uuid)
returns table (
  id uuid,
  closure_date date,
  start_time time without time zone,
  end_time time without time zone,
  reason text,
  is_active boolean,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_org_id uuid;
begin
  if v_uid is null then raise exception 'Authentication required.' using errcode = '28000'; end if;
  select p.organization_id into v_org_id
  from public.parlours p
  where p.id = p_parlour_id and p.status <> 'suspended';
  if not found then raise exception 'Parlour is unavailable.'; end if;
  if not (
    public.has_parlour_role(p_parlour_id, array['owner']::text[])
    or (
      v_org_id is not null
      and public.has_organization_role(v_org_id, array['org_owner','org_admin']::text[])
    )
  ) then
    raise exception 'Only the parlour Owner or organization Owner/Admin can view closures.' using errcode = '42501';
  end if;

  return query
  select c.id, c.closure_date, c.start_time, c.end_time,
         c.reason, c.is_active, c.created_at
  from public.parlour_closures c
  where c.parlour_id = p_parlour_id
  order by c.closure_date desc, c.start_time nulls first, c.created_at desc;
end
$function$;

-- Preserve the public RPC signature and output shape; add closure intervals only.
create or replace function public.get_public_busy_slots(
  p_parlour_id uuid,
  p_booking_date date
)
returns table(start_time time without time zone, end_time time without time zone)
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
  select a.start_time, a.end_time
  from public.appointments a
  join public.parlours p on p.id = a.parlour_id
  left join public.organizations o on o.id = p.organization_id
  where a.parlour_id = p_parlour_id
    and a.appointment_date = p_booking_date
    and a.status in ('pending', 'confirmed')
    and p.status = 'published'
    and (p.organization_id is null or o.status = 'active')

  union all

  select coalesce(c.start_time, time '00:00') as start_time,
         coalesce(c.end_time, time '23:59:59.999999') as end_time
  from public.parlour_closures c
  join public.parlours p on p.id = c.parlour_id
  left join public.organizations o on o.id = p.organization_id
  where c.parlour_id = p_parlour_id
    and c.closure_date = p_booking_date
    and c.is_active is true
    and p.status = 'published'
    and (p.organization_id is null or o.status = 'active')
  order by 1, 2;
$function$;

revoke all on function public.create_parlour_closure(uuid,date,time without time zone,time without time zone,text) from public, anon;
revoke all on function public.deactivate_parlour_closure(uuid,uuid) from public, anon;
revoke all on function public.list_owner_parlour_closures(uuid) from public, anon;
revoke all on function public.get_public_busy_slots(uuid,date) from public;

grant execute on function public.create_parlour_closure(uuid,date,time without time zone,time without time zone,text) to authenticated;
grant execute on function public.deactivate_parlour_closure(uuid,uuid) to authenticated;
grant execute on function public.list_owner_parlour_closures(uuid) to authenticated;
grant execute on function public.get_public_busy_slots(uuid,date) to anon, authenticated;

comment on table public.parlour_closures is
  'Parlour-scoped one-off full-day or partial-day closures; accessed only through authorized RPCs.';
comment on function public.create_parlour_closure(uuid,date,time without time zone,time without time zone,text) is
  'Creates a dated closure after verifying active Owner or organization Owner/Admin membership.';
comment on function public.deactivate_parlour_closure(uuid,uuid) is
  'Deactivates a closure after verifying active Owner or organization Owner/Admin membership.';
comment on function public.list_owner_parlour_closures(uuid) is
  'Lists closures only for an authorized Owner or organization Owner/Admin.';

do $verify$
begin
  if not (select relrowsecurity from pg_class where oid='public.parlour_closures'::regclass) then
    raise exception 'Migration 27 verification failed: RLS is not enabled.';
  end if;
  if has_table_privilege('anon','public.parlour_closures','SELECT')
     or has_table_privilege('authenticated','public.parlour_closures','SELECT')
     or has_table_privilege('anon','public.parlour_closures','INSERT')
     or has_table_privilege('authenticated','public.parlour_closures','INSERT') then
    raise exception 'Migration 27 verification failed: direct browser table grants unexpectedly exist.';
  end if;
  if has_function_privilege('anon','public.create_parlour_closure(uuid,date,time without time zone,time without time zone,text)','EXECUTE')
     or has_function_privilege('anon','public.deactivate_parlour_closure(uuid,uuid)','EXECUTE')
     or has_function_privilege('anon','public.list_owner_parlour_closures(uuid)','EXECUTE')
     or has_function_privilege('public','public.create_parlour_closure(uuid,date,time without time zone,time without time zone,text)','EXECUTE')
     or has_function_privilege('public','public.deactivate_parlour_closure(uuid,uuid)','EXECUTE')
     or has_function_privilege('public','public.list_owner_parlour_closures(uuid)','EXECUTE') then
    raise exception 'Migration 27 verification failed: owner closure RPC browser/PUBLIC grants are too broad.';
  end if;
  if not has_function_privilege('authenticated','public.create_parlour_closure(uuid,date,time without time zone,time without time zone,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.deactivate_parlour_closure(uuid,uuid)','EXECUTE')
     or not has_function_privilege('authenticated','public.list_owner_parlour_closures(uuid)','EXECUTE')
     or not has_function_privilege('anon','public.get_public_busy_slots(uuid,date)','EXECUTE')
     or not has_function_privilege('authenticated','public.get_public_busy_slots(uuid,date)','EXECUTE') then
    raise exception 'Migration 27 verification failed: expected RPC grants are missing.';
  end if;
end
$verify$;

commit;

select jsonb_build_object(
  'database', current_database(),
  'migration', '27_parlour_dated_closures',
  'migration_file_is_draft_only', true,
  'table_exists', to_regclass('public.parlour_closures') is not null,
  'rls_enabled', (select relrowsecurity from pg_class where oid='public.parlour_closures'::regclass),
  'existing_appointments_updated', false,
  'existing_bookings_preserved', true,
  'owner_rpcs', jsonb_build_object(
    'create', to_regprocedure('public.create_parlour_closure(uuid,date,time without time zone,time without time zone,text)') is not null,
    'deactivate', to_regprocedure('public.deactivate_parlour_closure(uuid,uuid)') is not null,
    'list', to_regprocedure('public.list_owner_parlour_closures(uuid)') is not null
  ),
  'appointment_closure_trigger', exists (
    select 1 from pg_trigger
    where tgrelid='public.appointments'::regclass
      and tgname='trg_enforce_parlour_closure_on_appointment'
      and not tgisinternal
  )
) as migration_27_verification;
