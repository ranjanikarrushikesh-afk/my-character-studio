-- ONE-PASTE DEV WORKSPACE + TEAM SECURITY BUNDLE
-- Executes only these dependent changes in order:
-- 09: receptionist dashboard restriction
-- 22: Owner/Manager dashboard data separation
-- 23: Owner-only team invitations and membership lifecycle
-- Parlour-Saathi-Dev ONLY. Never run in Production.
-- Each migration is self-contained with its own transaction and verification.

-- Parlour Saathi / Dev only
-- Migration 09: until a dedicated restricted receptionist UI/RPC exists,
-- prevent receptionist memberships from reading the full owner dashboard payload.
-- This preserves owner, org_owner, org_admin and branch-manager access.
begin;
set local search_path=pg_catalog,public,auth,pg_temp;
set local lock_timeout='5s';
set local statement_timeout='60s';

do $preflight$
begin
  if to_regprocedure('public.get_owner_parlour_data(uuid)') is null then
    raise exception 'Migration 09 preflight failed: get_owner_parlour_data(uuid) is missing.';
  end if;
  if to_regprocedure('public.has_parlour_role(uuid,text[])') is null
     or to_regprocedure('public.has_organization_role(uuid,text[])') is null then
    raise exception 'Migration 09 preflight failed: active branch and organization authorization helpers are missing.';
  end if;
  if not exists (
    select 1
    from pg_proc p
    join pg_roles r on r.oid=p.proowner
    where p.oid=to_regprocedure('public.get_owner_parlour_data(uuid)')
      and r.rolname='postgres'
      and p.prosecdef is true
      and p.prorettype='jsonb'::regtype
      and 'search_path=pg_catalog, public, auth, pg_temp'=any(coalesce(p.proconfig,array[]::text[]))
  ) then
    raise exception 'Migration 09 preflight failed: existing owner dashboard RPC owner, return type, SECURITY DEFINER or fixed search_path differs from the audited Dev function.';
  end if;
end
$preflight$;

create or replace function public.get_owner_parlour_data(p_parlour_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_org uuid; v_out jsonb;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org
  from public.parlours p
  join public.organizations o on o.id=p.organization_id and o.status='active'
  where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour or its organization is unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager']::text[])) then
    raise exception 'You do not have permission to view this parlour.';
  end if;
  select jsonb_build_object(
    'parlour',(select to_jsonb(p) from public.parlours p where p.id=p_parlour_id),
    'businessHours',coalesce((select jsonb_agg(to_jsonb(h) order by h.day_of_week) from public.business_hours h where h.parlour_id=p_parlour_id),'[]'::jsonb),
    'services',coalesce((select jsonb_agg(to_jsonb(s) order by s.created_at,s.id) from public.services s where s.parlour_id=p_parlour_id),'[]'::jsonb),
    'customers',coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from public.customers c where c.parlour_id=p_parlour_id),'[]'::jsonb),
    'appointments',coalesce((select jsonb_agg(to_jsonb(a) order by a.appointment_date desc,a.start_time) from public.appointments a where a.parlour_id=p_parlour_id),'[]'::jsonb),
    'appointmentServices',coalesce((select jsonb_agg(to_jsonb(x)) from public.appointment_services x join public.appointments a on a.id=x.appointment_id where a.parlour_id=p_parlour_id),'[]'::jsonb),
    'loaded',jsonb_build_object('parlour',true,'businessHours',true,'services',true,'customers',true,'appointments',true,'appointmentServices',true),
    'errors',jsonb_build_object()
  ) into v_out;
  return v_out;
end $$;

revoke all on function public.get_owner_parlour_data(uuid) from public,anon,authenticated;
grant execute on function public.get_owner_parlour_data(uuid) to authenticated,service_role;

do $verify$
declare v_def text;
begin
  select pg_get_functiondef(to_regprocedure('public.get_owner_parlour_data(uuid)')) into v_def;
  if position('receptionist' in lower(v_def))>0 then
    raise exception 'Migration 09 verification failed: receptionist still appears in dashboard authorization.';
  end if;
  if not exists (
    select 1
    from pg_proc p
    join pg_roles r on r.oid=p.proowner
    where p.oid=to_regprocedure('public.get_owner_parlour_data(uuid)')
      and r.rolname='postgres'
      and p.prosecdef is true
      and p.prorettype='jsonb'::regtype
      and 'search_path=pg_catalog, public, auth, pg_temp'=any(coalesce(p.proconfig,array[]::text[]))
  ) then
    raise exception 'Migration 09 verification failed: owner, return type, SECURITY DEFINER or fixed search_path is incorrect.';
  end if;
  if has_function_privilege('anon','public.get_owner_parlour_data(uuid)','EXECUTE')
     or not has_function_privilege('authenticated','public.get_owner_parlour_data(uuid)','EXECUTE')
     or not has_function_privilege('service_role','public.get_owner_parlour_data(uuid)','EXECUTE')
     or exists (
       select 1
       from aclexplode(coalesce(
         (select p.proacl from pg_proc p where p.oid=to_regprocedure('public.get_owner_parlour_data(uuid)')),
         acldefault('f',(select p.proowner from pg_proc p where p.oid=to_regprocedure('public.get_owner_parlour_data(uuid)')))
       )) ax
       where ax.grantee=0 and ax.privilege_type='EXECUTE'
     ) then
    raise exception 'Migration 09 verification failed: execute grants must be authenticated/service_role only, with no anon or PUBLIC access.';
  end if;
  if position('status=''active''' in v_def)=0
     or position('status<>''suspended''' in v_def)=0
     or position('has_organization_role' in v_def)=0
     or position('has_parlour_role' in v_def)=0 then
    raise exception 'Migration 09 verification failed: organization/branch lifecycle or role checks are missing.';
  end if;
end
$verify$;

select jsonb_build_object(
  'migration','09_restrict_receptionist_dashboard_data',
  'database',current_database(),
  'receptionist_dashboard_access',false,
  'owner_manager_org_admin_access',true,
  'existing_rows_changed',false
)::text as migration_09_verification;
commit;


-- Parlour Saathi / Dev only
-- Migration 22: separate Owner and Manager dashboard read permissions.
-- Apply ONLY after Migration 09 has been executed in Parlour-Saathi-Dev.
-- No existing rows, memberships, bookings, services, or Storage objects are changed.
-- Manager reads are restricted to branch operations; Owner RPC remains owner/admin only.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
declare v_def text;
begin
  if to_regprocedure('public.get_owner_parlour_data(uuid)') is null
     or to_regprocedure('public.has_parlour_role(uuid,text[])') is null
     or to_regprocedure('public.has_organization_role(uuid,text[])') is null then
    raise exception 'Migration 22 preflight failed: audited Owner dashboard RPC or authorization helpers are missing.';
  end if;
  select pg_get_functiondef('public.get_owner_parlour_data(uuid)'::regprocedure) into v_def;
  if position('receptionist' in lower(v_def)) > 0
     or position('manager' in lower(v_def)) = 0 then
    raise exception 'Migration 22 requires Migration 09 first: expected the audited Owner/Manager dashboard function without receptionist access.';
  end if;
  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='customers' and column_name='phone'
  ) then
    raise exception 'Migration 22 preflight failed: customers.phone is missing.';
  end if;
end
$preflight$;

-- The full dashboard payload is now strictly for branch owners and organization owners/admins.
create or replace function public.get_owner_parlour_data(p_parlour_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_org uuid;
  v_out jsonb;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;

  select p.organization_id into v_org
  from public.parlours p
  join public.organizations o on o.id=p.organization_id and o.status='active'
  where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour not found or unavailable.'; end if;

  if not (
    public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
    or public.has_parlour_role(p_parlour_id,array['owner']::text[])
  ) then
    raise exception 'Owner workspace access is required.';
  end if;

  select jsonb_build_object(
    'parlour',(select to_jsonb(p) from public.parlours p where p.id=p_parlour_id),
    'businessHours',coalesce((select jsonb_agg(to_jsonb(h) order by h.day_of_week) from public.business_hours h where h.parlour_id=p_parlour_id),'[]'::jsonb),
    'services',coalesce((select jsonb_agg(to_jsonb(s) order by s.created_at,s.id) from public.services s where s.parlour_id=p_parlour_id),'[]'::jsonb),
    'customers',coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from public.customers c where c.parlour_id=p_parlour_id),'[]'::jsonb),
    'appointments',coalesce((select jsonb_agg(to_jsonb(a) order by a.appointment_date desc,a.start_time) from public.appointments a where a.parlour_id=p_parlour_id),'[]'::jsonb),
    'appointmentServices',coalesce((select jsonb_agg(to_jsonb(x)) from public.appointment_services x join public.appointments a on a.id=x.appointment_id where a.parlour_id=p_parlour_id),'[]'::jsonb),
    'loaded',jsonb_build_object('parlour',true,'businessHours',true,'services',true,'customers',true,'appointments',true,'appointmentServices',true),
    'errors',jsonb_build_object()
  ) into v_out;
  return v_out;
end
$$;

-- A Manager receives operational fields only; no owner profile, owner settings,
-- publication metadata, customer notes, or customer auth identifiers are returned.
create or replace function public.get_manager_parlour_data(p_parlour_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_org uuid;
  v_out jsonb;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;

  select p.organization_id into v_org
  from public.parlours p
  join public.organizations o on o.id=p.organization_id and o.status='active'
  where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour not found or unavailable.'; end if;

  if not public.has_parlour_role(p_parlour_id,array['manager']::text[]) then
    raise exception 'Manager workspace access is required.';
  end if;

  select jsonb_build_object(
    'parlour',(
      select jsonb_build_object(
        'id',p.id,'name',p.name,'phone',p.phone,'whatsapp_number',p.whatsapp_number,
        'logo_url',p.logo_url,'address',p.address,'area',p.area,'city',p.city,
        'state',p.state,'pincode',p.pincode,'latitude',p.latitude,'longitude',p.longitude,
        'default_duration',p.default_duration,'auto_generate_slots',p.auto_generate_slots,'slots',p.slots
      ) from public.parlours p where p.id=p_parlour_id
    ),
    'businessHours',coalesce((select jsonb_agg(to_jsonb(h) order by h.day_of_week) from public.business_hours h where h.parlour_id=p_parlour_id),'[]'::jsonb),
    'services',coalesce((select jsonb_agg(to_jsonb(s) order by s.created_at,s.id) from public.services s where s.parlour_id=p_parlour_id),'[]'::jsonb),
    'customers',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',c.id,'parlour_id',c.parlour_id,'name',c.name,'phone',c.phone,'created_at',c.created_at
      ) order by c.created_at desc)
      from public.customers c where c.parlour_id=p_parlour_id
    ),'[]'::jsonb),
    'appointments',coalesce((
      select jsonb_agg(to_jsonb(a) - 'customer_user_id' - 'notes' order by a.appointment_date desc,a.start_time)
      from public.appointments a where a.parlour_id=p_parlour_id
    ),'[]'::jsonb),
    'appointmentServices',coalesce((
      select jsonb_agg(to_jsonb(x))
      from public.appointment_services x
      join public.appointments a on a.id=x.appointment_id
      where a.parlour_id=p_parlour_id
    ),'[]'::jsonb),
    'loaded',jsonb_build_object('parlour',true,'businessHours',true,'services',true,'customers',true,'appointments',true,'appointmentServices',true),
    'errors',jsonb_build_object()
  ) into v_out;
  return v_out;
end
$$;

revoke all on function public.get_owner_parlour_data(uuid) from public,anon,authenticated;
revoke all on function public.get_manager_parlour_data(uuid) from public,anon,authenticated;
grant execute on function public.get_owner_parlour_data(uuid) to authenticated;
grant execute on function public.get_manager_parlour_data(uuid) to authenticated;

comment on function public.get_owner_parlour_data(uuid) is
'Owner workspace dashboard payload. Only branch owners and organization owners/admins may read the full business payload.';
comment on function public.get_manager_parlour_data(uuid) is
'Manager workspace operational payload. Returns limited branch operations data and excludes owner settings, publication metadata, customer notes and customer auth identifiers.';

do $verify$
declare v_owner_def text; v_manager_def text; v_bad int;
begin
  select pg_get_functiondef('public.get_owner_parlour_data(uuid)'::regprocedure) into v_owner_def;
  select pg_get_functiondef('public.get_manager_parlour_data(uuid)'::regprocedure) into v_manager_def;
  if position('array[''owner'']' in lower(v_owner_def))=0
     or position('manager' in lower(v_owner_def))>0 then
    raise exception 'Migration 22 verification failed: Owner RPC is not owner-only.';
  end if;
  if position('array[''manager'']' in lower(v_manager_def))=0 then
    raise exception 'Migration 22 verification failed: Manager RPC does not enforce branch Manager membership.';
  end if;
  if position('- ''customer_user_id'' - ''notes''' in lower(v_manager_def))=0 then
    raise exception 'Migration 22 verification failed: Manager appointment payload must exclude customer_user_id and private notes.';
  end if;
  select count(*) into v_bad
  from pg_proc p
  join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public'
    and p.proname in ('get_owner_parlour_data','get_manager_parlour_data')
    and (
      p.prosecdef is not true
      or p.proconfig is null
      or not ('search_path=pg_catalog, public, auth, pg_temp'=any(p.proconfig))
      or has_function_privilege('anon',p.oid,'EXECUTE')
      or exists(select 1 from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) ax where ax.grantee=0 and ax.privilege_type='EXECUTE')
      or not has_function_privilege('authenticated',p.oid,'EXECUTE')
    );
  if v_bad<>0 then raise exception 'Migration 22 verification failed: % RPC security/ACL mismatches.',v_bad; end if;
end
$verify$;

commit;
