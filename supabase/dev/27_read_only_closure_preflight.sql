-- Parlour Saathi / Dev only — Migration 27 READ-ONLY PREFLIGHT
-- Run in Parlour-Saathi-Dev SQL Editor only. No writes or DDL.
-- Copy the single JSON cell back for review before considering the draft migration.

select jsonb_pretty(jsonb_build_object(
  'database', current_database(),
  'read_only', true,
  'expected_project', 'Parlour-Saathi-Dev',
  'closure_table_already_exists', to_regclass('public.parlour_closures') is not null,
  'required_tables', jsonb_build_object(
    'parlours', to_regclass('public.parlours') is not null,
    'appointments', to_regclass('public.appointments') is not null,
    'organizations', to_regclass('public.organizations') is not null,
    'parlour_members', to_regclass('public.parlour_members') is not null,
    'organization_members', to_regclass('public.organization_members') is not null
  ),
  'authorization_helpers', jsonb_build_object(
    'has_parlour_role', to_regprocedure('public.has_parlour_role(uuid,text[])') is not null,
    'has_organization_role', to_regprocedure('public.has_organization_role(uuid,text[])') is not null
  ),
  'existing_appointment_trigger_names', coalesce((
    select jsonb_agg(t.tgname order by t.tgname)
    from pg_trigger t
    where t.tgrelid='public.appointments'::regclass and not t.tgisinternal
  ), '[]'::jsonb),
  'appointment_overlap_constraint', exists (
    select 1 from pg_constraint c
    where c.conrelid='public.appointments'::regclass
      and c.conname='appointments_no_overlapping_bookings'
      and c.contype='x'
  ),
  'parlour_member_role_values', coalesce((
    select jsonb_agg(distinct role order by role)
    from public.parlour_members
  ), '[]'::jsonb),
  'organization_member_role_values', coalesce((
    select jsonb_agg(distinct role order by role)
    from public.organization_members
  ), '[]'::jsonb),
  'existing_confirmed_or_pending_bookings', (
    select count(*) from public.appointments where status in ('pending','confirmed')
  ),
  'current_booking_rpc_search_path', (
    select p.proconfig from pg_proc p
    where p.oid=to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)')
  ),
  'current_busy_slots_rpc_search_path', (
    select p.proconfig from pg_proc p
    where p.oid=to_regprocedure('public.get_public_busy_slots(uuid,date)')
  ),
  'table_default_browser_privileges', jsonb_build_object(
    'anon_select', has_table_privilege('anon','public.appointments','SELECT'),
    'authenticated_select', has_table_privilege('authenticated','public.appointments','SELECT')
  )
)) as migration_27_read_only_preflight;
