-- Parlour Saathi / Dev only
-- Migration 08: revoke browser-role direct access to private application tables.
-- DO NOT execute until migrations 06, 07, 09 and 10 pass and owner/customer browser regression plus negative cross-branch tests succeed.
-- SECURITY DEFINER RPCs remain the only browser data path; service_role grants are untouched.
-- Requires Migrations 18 and 19: registered Customer authorization is enforced inside booking, history, cancellation and review RPCs.
begin;
set local search_path=pg_catalog,public,auth,storage,pg_temp;
set local lock_timeout='5s';
set local statement_timeout='60s';

do $preflight$
declare
  v_tables text[]:=array[
    'appointment_services','appointments','business_hours','customer_accounts','customers',
    'organization_members','organizations','parlour_members','parlours',
    'profiles','reviews','services','whatsapp_connections'
  ];
  v_missing text[];
  v_bad_rls text[];
  v_signatures text[]:=array[
    'public.create_parlour_onboarding_v1(text,text,text,text,text,text,text,text,double precision,double precision,jsonb)',
    'public.list_public_parlours_v2(text,integer,integer)',
    'public.get_public_parlour_catalog(uuid)',
    'public.get_public_busy_slots(uuid,date)',
    'public.get_my_owner_context()',
    'public.get_my_submitted_reviews()',
    'public.get_public_parlour_reviews(uuid)',
    'public.submit_customer_review(uuid,uuid,integer,text)',
    'public.get_my_customer_account()',
    'public.register_my_customer_account(text,text)',
    'public.get_my_customer_appointments(integer,integer)',
    'public.cancel_customer_booking(uuid)',
    'public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)',
    'public.save_owner_booking(uuid,uuid,text,text,date,time without time zone,time without time zone,numeric,text,text,jsonb)',
    'public.get_my_profile()',
    'public.save_my_profile(text,text)',
    'public.save_owner_parlour_settings(uuid,jsonb,text[],jsonb)',
    'public.get_owner_parlour_data(uuid)',
    'public.save_owner_service(uuid,uuid,text,text,numeric,integer,boolean)',
    'public.delete_owner_service(uuid,uuid)',
    'public.upsert_branch_customer(uuid,text,text)',
    'public.get_owner_publish_readiness(uuid)',
    'public.publish_owner_parlour(uuid)',
    'public.can_manage_parlour_logo(text)'
  ];
  v_missing_rpc text[];
  v_dashboard_def text;
  v_customer_booking_def text;
  v_registered_customer_gate text;
  v_customer_history_def text;
  v_customer_cancel_def text;
  v_customer_review_def text;
begin
  select array_agg(t order by t) into v_missing
  from unnest(v_tables) t
  where to_regclass('public.'||t) is null;
  if coalesce(array_length(v_missing,1),0)>0 then
    raise exception 'Migration 08 preflight failed; missing public tables: %',array_to_string(v_missing,', ');
  end if;
  select array_agg(c.relname order by c.relname) into v_bad_rls
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname=any(v_tables) and c.relrowsecurity is not true;
  if coalesce(array_length(v_bad_rls,1),0)>0 then
    raise exception 'Migration 08 preflight failed; RLS is not enabled on: %',array_to_string(v_bad_rls,', ');
  end if;
  select array_agg(sig order by sig) into v_missing_rpc
  from unnest(v_signatures) sig
  where to_regprocedure(sig) is null;
  if coalesce(array_length(v_missing_rpc,1),0)>0 then
    raise exception 'Migration 08 preflight failed; required RPCs/helpers missing: %',array_to_string(v_missing_rpc,', ');
  end if;
  if exists(
    select 1 from unnest(v_signatures) sig
    join pg_proc p on p.oid=to_regprocedure(sig)
    where not p.prosecdef
      or not (
        'search_path=pg_catalog, public, auth, pg_temp'=any(coalesce(p.proconfig,array[]::text[]))
        or 'search_path=pg_catalog, public, pg_temp'=any(coalesce(p.proconfig,array[]::text[]))
      )
  ) then
    raise exception 'Migration 08 preflight failed; one or more browser RPCs/helpers is not SECURITY DEFINER with the approved fixed search_path.';
  end if;

  -- Migration 18 must require registered Customer accounts at the booking RPC boundary.
  select pg_get_functiondef(to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)'))
    into v_registered_customer_gate;
  if position('customer_accounts' in v_registered_customer_gate)=0
     or position('Complete Customer account registration before booking.' in v_registered_customer_gate)=0 then
    raise exception 'Migration 08 preflight failed; run Migration 18 to enforce registered Customer accounts inside the booking RPC.';
  end if;

  -- Migration 09 must remove the broad receptionist dashboard payload before
  -- direct table grants are revoked. Until a field-limited receptionist RPC/UI
  -- exists, receptionists must not be able to call the full owner dashboard RPC.
  select pg_get_functiondef(to_regprocedure('public.get_owner_parlour_data(uuid)'))
    into v_dashboard_def;
  if position('receptionist' in lower(v_dashboard_def))>0 then
    raise exception 'Migration 08 preflight failed; run migration 09 to block receptionist access to the full owner dashboard payload.';
  end if;

  -- The trusted customer booking RPC must enforce owner-configured slots itself;
  -- frontend-only filtering is not an authorization or booking-integrity boundary.
  select pg_get_functiondef(to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)'))
    into v_customer_booking_def;
  if position('try_parse_booking_slot' in v_customer_booking_def)=0
     or position('auto_generate_slots' in v_customer_booking_def)=0
     or position('default_duration' in v_customer_booking_def)=0
     or position('customer_accounts' in v_customer_booking_def)=0 then
    raise exception 'Migration 08 preflight failed; run migrations 10 and 18 to enforce configured slots and registered Customer booking authorization.';
  end if;

  -- Migration 19 must protect Customer history, cancellation and review submission too.
  select pg_get_functiondef(to_regprocedure('public.get_my_customer_appointments(integer,integer)'))
    into v_customer_history_def;
  select pg_get_functiondef(to_regprocedure('public.cancel_customer_booking(uuid)'))
    into v_customer_cancel_def;
  select pg_get_functiondef(to_regprocedure('public.submit_customer_review(uuid,uuid,integer,text)'))
    into v_customer_review_def;
  if position('customer_accounts' in v_customer_history_def)=0
     or position('Complete Customer account registration before viewing bookings.' in v_customer_history_def)=0
     or position('customer_accounts' in v_customer_cancel_def)=0
     or position('Complete Customer account registration before cancelling bookings.' in v_customer_cancel_def)=0
     or position('customer_accounts' in v_customer_review_def)=0
     or position('Complete Customer account registration before submitting a review.' in v_customer_review_def)=0 then
    raise exception 'Migration 08 preflight failed; run Migration 19 to enforce registered Customer authorization for history, cancellation and reviews.';
  end if;
end
$preflight$;

revoke all on table
  public.appointment_services,
  public.appointments,
  public.business_hours,
  public.customer_accounts,
  public.customers,
  public.organization_members,
  public.organizations,
  public.parlour_members,
  public.parlours,
  public.profiles,
  public.reviews,
  public.services,
  public.whatsapp_connections
from public,anon,authenticated;

do $verify$
declare
  v_bad text[];
  v_tables text[]:=array[
    'appointment_services','appointments','business_hours','customer_accounts','customers',
    'organization_members','organizations','parlour_members','parlours',
    'profiles','reviews','services','whatsapp_connections'
  ];
begin
  select array_agg(r.rol||'.'||t.tbl||'.'||r.priv order by r.rol,t.tbl,r.priv)
  into v_bad
  from unnest(array['anon','authenticated']::text[]) r(rol)
  cross join unnest(v_tables) t(tbl)
  cross join unnest(array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']::text[]) r2(priv)
  where has_table_privilege(r.rol,to_regclass('public.'||t.tbl),r2.priv);
  if coalesce(array_length(v_bad,1),0)>0 then
    raise exception 'Migration 08 verification failed; browser table privileges remain: %',array_to_string(v_bad,', ');
  end if;
  if exists(
    select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace,
    lateral aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) ax
    where n.nspname='public' and c.relname=any(v_tables)
      and ax.grantee=0 and ax.privilege_type in ('SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER')
  ) then
    raise exception 'Migration 08 verification failed; PUBLIC still has direct table privileges.';
  end if;
end
$verify$;

select jsonb_build_object(
  'migration','08_revoke_browser_table_access',
  'database',current_database(),
  'tables',13,
  'rls_enabled',true,
  'anon_direct_table_access',false,
  'authenticated_direct_table_access',false,
  'public_direct_table_access',false,
  'service_role_grants_changed',false,
  'rpc_execute_grants_changed',false,
  'policies_created',false,
  'existing_rows_changed',false
)::text as migration_08_verification;
commit;
