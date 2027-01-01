-- Parlour Saathi Dev — Migration 15 preflight (READ ONLY, minimal)
-- Run ONLY in Parlour-Saathi-Dev. No writes, no schema changes, no cron catalog references.

select jsonb_build_object(
  'database', current_database(),
  'migration', '15_read_only_appointment_lifecycle_preflight_minimal',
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
    where c.table_schema='public'
      and c.table_name='appointments'
  ), '[]'::jsonb),
  'pg_cron_extension_installed', exists(
    select 1 from pg_extension where extname='pg_cron'
  ),
  'cron_job_catalog_available', to_regclass('cron.job') is not null,
  'existing_appointment_rows_changed', false,
  'schema_changed', false,
  'scheduler_changed', false
)::text as appointment_lifecycle_preflight;
