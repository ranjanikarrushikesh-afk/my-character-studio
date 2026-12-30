-- Parlour Saathi Dev: compact consolidated schema preflight
-- READ ONLY. Returns ONE compact JSON cell. Run ONLY in Parlour-Saathi-Dev.
select jsonb_build_object(
 'db',current_database(),
 'tables',(select jsonb_agg(jsonb_build_object(
   'name',t.table_name,
   'rls',coalesce(pc.relrowsecurity,false),
   'force_rls',coalesce(pc.relforcerowsecurity,false),
   'columns',(select jsonb_agg(jsonb_build_array(c.column_name,c.udt_name,c.is_nullable,c.column_default) order by c.ordinal_position) from information_schema.columns c where c.table_schema='public' and c.table_name=t.table_name),
   'constraints',(select coalesce(jsonb_agg(jsonb_build_array(x.conname,x.contype,pg_get_constraintdef(x.oid,true)) order by x.conname),'[]'::jsonb) from pg_constraint x where x.conrelid=pc.oid),
   'indexes',(select coalesce(jsonb_agg(jsonb_build_array(i.indexname,i.indexdef) order by i.indexname),'[]'::jsonb) from pg_indexes i where i.schemaname='public' and i.tablename=t.table_name),
   'policies',(select coalesce(jsonb_agg(jsonb_build_array(p.policyname,p.cmd,p.roles,p.qual,p.with_check) order by p.policyname),'[]'::jsonb) from pg_policies p where p.schemaname='public' and p.tablename=t.table_name),
   'grants',(select coalesce(jsonb_agg(jsonb_build_array(g.grantee,g.privilege_type) order by g.grantee,g.privilege_type),'[]'::jsonb) from information_schema.table_privileges g where g.table_schema='public' and g.table_name=t.table_name and g.grantee in ('anon','authenticated','service_role'))
 ) order by t.table_name) from information_schema.tables t
 join pg_class pc on pc.relname=t.table_name and pc.relnamespace=(select oid from pg_namespace where nspname='public')
 where t.table_schema='public' and t.table_type='BASE TABLE'),
 'functions',(select coalesce(jsonb_agg(jsonb_build_object(
   'name',p.proname,'args',pg_get_function_identity_arguments(p.oid),'returns',pg_get_function_result(p.oid),
   'security_definer',p.prosecdef,'config',p.proconfig,'owner',pg_get_userbyid(p.proowner),
   'acl',coalesce(p.proacl::text,'default')
 ) order by p.proname,pg_get_function_identity_arguments(p.oid)),'[]'::jsonb)
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.prokind='f'
 and not exists(select 1 from pg_depend d join pg_extension e on e.oid=d.refobjid where d.classid='pg_proc'::regclass and d.objid=p.oid and d.refclassid='pg_extension'::regclass)),
 'triggers',(select coalesce(jsonb_agg(jsonb_build_array(c.relname,t.tgname,t.tgenabled,pg_get_triggerdef(t.oid,true)) order by c.relname,t.tgname),'[]'::jsonb)
 from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and not t.tgisinternal),
 'event_triggers',(select coalesce(jsonb_agg(jsonb_build_array(e.evtname,e.evtenabled,e.evtfoid::regprocedure::text) order by e.evtname),'[]'::jsonb) from pg_event_trigger e),
 'storage',jsonb_build_object(
   'buckets',(select coalesce(jsonb_agg(jsonb_build_array(b.id,b.name,b.public,b.file_size_limit,b.allowed_mime_types) order by b.id),'[]'::jsonb) from storage.buckets b),
   'object_policies',(select coalesce(jsonb_agg(jsonb_build_array(p.policyname,p.cmd,p.roles,p.qual,p.with_check) order by p.policyname),'[]'::jsonb) from pg_policies p where p.schemaname='storage' and p.tablename='objects')
 )
)::text as compact_preflight;