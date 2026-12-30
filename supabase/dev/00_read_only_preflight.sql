-- Parlour Saathi Dev: consolidated schema preflight
-- READ ONLY. One result row / one JSON cell. Safe to run in SQL Editor.
-- Target ONLY: Parlour-Saathi-Dev (vubhtxgtyaercnjvaopx).
-- Do not run against Production.

select jsonb_pretty(jsonb_build_object(
  'target_check', jsonb_build_object(
    'database', current_database(),
    'current_user', current_user,
    'server_version', current_setting('server_version')
  ),
  'tables', coalesce((
    select jsonb_agg(jsonb_build_object(
      'table', c.table_name,
      'rls_enabled', coalesce(pc.relrowsecurity, false),
      'force_rls', coalesce(pc.relforcerowsecurity, false),
      'columns', (
        select jsonb_agg(jsonb_build_object(
          'name', c2.column_name,
          'type', c2.data_type,
          'udt', c2.udt_name,
          'nullable', c2.is_nullable,
          'default', c2.column_default,
          'max_length', c2.character_maximum_length
        ) order by c2.ordinal_position)
        from information_schema.columns c2
        where c2.table_schema = 'public' and c2.table_name = c.table_name
      ),
      'constraints', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'name', con.conname,
          'type', con.contype,
          'definition', pg_get_constraintdef(con.oid, true)
        ) order by con.conname), '[]'::jsonb)
        from pg_constraint con
        where con.conrelid = pc.oid
      ),
      'indexes', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'name', ix.indexname,
          'definition', ix.indexdef
        ) order by ix.indexname), '[]'::jsonb)
        from pg_indexes ix
        where ix.schemaname = 'public' and ix.tablename = c.table_name
      ),
      'policies', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'name', pol.policyname,
          'command', pol.cmd,
          'roles', pol.roles,
          'using', pol.qual,
          'with_check', pol.with_check
        ) order by pol.policyname), '[]'::jsonb)
        from pg_policies pol
        where pol.schemaname = 'public' and pol.tablename = c.table_name
      ),
      'grants', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'grantee', tp.grantee,
          'privilege', tp.privilege_type,
          'grantable', tp.is_grantable
        ) order by tp.grantee, tp.privilege_type), '[]'::jsonb)
        from information_schema.table_privileges tp
        where tp.table_schema = 'public' and tp.table_name = c.table_name
      )
    ) order by c.table_name)
    from information_schema.tables c
    left join pg_class pc on pc.relname = c.table_name
      and pc.relnamespace = (select oid from pg_namespace where nspname = 'public')
    where c.table_schema = 'public' and c.table_type = 'BASE TABLE'
  ), '[]'::jsonb),
  'functions', coalesce((
    select jsonb_agg(jsonb_build_object(
      'schema', n.nspname,
      'name', p.proname,
      'identity_arguments', pg_get_function_identity_arguments(p.oid),
      'result', pg_get_function_result(p.oid),
      'language', l.lanname,
      'security_definer', p.prosecdef,
      'volatility', p.provolatile,
      'config', p.proconfig,
      'owner', pg_get_userbyid(p.proowner),
      'acl', coalesce(p.proacl::text, 'default')
    ) order by n.nspname, p.proname, pg_get_function_identity_arguments(p.oid))
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    join pg_language l on l.oid = p.prolang
    where n.nspname in ('public', 'storage')
      and p.prokind = 'f'
      and not exists (
        select 1 from pg_depend d
        join pg_extension e on e.oid = d.refobjid
        where d.classid = 'pg_proc'::regclass
          and d.objid = p.oid
          and d.refclassid = 'pg_extension'::regclass
      )
  ), '[]'::jsonb),
  'triggers', coalesce((
    select jsonb_agg(jsonb_build_object(
      'table', c.relname,
      'name', t.tgname,
      'enabled', t.tgenabled,
      'definition', pg_get_triggerdef(t.oid, true)
    ) order by c.relname, t.tgname)
    from pg_trigger t
    join pg_class c on c.oid = t.tgrelid
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and not t.tgisinternal
  ), '[]'::jsonb),
  'event_triggers', coalesce((
    select jsonb_agg(jsonb_build_object(
      'name', e.evtname,
      'enabled', e.evtenabled,
      'function', e.evtfoid::regprocedure::text
    ) order by e.evtname)
    from pg_event_trigger e
  ), '[]'::jsonb),
  'storage', jsonb_build_object(
    'buckets', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', b.id,
        'name', b.name,
        'public', b.public,
        'file_size_limit', b.file_size_limit,
        'allowed_mime_types', b.allowed_mime_types
      ) order by b.id)
      from storage.buckets b
    ), '[]'::jsonb),
    'object_policies', coalesce((
      select jsonb_agg(jsonb_build_object(
        'name', p.policyname,
        'command', p.cmd,
        'roles', p.roles,
        'using', p.qual,
        'with_check', p.with_check
      ) order by p.policyname)
      from pg_policies p
      where p.schemaname = 'storage' and p.tablename = 'objects'
    ), '[]'::jsonb)
  )
)) as parlour_saathi_dev_preflight;
