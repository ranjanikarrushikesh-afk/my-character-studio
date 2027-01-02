-- Parlour Saathi / Dev-only Migration 26
-- Reject online bookings that include any active service without a listed price.
-- This is a narrow source-preserving patch to the verified Migration 18 RPC.
-- It changes no tables, rows, grants, RLS policies or Storage objects.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
declare
  v_oid oid := to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)');
  v_def text;
  -- Match SQL tokens independent of pg_get_functiondef indentation/deparser formatting.
  v_decl_pattern text := $decl$\bv_service_count[[:space:]]+integer[[:space:]]*;$decl$;
  v_decl_new text := E'v_service_count integer;\n  v_unpriced_service_count integer;';
  v_select_pattern text := $sel$select[[:space:]]+count\(\*\),[[:space:]]*coalesce\(sum\(s\.duration_minutes\),[[:space:]]*0\),[[:space:]]*coalesce\(sum\(s\.price\),[[:space:]]*0\)[[:space:]]+into[[:space:]]+v_service_count,[[:space:]]*v_duration,[[:space:]]*v_total$sel$;
  v_select_new text := 'select count(*), count(*) filter (where s.price is null), coalesce(sum(s.duration_minutes), 0), coalesce(sum(s.price), 0) into v_service_count, v_unpriced_service_count, v_duration, v_total';
  v_guard_pattern text := $guard$if[[:space:]]+v_service_count[[:space:]]*<>[[:space:]]*cardinality\(p_service_ids\)[[:space:]]+then[[:space:]]+raise[[:space:]]+exception[[:space:]]+'One or more selected services are unavailable at this parlour\.'[[:space:]]+using[[:space:]]+errcode[[:space:]]*=[[:space:]]*'22023'[[:space:]]*;[[:space:]]+end[[:space:]]+if[[:space:]]*;$guard$;
  v_count_guard_old text := '  if v_service_count <> cardinality(p_service_ids) then
    raise exception ''One or more selected services are unavailable at this parlour.'' using errcode = ''22023'';
  end if;';
  v_count_guard_new text := '  if v_service_count <> cardinality(p_service_ids) then
    raise exception ''One or more selected services are unavailable at this parlour.'' using errcode = ''22023'';
  end if;
  if v_unpriced_service_count > 0 then
    raise exception ''One or more selected services do not have a listed price. Contact the parlour to confirm the price before booking.'' using errcode = ''22023'';
  end if;';
begin
  if v_oid is null then
    raise exception 'Preflight failed: expected customer booking RPC is missing.';
  end if;
  if to_regclass('public.customer_accounts') is null
     or to_regprocedure('public.try_parse_booking_slot(text)') is null then
    raise exception 'Preflight failed: registered Customer registry or trusted slot parser is missing.';
  end if;
  if not exists (
    select 1 from pg_proc p
    join pg_roles r on r.oid = p.proowner
    where p.oid = v_oid
      and r.rolname = 'postgres'
      and p.prosecdef is true
      and p.prorettype = 'uuid'::regtype
      and 'search_path=pg_catalog, public, auth, pg_temp' = any(coalesce(p.proconfig, array[]::text[]))
  ) then
    raise exception 'Preflight failed: customer booking RPC owner, return type, SECURITY DEFINER or fixed search_path differs from the verified Migration 18 contract.';
  end if;
  if not has_function_privilege('authenticated', v_oid, 'EXECUTE')
     or has_function_privilege('anon', v_oid, 'EXECUTE')
     or exists (
       select 1 from aclexplode(coalesce((select p.proacl from pg_proc p where p.oid = v_oid),
         acldefault('f', (select p.proowner from pg_proc p where p.oid = v_oid)))) ax
       where ax.grantee = 0 and ax.privilege_type = 'EXECUTE'
     ) then
    raise exception 'Preflight failed: customer booking RPC execute ACL differs from authenticated-only browser access.';
  end if;

  v_def := pg_get_functiondef(v_oid);
  if regexp_count(v_def, v_decl_pattern) <> 1 then
    raise exception 'Preflight failed: expected service-count declaration does not occur exactly once.';
  end if;
  if regexp_count(v_def, v_select_pattern) <> 1 then
    raise exception 'Preflight failed: expected service price aggregation does not occur exactly once.';
  end if;
  if regexp_count(v_def, v_guard_pattern) <> 1 then
    raise exception 'Preflight failed: expected active-service validation block does not occur exactly once.';
  end if;
  if position('v_unpriced_service_count' in v_def) > 0 then
    raise exception 'Preflight failed: unlisted-price guard already exists; inspect current function before applying another patch.';
  end if;

  v_def := regexp_replace(v_def, v_decl_pattern, v_decl_new, 'g');
  v_def := regexp_replace(v_def, v_select_pattern, v_select_new, 'g');
  v_def := regexp_replace(v_def, v_guard_pattern, v_count_guard_new, 'g');
  execute v_def;
end
$preflight$;

do $verify$
declare
  v_oid oid := to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)');
  v_def text;
begin
  if v_oid is null then raise exception 'Verification failed: customer booking RPC is missing.'; end if;
  select pg_get_functiondef(v_oid) into v_def;

  if not exists (
    select 1 from pg_proc p
    join pg_roles r on r.oid = p.proowner
    where p.oid = v_oid
      and r.rolname = 'postgres'
      and p.prosecdef is true
      and p.prorettype = 'uuid'::regtype
      and 'search_path=pg_catalog, public, auth, pg_temp' = any(coalesce(p.proconfig, array[]::text[]))
  ) then
    raise exception 'Verification failed: owner, return type, SECURITY DEFINER or fixed search_path changed.';
  end if;
  if position('v_unpriced_service_count' in v_def) = 0
     or position('v_unpriced_service_count > 0' in v_def) = 0
     or position('do not have a listed price' in lower(v_def)) = 0
     or position('customer_accounts' in v_def) = 0
     or position('try_parse_booking_slot' in v_def) = 0 then
    raise exception 'Verification failed: price guard or pre-existing registered-customer/slot-policy checks are missing.';
  end if;
  if not has_function_privilege('authenticated', v_oid, 'EXECUTE')
     or has_function_privilege('anon', v_oid, 'EXECUTE')
     or exists (
       select 1 from aclexplode(coalesce((select p.proacl from pg_proc p where p.oid = v_oid),
         acldefault('f', (select p.proowner from pg_proc p where p.oid = v_oid)))) ax
       where ax.grantee = 0 and ax.privilege_type = 'EXECUTE'
     ) then
    raise exception 'Verification failed: customer booking RPC execute ACL changed.';
  end if;
end
$verify$;

commit;

select jsonb_build_object(
  'database', current_database(),
  'migration', '26_customer_booking_requires_listed_prices',
  'function_exists', to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)') is not null,
  'price_guard_enforced', position('v_unpriced_service_count > 0' in pg_get_functiondef(to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)'))) > 0,
  'registered_customer_gate_preserved', position('customer_accounts' in pg_get_functiondef(to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)'))) > 0,
  'slot_policy_preserved', position('try_parse_booking_slot' in pg_get_functiondef(to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)'))) > 0,
  'authenticated_execute', has_function_privilege('authenticated','public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)','EXECUTE'),
  'anon_execute', has_function_privilege('anon','public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)','EXECUTE'),
  'public_execute', exists (
    select 1 from aclexplode(coalesce((select proacl from pg_proc where oid=to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)')),
      acldefault('f',(select proowner from pg_proc where oid=to_regprocedure('public.create_customer_booking(uuid,uuid[],date,time without time zone,text,text,text)'))))) ax
    where ax.grantee=0 and ax.privilege_type='EXECUTE'
  ),
  'table_rows_changed', false,
  'table_grants_changed', false,
  'rls_changed', false,
  'storage_changed', false
)::text as migration_verification;
