-- Parlour Saathi / Dev only
-- Migration 01: safe public read RPCs + authenticated owner context discovery.
-- Does NOT change table grants, RLS policies, data, triggers, or Storage.
-- Target project: Parlour-Saathi-Dev (vubhtxgtyaercnjvaopx)
-- Run only in the Dev project's SQL Editor.

begin;

set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
begin
  if to_regclass('public.parlours') is null
     or to_regclass('public.organizations') is null
     or to_regclass('public.organization_members') is null
     or to_regclass('public.parlour_members') is null
     or to_regclass('public.services') is null
     or to_regclass('public.business_hours') is null
     or to_regclass('public.appointments') is null then
    raise exception 'Preflight failed: one or more required Parlour Saathi tables are missing.';
  end if;

  if not exists (select 1 from information_schema.columns where table_schema='public' and table_name='parlours' and column_name='organization_id')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='services' and column_name='is_active')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='business_hours' and column_name='day_of_week')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='appointments' and column_name='start_time')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='appointments' and column_name='end_time') then
    raise exception 'Preflight failed: required columns do not match the verified Dev schema.';
  end if;
end
$preflight$;

-- Public directory: only published branches, with a limited public field set.
create or replace function public.list_public_parlours_v2(
  p_search text default null,
  p_limit integer default 50,
  p_offset integer default 0
)
returns table (
  id uuid,
  name text,
  address text,
  area text,
  city text,
  state text,
  pincode text,
  latitude double precision,
  longitude double precision
)
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
  select
    p.id, p.name, p.address, p.area, p.city, p.state, p.pincode,
    p.latitude, p.longitude
  from public.parlours p
  left join public.organizations o on o.id = p.organization_id
  where p.status = 'published'
    and (p.organization_id is null or o.status = 'active')
    and (
      nullif(btrim(p_search), '') is null
      or p.name ilike '%' || btrim(p_search) || '%'
      or coalesce(p.area, '') ilike '%' || btrim(p_search) || '%'
      or coalesce(p.city, '') ilike '%' || btrim(p_search) || '%'
      or coalesce(p.address, '') ilike '%' || btrim(p_search) || '%'
    )
  order by p.name, p.id
  limit greatest(1, least(coalesce(p_limit, 50), 100))
  offset greatest(coalesce(p_offset, 0), 0);
$function$;

-- Public catalogue: explicit allowlist; never returns membership, customer, or WhatsApp data.
create or replace function public.get_public_parlour_catalog(p_parlour_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
  select jsonb_build_object(
    'parlour', jsonb_build_object(
      'id', p.id,
      'name', p.name,
      'description', p.description,
      'phone', p.phone,
      'address', p.address,
      'area', p.area,
      'city', p.city,
      'state', p.state,
      'pincode', p.pincode,
      'latitude', p.latitude,
      'longitude', p.longitude,
      'default_duration', p.default_duration,
      'auto_generate_slots', p.auto_generate_slots,
      'slots', p.slots,
      'logo_url', p.logo_url
    ),
    'services', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', s.id,
        'name', s.name,
        'description', s.description,
        'price', s.price,
        'duration_minutes', s.duration_minutes
      ) order by s.name, s.id)
      from public.services s
      where s.parlour_id = p.id and s.is_active is true
    ), '[]'::jsonb),
    'business_hours', coalesce((
      select jsonb_agg(jsonb_build_object(
        'day_of_week', h.day_of_week,
        'is_open', h.is_open,
        'opening_time', h.opening_time,
        'closing_time', h.closing_time,
        'break_start', h.break_start,
        'break_end', h.break_end
      ) order by h.day_of_week)
      from public.business_hours h
      where h.parlour_id = p.id
    ), '[]'::jsonb)
  )
  from public.parlours p
  left join public.organizations o on o.id = p.organization_id
  where p.id = p_parlour_id
    and p.status = 'published'
    and (p.organization_id is null or o.status = 'active');
$function$;

-- Public availability exposes intervals only. No appointment IDs, customer data, or notes.
create or replace function public.get_public_busy_slots(
  p_parlour_id uuid,
  p_booking_date date
)
returns table (start_time time without time zone, end_time time without time zone)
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
  order by a.start_time, a.end_time;
$function$;

-- Authenticated owner context discovery. This is informational only;
-- every later write RPC must re-check role and branch scope independently.
create or replace function public.get_my_owner_context()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
  with actor as (
    select auth.uid() as user_id
  ),
  active_orgs as (
    select om.organization_id, om.role, om.is_active, o.name, o.status
    from public.organization_members om
    join public.organizations o on o.id = om.organization_id
    join actor a on a.user_id = om.user_id
    where om.is_active is true
  ),
  org_payload as (
    select coalesce(jsonb_agg(
      jsonb_build_object(
        'organization_id', ao.organization_id,
        'organization_name', ao.name,
        'organization_status', ao.status,
        'role', ao.role,
        'branches', coalesce((
          select jsonb_agg(jsonb_build_object(
            'parlour_id', p.id,
            'name', p.name,
            'status', p.status,
            'branch_role', pm.role,
            'is_active_member', coalesce(pm.is_active, false)
          ) order by p.name, p.id)
          from public.parlours p
          left join public.parlour_members pm
            on pm.parlour_id = p.id
           and pm.user_id = (select user_id from actor)
           and pm.is_active is true
          where p.organization_id = ao.organization_id
        ), '[]'::jsonb)
      ) order by ao.name, ao.organization_id
    ), '[]'::jsonb) as items
    from active_orgs ao
  ),
  branch_payload as (
    select coalesce(jsonb_agg(jsonb_build_object(
      'parlour_id', p.id,
      'organization_id', p.organization_id,
      'name', p.name,
      'status', p.status,
      'role', pm.role
    ) order by p.name, p.id), '[]'::jsonb) as items
    from public.parlour_members pm
    join public.parlours p on p.id = pm.parlour_id
    join actor a on a.user_id = pm.user_id
    where pm.is_active is true
      and not exists (
        select 1 from public.organization_members om
        where om.organization_id = p.organization_id
          and om.user_id = a.user_id
          and om.is_active is true
      )
  )
  select jsonb_build_object(
    'user_id', (select user_id from actor),
    'organization_memberships', (select items from org_payload),
    'direct_branch_memberships', (select items from branch_payload)
  );
$function$;

-- Explicit execute ACLs. No table grants or RLS policies are changed here.
revoke all on function public.list_public_parlours_v2(text, integer, integer) from public, anon;
grant execute on function public.list_public_parlours_v2(text, integer, integer) to anon, authenticated;

revoke all on function public.get_public_parlour_catalog(uuid) from public, anon;
grant execute on function public.get_public_parlour_catalog(uuid) to anon, authenticated;

revoke all on function public.get_public_busy_slots(uuid, date) from public, anon;
grant execute on function public.get_public_busy_slots(uuid, date) to anon, authenticated;

revoke all on function public.get_my_owner_context() from public, anon;
grant execute on function public.get_my_owner_context() to authenticated;

comment on function public.list_public_parlours_v2(text, integer, integer)
  is 'Public, field-limited directory of published Parlour Saathi branches.';
comment on function public.get_public_parlour_catalog(uuid)
  is 'Public field-limited catalogue for a published Parlour Saathi branch.';
comment on function public.get_public_busy_slots(uuid, date)
  is 'Public busy intervals only for a published Parlour Saathi branch.';
comment on function public.get_my_owner_context()
  is 'Authenticated user organization and active branch context discovery; not an authorization substitute.';

commit;

-- One-cell verification output. A successful migration should show all four functions
-- and the expected anon/authenticated execute grants.
select jsonb_build_object(
  'database', current_database(),
  'migration', '01_safe_read_rpc_foundation',
  'functions', coalesce((
    select jsonb_agg(jsonb_build_object(
      'signature', p.oid::regprocedure::text,
      'security_definer', p.prosecdef,
      'search_path', p.proconfig,
      'anon_execute', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'authenticated_execute', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'public_execute', exists (select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) ax where ax.grantee = 0 and ax.privilege_type = 'EXECUTE')
    ) order by p.proname)
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in (
        'list_public_parlours_v2',
        'get_public_parlour_catalog',
        'get_public_busy_slots',
        'get_my_owner_context'
      )
  ), '[]'::jsonb),
  'table_policies_changed', false,
  'table_grants_changed', false,
  'storage_changed', false
)::text as migration_verification;
