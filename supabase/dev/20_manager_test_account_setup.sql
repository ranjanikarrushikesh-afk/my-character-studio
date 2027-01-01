-- Parlour Saathi / Dev only — one-time Manager test-account setup.
-- This is NOT an automatic migration. Review and run only in Parlour-Saathi-Dev.
-- Preserves both existing Owner accounts and all existing memberships.
-- Adds Owner2 as a Manager on Owner1's single active branch so the Manager
-- permissions can be tested without changing either account's existing role.
-- Refuses to proceed if account/branch mapping is ambiguous or Owner2 already
-- has an organization membership in the target organization.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';

do $setup$
declare
  v_owner1 uuid;
  v_manager uuid;
  v_parlour uuid;
  v_org uuid;
  v_owner_count integer;
  v_existing_role text;
  v_existing_active boolean;
begin
  select id into v_owner1
  from auth.users
  where lower(email) = lower('rranjikar45+parloursaathi-test@gmail.com')
    and email_confirmed_at is not null;

  select id into v_manager
  from auth.users
  where lower(email) = lower('rushir1911+parloursaathi-test2@gmail.com')
    and email_confirmed_at is not null;

  if v_owner1 is null or v_manager is null then
    raise exception 'Manager test setup stopped: expected confirmed Owner1 and Owner2 accounts were not both found.';
  end if;

  if v_owner1 = v_manager then
    raise exception 'Manager test setup stopped: owner and manager accounts must be different.';
  end if;

  select count(*), (array_agg(p.id))[1], (array_agg(p.organization_id))[1]
    into v_owner_count, v_parlour, v_org
  from public.parlour_members pm
  join public.parlours p on p.id = pm.parlour_id
  where pm.user_id = v_owner1
    and pm.role = 'owner'
    and pm.is_active is true
    and p.status <> 'suspended';

  if v_owner_count <> 1 or v_parlour is null or v_org is null then
    raise exception 'Manager test setup stopped: Owner1 must have exactly one active, non-suspended branch. Found %.', v_owner_count;
  end if;

  if not exists (
    select 1 from public.organization_members om
    where om.organization_id = v_org
      and om.user_id = v_owner1
      and om.role = 'org_owner'
      and om.is_active is true
  ) then
    raise exception 'Manager test setup stopped: Owner1 organization-owner membership was not verified.';
  end if;

  if exists (
    select 1 from public.organization_members om
    where om.organization_id = v_org
      and om.user_id = v_manager
      and om.is_active is true
  ) then
    raise exception 'Manager test setup stopped: Owner2 already has an active organization membership in the target organization; no change made.';
  end if;

  select pm.role, pm.is_active
    into v_existing_role, v_existing_active
  from public.parlour_members pm
  where pm.parlour_id = v_parlour
    and pm.user_id = v_manager
  for update;

  if found then
    if v_existing_role <> 'manager' then
      raise exception 'Manager test setup stopped: Owner2 already has a branch membership with role %, which will not be overwritten.', v_existing_role;
    end if;
    if v_existing_active is not true then
      update public.parlour_members
      set is_active = true
      where parlour_id = v_parlour
        and user_id = v_manager
        and role = 'manager';
    end if;
  else
    insert into public.parlour_members (parlour_id, user_id, role, is_active)
    values (v_parlour, v_manager, 'manager', true);
  end if;

  if not exists (
    select 1 from public.parlour_members pm
    where pm.parlour_id = v_parlour
      and pm.user_id = v_manager
      and pm.role = 'manager'
      and pm.is_active is true
  ) then
    raise exception 'Manager test setup verification failed.';
  end if;

  raise notice 'Manager test account ready: Owner2 is Manager on Owner1 branch %. No existing Owner membership was removed.', v_parlour;
end
$setup$;

commit;

-- Read-only confirmation: should return exactly one active Manager membership.
select jsonb_build_object(
  'database', current_database(),
  'manager_email', u.email,
  'manager_user_id', pm.user_id,
  'parlour_id', pm.parlour_id,
  'parlour_name', p.name,
  'role', pm.role,
  'is_active', pm.is_active,
  'existing_owner_accounts_preserved', true
)::text as manager_test_setup_result
from public.parlour_members pm
join auth.users u on u.id = pm.user_id
join public.parlours p on p.id = pm.parlour_id
where lower(u.email) = lower('rushir1911+parloursaathi-test2@gmail.com')
  and pm.role = 'manager'
  and pm.is_active is true
  and exists (
    select 1 from public.parlour_members owner_pm
    join auth.users owner_u on owner_u.id = owner_pm.user_id
    where owner_pm.parlour_id = pm.parlour_id
      and owner_pm.role = 'owner'
      and owner_pm.is_active is true
      and lower(owner_u.email) = lower('rranjikar45+parloursaathi-test@gmail.com')
  );
