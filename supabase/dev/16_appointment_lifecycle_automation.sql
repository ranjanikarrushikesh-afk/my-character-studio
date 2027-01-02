-- Parlour Saathi Dev — Migration 16
-- Appointment lifecycle automation.
-- Execute ONLY in the Parlour-Saathi-Dev Supabase project.
-- Adds the 'expired' status, creates a restricted database function, and schedules it every 5 minutes.
-- The migration does NOT run the lifecycle function or update existing appointment rows.

begin;
set local search_path = pg_catalog, public, cron, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
declare
  v_status_constraint text;
begin
  if current_database() <> 'postgres' then
    raise exception 'Migration 16 stopped: unexpected database name.';
  end if;

  if to_regclass('public.appointments') is null then
    raise exception 'Migration 16 preflight failed: public.appointments is missing.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'appointments'
      and column_name in ('appointment_date','start_time','end_time','status')
    group by table_schema, table_name
    having count(*) = 4
  ) then
    raise exception 'Migration 16 preflight failed: required appointment lifecycle columns are missing.';
  end if;

  select pg_get_constraintdef(oid)
    into v_status_constraint
  from pg_constraint
  where conrelid = 'public.appointments'::regclass
    and conname = 'appointments_status_check'
    and contype = 'c';

  if v_status_constraint is distinct from
     'CHECK ((status = ANY (ARRAY[''pending''::text, ''confirmed''::text, ''completed''::text, ''cancelled''::text])))' then
    raise exception 'Migration 16 stopped: appointments_status_check differs from the audited four-status constraint.';
  end if;

  if not exists (select 1 from pg_extension where extname = 'pg_cron')
     or to_regnamespace('cron') is null
     or to_regclass('cron.job') is null then
    raise exception 'Migration 16 preflight failed: pg_cron is not installed or cron.job is unavailable.';
  end if;

  if to_regprocedure('public.process_appointment_lifecycle()') is not null then
    raise exception 'Migration 16 stopped: lifecycle function already exists; inspect before retrying.';
  end if;

  if exists (
    select 1
    from cron.job
    where jobname = 'parlour-saathi-appointment-lifecycle-dev'
  ) then
    raise exception 'Migration 16 stopped: the named lifecycle Cron job already exists; inspect before retrying.';
  end if;

  if exists (
    select 1
    from public.appointments
    where status not in ('pending','confirmed','completed','cancelled')
  ) then
    raise exception 'Migration 16 stopped: unexpected existing appointment status found.';
  end if;
end
$preflight$;

alter table public.appointments
  drop constraint appointments_status_check;

alter table public.appointments
  add constraint appointments_status_check
  check (status = any (array['pending','confirmed','completed','cancelled','expired']::text[]));

create function public.process_appointment_lifecycle()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  v_now_local timestamp without time zone;
  v_expired_count integer := 0;
  v_completed_count integer := 0;
begin
  -- Compare appointment date/time against India local wall-clock time.
  v_now_local := statement_timestamp() at time zone 'Asia/Kolkata';

  -- A pending request that has reached its scheduled start was never confirmed in time.
  update public.appointments
  set status = 'expired'
  where status = 'pending'
    and (appointment_date + start_time) <= v_now_local;

  get diagnostics v_expired_count = row_count;

  -- A confirmed appointment is completed only after its scheduled end plus a 30-minute grace period.
  update public.appointments
  set status = 'completed'
  where status = 'confirmed'
    and (appointment_date + end_time + interval '30 minutes') <= v_now_local;

  get diagnostics v_completed_count = row_count;

  return jsonb_build_object(
    'processed_at_india', v_now_local,
    'expired_count', v_expired_count,
    'completed_count', v_completed_count
  );
end
$function$;

comment on function public.process_appointment_lifecycle()
  is 'Internal scheduled lifecycle processor: expires pending appointments at scheduled start and completes confirmed appointments 30 minutes after scheduled end.';

-- Only the database job owner may execute this internal function.
revoke all on function public.process_appointment_lifecycle() from public, anon, authenticated;

do $schedule$
declare
  v_job_id bigint;
begin
  select cron.schedule(
    'parlour-saathi-appointment-lifecycle-dev',
    '*/5 * * * *',
    'select public.process_appointment_lifecycle();'
  )
  into v_job_id;

  if v_job_id is null then
    raise exception 'Migration 16 failed: pg_cron did not return a job ID.';
  end if;

  if not exists (
    select 1
    from cron.job
    where jobid = v_job_id
      and jobname = 'parlour-saathi-appointment-lifecycle-dev'
      and schedule = '*/5 * * * *'
      and active = true
  ) then
    raise exception 'Migration 16 failed: scheduled job verification did not pass.';
  end if;
end
$schedule$;

do $verify$
declare
  v_oid oid;
begin
  v_oid := to_regprocedure('public.process_appointment_lifecycle()');

  if v_oid is null then
    raise exception 'Migration 16 verification failed: lifecycle function is missing.';
  end if;

  if not (select prosecdef from pg_proc where oid = v_oid) then
    raise exception 'Migration 16 verification failed: lifecycle function must be SECURITY DEFINER.';
  end if;

  if has_function_privilege('anon', v_oid, 'EXECUTE')
     or has_function_privilege('authenticated', v_oid, 'EXECUTE') then
    raise exception 'Migration 16 verification failed: client roles must not execute the lifecycle function.';
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.appointments'::regclass
      and conname = 'appointments_status_check'
      and pg_get_constraintdef(oid) like '%expired%'
  ) then
    raise exception 'Migration 16 verification failed: expired status constraint is missing.';
  end if;

  if not exists (
    select 1
    from cron.job
    where jobname = 'parlour-saathi-appointment-lifecycle-dev'
      and schedule = '*/5 * * * *'
      and active = true
  ) then
    raise exception 'Migration 16 verification failed: active lifecycle Cron job is missing.';
  end if;
end
$verify$;

select jsonb_build_object(
  'migration', '16_appointment_lifecycle_automation',
  'database', current_database(),
  'expired_status_allowed', true,
  'lifecycle_function_created', to_regprocedure('public.process_appointment_lifecycle()') is not null,
  'function_security_definer', (
    select prosecdef
    from pg_proc
    where oid = to_regprocedure('public.process_appointment_lifecycle()')
  ),
  'anon_execute', has_function_privilege('anon', to_regprocedure('public.process_appointment_lifecycle()'), 'EXECUTE'),
  'authenticated_execute', has_function_privilege('authenticated', to_regprocedure('public.process_appointment_lifecycle()'), 'EXECUTE'),
  'cron_job', (
    select jsonb_build_object(
      'jobid', jobid,
      'jobname', jobname,
      'schedule', schedule,
      'active', active,
      'command', command
    )
    from cron.job
    where jobname = 'parlour-saathi-appointment-lifecycle-dev'
  ),
  'existing_appointment_rows_changed', false,
  'lifecycle_function_executed_by_migration', false,
  'table_grants_changed', false,
  'table_policies_changed', false,
  'storage_changed', false
) as migration_16_verification;

commit;
