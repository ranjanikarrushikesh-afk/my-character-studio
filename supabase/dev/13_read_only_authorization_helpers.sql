-- Parlour Saathi / Dev only — READ-ONLY diagnostic
-- Purpose: recover the exact live definitions, ownership, SECURITY DEFINER flags,
-- fixed search_path, and EXECUTE ACLs of the authorization helpers used by RPCs.
-- Run in Parlour-Saathi-Dev SQL Editor only. This query performs no writes.
-- Copy the single JSON cell back into ChatGPT for the next security review.

select jsonb_build_object(
  'database', current_database(),
  'diagnostic', '13_read_only_authorization_helpers',
  'functions', coalesce((
    select jsonb_agg(
      jsonb_build_object(
        'signature', p.oid::regprocedure::text,
        'definition', pg_get_functiondef(p.oid),
        'owner', pg_get_userbyid(p.proowner),
        'language', l.lanname,
        'security_definer', p.prosecdef,
        'volatility', p.provolatile,
        'search_path', p.proconfig,
        'execute_acl', coalesce((
          select jsonb_agg(jsonb_build_object(
            'grantee', case when ax.grantee=0 then 'PUBLIC' else pg_get_userbyid(ax.grantee) end,
            'privilege', ax.privilege_type,
            'grantable', ax.is_grantable
          ) order by ax.grantee, ax.privilege_type)
          from aclexplode(coalesce(p.proacl, acldefault('f',p.proowner))) ax
          where ax.privilege_type='EXECUTE'
        ), '[]'::jsonb),
        'anon_execute', case when exists(select 1 from pg_roles where rolname='anon') then has_function_privilege('anon',p.oid,'EXECUTE') else null end,
        'authenticated_execute', case when exists(select 1 from pg_roles where rolname='authenticated') then has_function_privilege('authenticated',p.oid,'EXECUTE') else null end,
        'service_role_execute', case when exists(select 1 from pg_roles where rolname='service_role') then has_function_privilege('service_role',p.oid,'EXECUTE') else null end
      ) order by p.proname, p.oid
    )
    from pg_proc p
    join pg_namespace n on n.oid=p.pronamespace
    join pg_language l on l.oid=p.prolang
    where n.nspname='public'
      and p.proname in (
        'is_organization_member',
        'has_organization_role',
        'is_parlour_member',
        'has_parlour_role',
        'has_parlour_access'
      )
  ), '[]'::jsonb),
  'missing_helpers', coalesce((
    select jsonb_agg(x.signature order by x.signature)
    from (values
      ('public.is_organization_member(uuid)'),
      ('public.has_organization_role(uuid,text[])'),
      ('public.is_parlour_member(uuid)'),
      ('public.has_parlour_role(uuid,text[])'),
      ('public.has_parlour_access(uuid)')
    ) x(signature)
    where to_regprocedure(x.signature) is null
  ), '[]'::jsonb),
  'write_performed', false
)::text as authorization_helper_audit;
