-- Parlour Saathi Dev: compact Migration 27 audit. READ ONLY: one SELECT, no writes.
WITH f AS (
 SELECT p.oid,p.proname,pg_get_function_identity_arguments(p.oid) args,
        regexp_replace(pg_get_functiondef(p.oid),'[[:space:]]+',' ','g') definition,
        p.prosecdef secdef,pg_get_userbyid(p.proowner) owner_name,p.proconfig,
        has_function_privilege('anon',p.oid,'EXECUTE') anon_exec,
        has_function_privilege('authenticated',p.oid,'EXECUTE') auth_exec,
        EXISTS(SELECT 1 FROM aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) a
               WHERE a.grantee=0 AND a.privilege_type='EXECUTE') public_exec
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname IN
 ('has_parlour_role','has_organization_role','create_parlour_closure',
  'deactivate_parlour_closure','list_owner_parlour_closures','get_public_busy_slots')
),
tr AS (
 SELECT jsonb_agg(jsonb_build_object('name',t.tgname,'enabled',t.tgenabled,
 'trigger',pg_get_triggerdef(t.oid),
 'function',regexp_replace(pg_get_functiondef(p.oid),'[[:space:]]+',' ','g')) ORDER BY t.tgname) j
 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
 JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_proc p ON p.oid=t.tgfoid
 WHERE n.nspname='public' AND c.relname='appointments' AND NOT t.tgisinternal
),
roles AS (
 SELECT jsonb_object_agg(src,vals) j FROM (
  SELECT 'parlour_members' src,COALESCE(jsonb_agg(jsonb_build_object('role',role,'active',ac,'inactive',ic)),'[]'::jsonb) vals
  FROM (SELECT role,count(*) FILTER(WHERE is_active) ac,count(*) FILTER(WHERE NOT is_active) ic FROM public.parlour_members GROUP BY role) q
  UNION ALL
  SELECT 'organization_members',COALESCE(jsonb_agg(jsonb_build_object('role',role,'active',ac,'inactive',ic)),'[]'::jsonb)
  FROM (SELECT role,count(*) FILTER(WHERE is_active) ac,count(*) FILTER(WHERE NOT is_active) ic FROM public.organization_members GROUP BY role) q
 ) x
)
SELECT jsonb_build_object(
 'audit','migration_27_compact_read_only','database',current_database(),
 'closure_table',jsonb_build_object(
  'exists',to_regclass('public.parlour_closures') IS NOT NULL,
  'rls',c.relrowsecurity,'force_rls',c.relforcerowsecurity,
  'anon_privileges',jsonb_build_object('select',has_table_privilege('anon','public.parlour_closures','SELECT'),'insert',has_table_privilege('anon','public.parlour_closures','INSERT'),'update',has_table_privilege('anon','public.parlour_closures','UPDATE'),'delete',has_table_privilege('anon','public.parlour_closures','DELETE')),
  'authenticated_privileges',jsonb_build_object('select',has_table_privilege('authenticated','public.parlour_closures','SELECT'),'insert',has_table_privilege('authenticated','public.parlour_closures','INSERT'),'update',has_table_privilege('authenticated','public.parlour_closures','UPDATE'),'delete',has_table_privilege('authenticated','public.parlour_closures','DELETE')),
  'rows',(SELECT count(*) FROM public.parlour_closures),'active_rows',(SELECT count(*) FROM public.parlour_closures WHERE is_active)
 ),
 'membership_role_counts',(SELECT j FROM roles),
 'functions',(SELECT jsonb_agg(jsonb_build_object('name',proname||'('||args||')','owner',owner_name,'security_definer',secdef,'search_path',proconfig,'anon_execute',anon_exec,'authenticated_execute',auth_exec,'public_execute',public_exec,'definition',definition) ORDER BY proname,args) FROM f),
 'appointment_triggers',(SELECT j FROM tr),
 'overlap_constraint',EXISTS(SELECT 1 FROM pg_constraint WHERE conname='appointments_no_overlapping_bookings'),
 'appointment_status_counts',(SELECT jsonb_build_object('pending',count(*) FILTER(WHERE status='pending'),'confirmed',count(*) FILTER(WHERE status='confirmed'),'completed',count(*) FILTER(WHERE status='completed'),'cancelled',count(*) FILTER(WHERE status='cancelled'),'expired',count(*) FILTER(WHERE status='expired')) FROM public.appointments)
) AS migration_27_compact_audit_result;