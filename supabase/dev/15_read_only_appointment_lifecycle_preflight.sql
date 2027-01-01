-- Parlour Saathi Dev — Migration 15 preflight (READ ONLY)
-- Inspect appointment lifecycle constraints, scheduler availability, and existing state.
-- Run ONLY in Parlour-Saathi-Dev. This query performs no writes and changes no schema/data.

select jsonb_build_object(
  'database', current_database(),
  'migration', '15_read_only_appointment_lifecycle_preflight',
  'server_time_utc', now(),
  'server_time_india', now() at time zone 'Asia/Kolkata',
  'appointments_table_present', to_regclass('public.appointments') is not null,
  'appointment_columns', coalesce((
    select jsonb_agg(jsonb_build_object(
      'column', c.column_name,
      'data_type', c.data_type,
      'udt_name', c.udt_name,
      'nullable', c.is_nullable
    ) order by c.ordinal_position)
    from information_schema.columns c
    where c.table_schema='public' and c.table_name='appointments'
      and c.column_name in ('id','parlour_id','appointment_date','start_time','end_time','status','created_at','updated_at')
  ), '[]'::jsonb),
  'status_constraints', coalesce((
    select jsonb_agg(jsonb_build_object(
      'name', con.conname,
      'type', con.contype,
      'definition', pg_get_constraintdef(con.oid, true)
    ) order by con.conname)
    from pg_constraint con
    where con.conrelid='public.appointments'::regclass
      and con.contype in ('c','f','x')
  ), '[]'::jsonb),
  'status_values', coalesce((
    select jsonb_agg(jsonb_build_object('status', s.status, 'count', s.row_count) order by s.status)
    from (
      select status::text as status, count(*)::bigint as row_count
      from public.appointments
      group by status::text
    ) s
  ), '[]'::jsonb),
  'appointment_triggers', coalesce((
    select jsonb_agg(jsonb_build_object(
      'name', t.tgname,
      'enabled', t.tgenabled,
      'definition', pg_get_triggerdef(t.oid, true)
    ) order by t.tgname)
    from pg_trigger t
    where t.tgrelid='public.appointments'::regclass and not t.tgisinternal
  ), '[]'::jsonb),
  'pg_cron_extension_installed', exists(select 1 from pg_extension where extname='pg_cron'),
  'cron_job_catalog_available', to_regclass('cron.job') is not null,
  'existing_lifecycle_jobs', case
    when to_regclass('cron.job') is null then '[]'::jsonb
    else (
      select coalesce(jsonb_agg(to_jsonb(q) order by q.jobid), '[]'::jsonb)
      from (
        select j.jobid, j.schedule, left(j.command, 300) as command, j.active
        from cron.job j
        where j.command ilike '%appointment%' or j.jobname ilike '%appointment%'
      ) q
    )
  end,
  'lifecycle_functions', coalesce((
    select jsonb_agg(jsonb_build_object(
      'signature', p.oid::regprocedure::text,
      'owner', r.rolname,
      'security_definer', p.prosecdef,
      'language', l.lanname,
      'search_path', p.proconfig,
      'definition_excerpt', left(pg_get_functiondef(p.oid), 1200)
    ) order by p.proname)
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    join pg_roles r on r.oid=p.proowner
    join pg_language l on l.oid=p.prolang
    where n.nspname='public'
      and (p.proname ilike '%appointment%lifecycle%' or p.proname ilike '%appointment%expire%'
        or p.proname ilike '%appointment%complete%')
  ), '[]'::jsonb),
  'existing_appointment_rows_changed', false,
  'schema_changed', false,
  'scheduler_changed', false
)::text as appointment_lifecycle_preflight;
