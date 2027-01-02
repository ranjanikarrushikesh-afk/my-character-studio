-- Parlour Saathi / Dev only
-- Read-only diagnostic: recover the exact existing onboarding RPC definition.
-- Run in the Parlour-Saathi-Dev SQL Editor only; this query performs no writes.
-- Copy the single-cell result as one message so the definition can be audited and tracked.

with target as (
  select to_regprocedure(
    'public.create_parlour_onboarding_v1(text,text,text,text,text,text,text,text,double precision,double precision,jsonb)'
  ) as oid
)
select jsonb_build_object(
  'database', current_database(),
  'found', target.oid is not null,
  'signature', case when target.oid is null then null else target.oid::regprocedure::text end,
  'security_definer', p.prosecdef,
  'owner', case when p.proowner is null then null else pg_get_userbyid(p.proowner) end,
  'search_path', p.proconfig,
  'anon_execute', case when target.oid is null then null else has_function_privilege('anon',target.oid,'EXECUTE') end,
  'authenticated_execute', case when target.oid is null then null else has_function_privilege('authenticated',target.oid,'EXECUTE') end,
  'public_execute', case when target.oid is null then null else exists (
    select 1
    from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) ax
    where ax.grantee=0 and ax.privilege_type='EXECUTE'
  ) end,
  'definition', case when target.oid is null then null else pg_get_functiondef(target.oid) end
)::text as onboarding_rpc_definition
from target
left join pg_proc p on p.oid=target.oid;
