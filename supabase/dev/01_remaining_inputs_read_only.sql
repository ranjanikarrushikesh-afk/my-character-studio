-- Parlour Saathi Dev: remaining migration inputs (READ ONLY)
-- Run ONLY in Parlour-Saathi-Dev. Produces ONE compact JSON cell.
select jsonb_build_object(
 'db',current_database(),
 'services_columns',(select jsonb_agg(jsonb_build_array(column_name,udt_name,is_nullable,column_default) order by ordinal_position) from information_schema.columns where table_schema='public' and table_name='services'),
 'parlours_columns',(select jsonb_agg(jsonb_build_array(column_name,udt_name,is_nullable,column_default) order by ordinal_position) from information_schema.columns where table_schema='public' and table_name='parlours'),
 'public_functions',(select coalesce(jsonb_agg(jsonb_build_array(p.proname,pg_get_function_identity_arguments(p.oid),pg_get_function_result(p.oid),p.prosecdef,p.proconfig,coalesce(p.proacl::text,'default')) order by p.proname,pg_get_function_identity_arguments(p.oid)),'[]'::jsonb) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind='f' and not exists(select 1 from pg_depend d join pg_extension e on e.oid=d.refobjid where d.classid='pg_proc'::regclass and d.objid=p.oid and d.refclassid='pg_extension'::regclass)),
 'storage_buckets',(select coalesce(jsonb_agg(jsonb_build_array(id,name,public,file_size_limit,allowed_mime_types) order by id),'[]'::jsonb) from storage.buckets),
 'storage_object_policies',(select coalesce(jsonb_agg(jsonb_build_array(policyname,cmd,roles,qual,with_check) order by policyname),'[]'::jsonb) from pg_policies where schemaname='storage' and tablename='objects')
)::text as remaining_inputs;