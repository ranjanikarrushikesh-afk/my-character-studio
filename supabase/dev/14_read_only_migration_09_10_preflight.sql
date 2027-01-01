-- Parlour Saathi / Dev only
-- Migration 14: read-only live preflight for pending Migrations 09 and 10.
-- Run in Parlour-Saathi-Dev SQL Editor only.
-- This query performs no INSERT, UPDATE, DELETE, DDL, grant, or policy changes.
-- Output is one JSON cell so it can be copied back in one message.

select jsonb_build_object(
  'database', current_database(),
  'read_only', true,
  'migration_09', jsonb_build_object(
    'dashboard_rpc', coalesce((
      select jsonb_build_object(
        'present', true,
        'owner', r.rolname,
        'return_type', pg_get_function_result(p.oid),
        'security_definer', p.prosecdef,
        'search_path', p.proconfig,
        'anon_execute', has_function_privilege('anon',p.oid,'EXECUTE'),
        'authenticated_execute', has_function_privilege('authenticated',p.oid,'EXECUTE'),
        'service_role_execute', has_function_privilege('service_role',p.oid,'EXECUTE'),
        'public_execute', exists (
          select 1 from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) ax
          where ax.grantee=0 and ax.privilege_type='EXECUTE'
        )
      )
      from pg_proc p join pg_roles r on r.oid=p.proowner
      where p.oid=to_regprocedure('public.get_owner_parlour_data(uuid)')
    ),jsonb_build_object('present',false)),
    'role_helpers_present', jsonb_build_object(
      'has_parlour_role',to_regprocedure('public.has_parlour_role(uuid,text[])') is not null,
      'has_organization_role',to_regprocedure('public.has_organization_role(uuid,text[])') is not null
    )
  ),
  'migration_10', jsonb_build_object(
    'customer_booking_rpc', coalesce((
      select jsonb_build_object(
        'present', true,
        'owner', r.rolname,
        'return_type', pg_get_function_result(p.oid),
        'security_definer', p.prosecdef,
        'search_path', p.proconfig,
        'anon_execute', has_function_privilege('anon',p.oid,'EXECUTE'),
        'authenticated_execute', has_function_privilege('authenticated',p.oid,'EXECUTE'),
        'service_role_execute', has_function_privilege('service_role',p.oid,'EXECUTE'),
        'public_execute', exists (
          select 1 from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) ax
          where ax.grantee=0 and ax.privilege_type='EXECUTE'
        )
      )
      from pg_proc p join pg_roles r on r.oid=p.proowner
      where p.oid=to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)')
    ),jsonb_build_object('present',false)),
    'overlap_constraint', coalesce((
      select jsonb_build_object(
        'present',true,
        'validated',c.convalidated,
        'type',c.contype,
        'definition',pg_get_constraintdef(c.oid)
      )
      from pg_constraint c
      where c.conrelid=to_regclass('public.appointments')
        and c.conname='appointments_no_overlapping_bookings'
    ),jsonb_build_object('present',false)),
    'slot_parser_existing', to_regprocedure('public.try_parse_booking_slot(text)') is not null,
    'slot_columns', jsonb_build_object(
      'default_duration_integer',exists(select 1 from information_schema.columns where table_schema='public' and table_name='parlours' and column_name='default_duration' and data_type in ('smallint','integer','bigint')),
      'auto_generate_slots_boolean',exists(select 1 from information_schema.columns where table_schema='public' and table_name='parlours' and column_name='auto_generate_slots' and data_type='boolean'),
      'slots_jsonb',exists(select 1 from information_schema.columns where table_schema='public' and table_name='parlours' and column_name='slots' and data_type='jsonb')
    )
  )
)::text as migration_09_10_read_only_preflight;
