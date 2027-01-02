-- Parlour Saathi Dev: Migration 27 read-only security and availability audit
-- Run ONLY in the Parlour-Saathi-Dev project. This is one SELECT; it performs no writes.
WITH
closure_table AS (
  SELECT c.oid, c.relrowsecurity, c.relforcerowsecurity
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname = 'parlour_closures' AND c.relkind = 'r'
),
functions AS (
  SELECT p.oid, n.nspname AS schema_name, p.proname, pg_get_function_identity_arguments(p.oid) AS identity_args,
         pg_get_functiondef(p.oid) AS definition, p.prosecdef AS security_definer,
         pg_get_userbyid(p.proowner) AS owner_name, p.proconfig,
         has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
         has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
         EXISTS (
           SELECT 1 FROM aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a
           WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
         ) AS public_execute
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND (
      p.proname IN ('has_parlour_role','has_organization_role','create_parlour_closure',
                    'deactivate_parlour_closure','list_owner_parlour_closures','get_public_busy_slots')
    )
),
trigger_info AS (
  SELECT t.tgname, t.tgenabled, pg_get_triggerdef(t.oid) AS trigger_definition,
         p.proname AS trigger_function, pg_get_functiondef(p.oid) AS trigger_function_definition
  FROM pg_trigger t
  JOIN pg_class c ON c.oid = t.tgrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace
  JOIN pg_proc p ON p.oid = t.tgfoid
  WHERE n.nspname = 'public' AND c.relname = 'appointments' AND NOT t.tgisinternal
),
role_counts AS (
  SELECT 'parlour_members' AS source, COALESCE(jsonb_agg(jsonb_build_object('role', role, 'active_count', active_count, 'inactive_count', inactive_count)), '[]'::jsonb) AS roles
  FROM (SELECT role, count(*) FILTER (WHERE is_active) AS active_count,
               count(*) FILTER (WHERE NOT is_active) AS inactive_count
        FROM public.parlour_members GROUP BY role) x
  UNION ALL
  SELECT 'organization_members', COALESCE(jsonb_agg(jsonb_build_object('role', role, 'active_count', active_count, 'inactive_count', inactive_count)), '[]'::jsonb)
  FROM (SELECT role, count(*) FILTER (WHERE is_active) AS active_count,
               count(*) FILTER (WHERE NOT is_active) AS inactive_count
        FROM public.organization_members GROUP BY role) y
)
SELECT jsonb_build_object(
  'audit', 'migration_27_read_only_security_availability',
  'database', current_database(),
  'server_time', now(),
  'closure_table', jsonb_build_object(
    'exists', EXISTS (SELECT 1 FROM closure_table),
    'rls_enabled', (SELECT relrowsecurity FROM closure_table),
    'force_rls', (SELECT relforcerowsecurity FROM closure_table),
    'anon_select', has_table_privilege('anon', 'public.parlour_closures', 'SELECT'),
    'anon_insert', has_table_privilege('anon', 'public.parlour_closures', 'INSERT'),
    'anon_update', has_table_privilege('anon', 'public.parlour_closures', 'UPDATE'),
    'anon_delete', has_table_privilege('anon', 'public.parlour_closures', 'DELETE'),
    'authenticated_select', has_table_privilege('authenticated', 'public.parlour_closures', 'SELECT'),
    'authenticated_insert', has_table_privilege('authenticated', 'public.parlour_closures', 'INSERT'),
    'authenticated_update', has_table_privilege('authenticated', 'public.parlour_closures', 'UPDATE'),
    'authenticated_delete', has_table_privilege('authenticated', 'public.parlour_closures', 'DELETE'),
    'total_rows', (SELECT count(*) FROM public.parlour_closures),
    'active_rows', (SELECT count(*) FROM public.parlour_closures WHERE is_active)
  ),
  'authorization_role_counts', (SELECT jsonb_object_agg(source, roles) FROM role_counts),
  'functions', COALESCE((SELECT jsonb_agg(jsonb_build_object(
      'name', schema_name || '.' || proname || '(' || identity_args || ')',
      'security_definer', security_definer, 'owner', owner_name, 'search_path_config', proconfig,
      'anon_execute', anon_execute, 'authenticated_execute', authenticated_execute,
      'public_execute', public_execute, 'definition', definition
    ) ORDER BY proname, identity_args) FROM functions), '[]'::jsonb),
  'appointment_triggers', COALESCE((SELECT jsonb_agg(jsonb_build_object(
      'name', tgname, 'enabled_mode', tgenabled, 'definition', trigger_definition,
      'function', trigger_function, 'function_definition', trigger_function_definition
    ) ORDER BY tgname) FROM trigger_info), '[]'::jsonb),
  'appointment_overlap_constraint', EXISTS (
    SELECT 1 FROM pg_constraint c JOIN pg_class t ON t.oid = c.conrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
    WHERE n.nspname = 'public' AND t.relname = 'appointments'
      AND c.conname = 'appointments_no_overlapping_bookings'
  ),
  'appointment_status_counts', (SELECT jsonb_build_object(
    'pending', count(*) FILTER (WHERE status = 'pending'),
    'confirmed', count(*) FILTER (WHERE status = 'confirmed'),
    'completed', count(*) FILTER (WHERE status = 'completed'),
    'cancelled', count(*) FILTER (WHERE status = 'cancelled'),
    'expired', count(*) FILTER (WHERE status = 'expired')
  ) FROM public.appointments),
  'busy_slots_rpc', (SELECT jsonb_build_object(
    'exists', true, 'definition', definition, 'security_definer', security_definer,
    'owner', owner_name, 'search_path_config', proconfig,
    'anon_execute', anon_execute, 'authenticated_execute', authenticated_execute,
    'public_execute', public_execute,
    'references_closure_table', position('parlour_closures' in definition) > 0
  ) FROM functions WHERE proname = 'get_public_busy_slots' LIMIT 1)
) AS migration_27_audit_result;