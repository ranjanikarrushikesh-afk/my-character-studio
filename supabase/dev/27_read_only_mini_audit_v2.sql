-- Migration 27 mini audit | Parlour-Saathi-Dev ONLY | READ ONLY
WITH funcs AS (
 SELECT p.proname,pg_get_function_identity_arguments(p.oid) args,p.prosecdef,
        p.proconfig,has_function_privilege('anon',p.oid,'EXECUTE') anon_exec,
        has_function_privilege('authenticated',p.oid,'EXECUTE') auth_exec,
        EXISTS(SELECT 1 FROM aclexplode(COALESCE(p.proacl,acldefault('f',p.proowner))) x
               WHERE x.grantee=0 AND x.privilege_type='EXECUTE') public_exec,
        regexp_replace(pg_get_functiondef(p.oid),'[[:space:]]+',' ','g') def
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname IN
 ('has_parlour_role','has_organization_role','create_parlour_closure',
  'deactivate_parlour_closure','list_owner_parlour_closures','get_public_busy_slots')
)
SELECT jsonb_build_object(
 'audit','migration_27_mini_audit_v2','database',current_database(),
 'closure_table',jsonb_build_object(
  'exists',to_regclass('public.parlour_closures') IS NOT NULL,
  'rls',(SELECT relrowsecurity FROM pg_class WHERE oid=to_regclass('public.parlour_closures')),
  'force_rls',(SELECT relforcerowsecurity FROM pg_class WHERE oid=to_regclass('public.parlour_closures')),
  'anon_any_table_access',has_table_privilege('anon','public.parlour_closures','SELECT,INSERT,UPDATE,DELETE'),
  'authenticated_any_table_access',has_table_privilege('authenticated','public.parlour_closures','SELECT,INSERT,UPDATE,DELETE'),
  'rows',(SELECT count(*) FROM public.parlour_closures),
  'active_rows',(SELECT count(*) FROM public.parlour_closures WHERE is_active)
 ),
 'member_roles',jsonb_build_object(
  'parlour',(SELECT COALESCE(jsonb_agg(jsonb_build_object('role',role,'active',n)),'[]'::jsonb) FROM (SELECT role,count(*) n FROM public.parlour_members WHERE is_active GROUP BY role) s),
  'organization',(SELECT COALESCE(jsonb_agg(jsonb_build_object('role',role,'active',n)),'[]'::jsonb) FROM (SELECT role,count(*) n FROM public.organization_members WHERE is_active GROUP BY role) s)
 ),
 'functions',(SELECT COALESCE(jsonb_agg(jsonb_build_object(
  'name',proname||'('||args||')','security_definer',prosecdef,'search_path',proconfig,
  'anon_execute',anon_exec,'authenticated_execute',auth_exec,'public_execute',public_exec,
  'definition',CASE WHEN proname IN ('has_parlour_role','has_organization_role') THEN def ELSE NULL END
 ) ORDER BY proname,args),'[]'::jsonb) FROM funcs),
 'busy_slots_reads_closures',(SELECT position('parlour_closures' in def)>0 FROM funcs WHERE proname='get_public_busy_slots' LIMIT 1),
 'appointment_closure_trigger',EXISTS(SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relname='appointments' AND t.tgname='trg_enforce_parlour_closure_on_appointment' AND t.tgenabled<>'D'),
 'overlap_constraint',EXISTS(SELECT 1 FROM pg_constraint WHERE conname='appointments_no_overlapping_bookings'),
 'booking_counts',(SELECT jsonb_build_object('pending',count(*) FILTER(WHERE status='pending'),'confirmed',count(*) FILTER(WHERE status='confirmed')) FROM public.appointments)
) AS migration_27_mini_audit_result;