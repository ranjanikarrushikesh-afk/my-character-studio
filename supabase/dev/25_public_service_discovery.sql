-- Parlour Saathi / Dev-only migration 25
-- Public service-first discovery across published parlours.
-- Returns only an allowlisted parlour profile and active service fields.
-- No appointment, customer, membership, note, WhatsApp or private fields.

begin;
set local search_path = pg_catalog, public, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
begin
  if to_regclass('public.parlours') is null
     or to_regclass('public.organizations') is null
     or to_regclass('public.services') is null then
    raise exception 'Preflight failed: required parlour, organization or service table is missing.';
  end if;
  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='services'
      and column_name in ('id','parlour_id','name','description','price','duration_minutes','is_active')
    group by table_schema, table_name having count(*)=7
  ) then
    raise exception 'Preflight failed: service columns differ from the audited public catalogue.';
  end if;
  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='parlours'
      and column_name in ('id','name','address','area','city','state','pincode','latitude','longitude','status','organization_id')
    group by table_schema, table_name having count(*)=11
  ) then
    raise exception 'Preflight failed: parlour public profile columns differ from the audited directory.';
  end if;
  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='organizations'
      and column_name in ('id','status')
    group by table_schema, table_name having count(*)=2
  ) then
    raise exception 'Preflight failed: organization lifecycle columns differ from the audited public directory.';
  end if;
  if exists (
    select 1
    from (values
      ('services','price','numeric'),
      ('services','duration_minutes','integer'),
      ('parlours','latitude','double precision'),
      ('parlours','longitude','double precision')
    ) expected(table_name,column_name,expected_type)
    join information_schema.columns c
      on c.table_schema='public'
     and c.table_name=expected.table_name
     and c.column_name=expected.column_name
    where (expected.expected_type='coordinate' and c.data_type not in ('numeric','double precision'))
       or (expected.expected_type<>'coordinate' and c.data_type<>expected.expected_type)
  ) then
    raise exception 'Preflight failed: price, duration or coordinate column types differ from the audited RPC return contract.';
  end if;
end
$preflight$;

create or replace function public.search_public_parlour_services(
  p_search text,
  p_limit integer default 100,
  p_offset integer default 0
)
returns table (
  parlour_id uuid,
  parlour_name text,
  address text,
  area text,
  city text,
  state text,
  pincode text,
  latitude double precision,
  longitude double precision,
  service_id uuid,
  service_name text,
  service_description text,
  service_price numeric,
  duration_minutes integer
)
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
  select
    p.id, p.name, p.address, p.area, p.city, p.state, p.pincode,
    p.latitude::double precision, p.longitude::double precision,
    s.id, s.name, s.description, s.price, s.duration_minutes
  from public.services s
  join public.parlours p on p.id = s.parlour_id
  left join public.organizations o on o.id = p.organization_id
  where p.status = 'published'
    and (p.organization_id is null or o.status = 'active')
    and s.is_active is true
    and nullif(btrim(p_search), '') is not null
    and length(btrim(p_search)) between 2 and 100
    and (
      s.name ilike '%' || btrim(p_search) || '%'
      or coalesce(s.description, '') ilike '%' || btrim(p_search) || '%'
    )
  order by p.name, s.name, p.id, s.id
  limit greatest(1, least(coalesce(p_limit, 100), 200))
  offset greatest(coalesce(p_offset, 0), 0);
$function$;

revoke all on function public.search_public_parlour_services(text, integer, integer) from public, anon, authenticated;
grant execute on function public.search_public_parlour_services(text, integer, integer) to anon, authenticated;

comment on function public.search_public_parlour_services(text, integer, integer)
  is 'Public service-first discovery across published parlours. Returns allowlisted parlour profile and active service fields only; no booking or customer data.';

do $verify$
declare
  v_oid oid := to_regprocedure('public.search_public_parlour_services(text,integer,integer)');
  v_def text;
begin
  if v_oid is null then raise exception 'Verification failed: service discovery RPC is missing.'; end if;
  select pg_get_functiondef(v_oid) into v_def;
  if not exists (
    select 1 from pg_proc p
    join pg_roles r on r.oid=p.proowner
    where p.oid=v_oid
      and r.rolname='postgres'
      and p.prosecdef is true
      and p.provolatile='s'
      and p.proretset is true
      and p.prorettype='record'::regtype
      and 'search_path=pg_catalog, public, pg_temp'=any(coalesce(p.proconfig,array[]::text[]))
  ) then
    raise exception 'Verification failed: service discovery RPC owner, return shape, STABLE/SECURITY DEFINER or fixed search_path is incorrect.';
  end if;
  if position('p.status = ''published''' in v_def)=0
     or position('s.is_active is true' in v_def)=0
     or position('o.status = ''active''' in v_def)=0
     or position('s.name ilike' in lower(v_def))=0 then
    raise exception 'Verification failed: public lifecycle and active service filters are missing.';
  end if;
  if has_function_privilege('anon',v_oid,'EXECUTE') is not true
     or has_function_privilege('authenticated',v_oid,'EXECUTE') is not true
     or exists (
       select 1 from aclexplode(coalesce((select p.proacl from pg_proc p where p.oid=v_oid),acldefault('f',(select p.proowner from pg_proc p where p.oid=v_oid)))) ax
       where ax.grantee=0 and ax.privilege_type='EXECUTE'
     ) then
    raise exception 'Verification failed: expected anon/authenticated execute grants and no PUBLIC execute.';
  end if;
end
$verify$;

commit;

select jsonb_build_object(
  'database', current_database(),
  'migration', '25_public_service_discovery',
  'function_exists', to_regprocedure('public.search_public_parlour_services(text,integer,integer)') is not null,
  'security_definer', (select prosecdef from pg_proc where oid=to_regprocedure('public.search_public_parlour_services(text,integer,integer)')),
  'anon_execute', has_function_privilege('anon','public.search_public_parlour_services(text,integer,integer)','EXECUTE'),
  'authenticated_execute', has_function_privilege('authenticated','public.search_public_parlour_services(text,integer,integer)','EXECUTE'),
  'public_execute', exists (select 1 from aclexplode(coalesce((select proacl from pg_proc where oid=to_regprocedure('public.search_public_parlour_services(text,integer,integer)')),acldefault('f',(select proowner from pg_proc where oid=to_regprocedure('public.search_public_parlour_services(text,integer,integer)'))))) ax where ax.grantee=0 and ax.privilege_type='EXECUTE'),
  'table_rows_changed', false,
  'table_grants_changed', false,
  'rls_changed', false,
  'storage_changed', false
)::text as migration_verification;
