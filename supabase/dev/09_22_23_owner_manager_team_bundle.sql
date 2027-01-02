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
      select jsonb_agg(to_jsonb(a) - 'customer_user_id' order by a.appointment_date desc,a.start_time)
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


-- Parlour Saathi / Dev only
-- Migration 23: Owner-only team access, member invitations and role lifecycle.
-- Depends on the verified membership lifecycle columns from the previously executed Dev membership V1 migration.
-- No existing parlour_members or organization_members rows are deleted.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
declare v_missing text[];
begin
  if to_regclass('public.parlours') is null
     or to_regclass('public.organizations') is null
     or to_regclass('public.parlour_members') is null
     or to_regclass('public.profiles') is null then
    raise exception 'Migration 23 preflight failed: required Parlour Saathi tables are missing.';
  end if;
  select array_agg(x.col order by x.col) into v_missing
  from (values
    ('parlour_members.id'),('parlour_members.parlour_id'),('parlour_members.user_id'),
    ('parlour_members.role'),('parlour_members.is_active'),('parlour_members.created_at'),
    ('parlour_members.updated_at'),('parlour_members.deactivated_at'),('parlour_members.deactivated_by'),
    ('parlours.organization_id'),('parlours.status'),('organizations.status'),
    ('profiles.id'),('profiles.full_name'),('profiles.phone')
  ) x(col)
  where not exists (
    select 1 from information_schema.columns c
    where c.table_schema='public' and c.table_name=split_part(x.col,'.',1)
      and c.column_name=split_part(x.col,'.',2)
  );
  if coalesce(array_length(v_missing,1),0)>0 then
    raise exception 'Migration 23 preflight failed; missing columns: %',array_to_string(v_missing,', ');
  end if;
  if to_regprocedure('public.has_parlour_role(uuid,text[])') is null
     or to_regprocedure('public.has_organization_role(uuid,text[])') is null then
    raise exception 'Migration 23 preflight failed: authorization helpers are missing.';
  end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.parlour_members'::regclass
      and contype='u'
      and pg_get_constraintdef(oid) ilike '%(parlour_id, user_id)%'
  ) then
    raise exception 'Migration 23 preflight failed: expected UNIQUE(parlour_id,user_id) is missing.';
  end if;
end
$preflight$;

create table if not exists public.parlour_member_invites (
  id uuid primary key default gen_random_uuid(),
  parlour_id uuid not null references public.parlours(id) on delete cascade,
  invited_email text not null,
  role text not null check (role in ('manager','receptionist','staff')),
  invited_by uuid not null references auth.users(id) on delete restrict,
  status text not null default 'pending' check (status in ('pending','accepted','revoked','expired')),
  accepted_user_id uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '14 days'),
  accepted_at timestamptz,
  constraint parlour_member_invites_email_normalized check (invited_email=lower(btrim(invited_email))),
  constraint parlour_member_invites_email_format check (invited_email ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$')
);

create unique index if not exists parlour_member_invites_pending_email_uq
  on public.parlour_member_invites(parlour_id,lower(invited_email))
  where status='pending';

create index if not exists parlour_member_invites_email_status_idx
  on public.parlour_member_invites(lower(invited_email),status,expires_at);

alter table public.parlour_member_invites enable row level security;
revoke all on table public.parlour_member_invites from public,anon,authenticated;
-- Membership reads remain authenticated SELECT-only under the existing RLS policies.
revoke all on table public.parlour_members from anon;
revoke insert,update,delete,truncate,references,trigger on table public.parlour_members from authenticated;
grant select on table public.parlour_members to authenticated;

create or replace function public.set_parlour_member_invite_updated_at()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
begin
  new.updated_at := now();
  return new;
end
$$;
revoke all on function public.set_parlour_member_invite_updated_at() from public,anon,authenticated;

drop trigger if exists trg_parlour_member_invites_updated_at on public.parlour_member_invites;
create trigger trg_parlour_member_invites_updated_at
before update on public.parlour_member_invites
for each row execute function public.set_parlour_member_invite_updated_at();

-- Invited users are attached to the branch when they create/verify an Auth account
-- using the invited email. The trigger never changes an existing Owner role.
create or replace function public.accept_pending_parlour_invites()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_invite record;
begin
  if new.email is null or btrim(new.email)='' then return new; end if;
  for v_invite in
    select i.id,i.parlour_id,i.role
    from public.parlour_member_invites i
    where lower(i.invited_email)=lower(new.email)
      and i.status='pending'
      and i.expires_at>now()
    for update
  loop
    insert into public.parlour_members(parlour_id,user_id,role,is_active,updated_at)
    values(v_invite.parlour_id,new.id,v_invite.role,true,now())
    on conflict(parlour_id,user_id) do update
      set role=excluded.role,
          is_active=true,
          deactivated_at=null,
          deactivated_by=null,
          updated_at=now()
      where public.parlour_members.role<>'owner';
    update public.parlour_member_invites
      set status='accepted',accepted_user_id=new.id,accepted_at=now(),updated_at=now()
      where id=v_invite.id;
  end loop;
  return new;
end
$$;
revoke all on function public.accept_pending_parlour_invites() from public,anon,authenticated;

drop trigger if exists trg_accept_pending_parlour_invites on auth.users;
create trigger trg_accept_pending_parlour_invites
after insert or update of email on auth.users
for each row execute function public.accept_pending_parlour_invites();

create or replace function public.get_owner_team_members(p_parlour_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_org uuid; v_out jsonb;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org
  from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active'
  where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only a branch owner or organization owner/admin can manage team access.';
  end if;
  select jsonb_build_object(
    'members',coalesce((
      select jsonb_agg(jsonb_build_object(
        'user_id',pm.user_id,'email',au.email,'full_name',pr.full_name,'phone',pr.phone,
        'role',pm.role,'is_active',pm.is_active,'created_at',pm.created_at,
        'updated_at',pm.updated_at,'deactivated_at',pm.deactivated_at
      ) order by case pm.role when 'owner' then 0 when 'manager' then 1 when 'receptionist' then 2 else 3 end,pr.full_name,au.email)
      from public.parlour_members pm
      join auth.users au on au.id=pm.user_id
      left join public.profiles pr on pr.id=pm.user_id
      where pm.parlour_id=p_parlour_id
    ),'[]'::jsonb),
    'invites',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',i.id,'email',i.invited_email,'role',i.role,
        'status',case when i.status='pending' and i.expires_at<=now() then 'expired' else i.status end,
        'created_at',i.created_at,'expires_at',i.expires_at
      ) order by i.created_at desc)
      from (select * from public.parlour_member_invites where parlour_id=p_parlour_id order by created_at desc limit 50) i
      where i.status in ('pending','accepted','revoked','expired')
    ),'[]'::jsonb)
  ) into v_out;
  return v_out;
end
$$;

create or replace function public.invite_branch_member(p_parlour_id uuid,p_email text,p_role text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare
  v_uid uuid:=auth.uid(); v_org uuid; v_email text:=lower(btrim(coalesce(p_email,'')));
  v_role text:=lower(btrim(coalesce(p_role,''))); v_target uuid;
  v_existing_role text; v_existing_active boolean; v_invite_id uuid;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  if v_role not in ('manager','receptionist','staff') then raise exception 'Choose Manager, Receptionist or Staff.'; end if;
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then raise exception 'Enter a valid email address.'; end if;
  select p.organization_id into v_org
  from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active'
  where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only a branch owner or organization owner/admin can invite team members.';
  end if;

  select u.id into v_target from auth.users u where lower(u.email)=v_email order by u.created_at limit 1;
  if v_target is not null then
    select pm.role,pm.is_active into v_existing_role,v_existing_active
    from public.parlour_members pm where pm.parlour_id=p_parlour_id and pm.user_id=v_target for update;
    if found and v_existing_role='owner' then raise exception 'This person is already a branch Owner.'; end if;
    if found and v_existing_active then raise exception 'This person already has active access to this parlour.'; end if;
    insert into public.parlour_members(parlour_id,user_id,role,is_active,updated_at)
    values(p_parlour_id,v_target,v_role,true,now())
    on conflict(parlour_id,user_id) do update
      set role=excluded.role,is_active=true,deactivated_at=null,deactivated_by=null,updated_at=now();
    return jsonb_build_object('ok',true,'status','added','user_id',v_target,'email',v_email,'role',v_role);
  end if;

  update public.parlour_member_invites
    set status='expired',updated_at=now()
    where parlour_id=p_parlour_id and invited_email=v_email and status='pending' and expires_at<=now();
  select i.id into v_invite_id from public.parlour_member_invites i
    where i.parlour_id=p_parlour_id and i.invited_email=v_email and i.status='pending'
    for update;
  if v_invite_id is null then
    insert into public.parlour_member_invites(parlour_id,invited_email,role,invited_by)
    values(p_parlour_id,v_email,v_role,v_uid) returning id into v_invite_id;
  else
    update public.parlour_member_invites
      set role=v_role,invited_by=v_uid,expires_at=now()+interval '14 days',updated_at=now()
      where id=v_invite_id;
  end if;
  return jsonb_build_object('ok',true,'status','pending','invite_id',v_invite_id,'email',v_email,'role',v_role,'expires_at',now()+interval '14 days');
end
$$;

create or replace function public.change_branch_member_role(p_parlour_id uuid,p_user_id uuid,p_role text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_org uuid; v_old_role text;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  if p_role is null or p_role not in ('manager','receptionist','staff') then raise exception 'Owner role cannot be assigned or changed through team management.'; end if;
  select p.organization_id into v_org from public.parlours p
    join public.organizations o on o.id=p.organization_id and o.status='active'
    where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only a branch owner or organization owner/admin can change team roles.';
  end if;
  select role into v_old_role from public.parlour_members
    where parlour_id=p_parlour_id and user_id=p_user_id and is_active is true for update;
  if not found then raise exception 'Active team member not found.'; end if;
  if v_old_role='owner' then raise exception 'Branch Owner role is protected. Use an audited ownership-transfer workflow.'; end if;
  update public.parlour_members set role=p_role,updated_at=now()
    where parlour_id=p_parlour_id and user_id=p_user_id;
  return jsonb_build_object('ok',true,'parlour_id',p_parlour_id,'user_id',p_user_id,'old_role',v_old_role,'role',p_role);
end
$$;

create or replace function public.deactivate_branch_member(p_parlour_id uuid,p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_org uuid; v_role text; v_active_count int;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p
    join public.organizations o on o.id=p.organization_id and o.status='active'
    where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only a branch owner or organization owner/admin can deactivate team members.';
  end if;
  select role into v_role from public.parlour_members
    where parlour_id=p_parlour_id and user_id=p_user_id and is_active is true for update;
  if not found then raise exception 'Active team member not found.'; end if;
  if v_role='owner' then
    select count(*) into v_active_count from public.parlour_members
      where parlour_id=p_parlour_id and role='owner' and is_active is true;
    if v_active_count<=1 then raise exception 'The last active Branch Owner cannot be deactivated.'; end if;
    raise exception 'Branch Owner access is protected. Use an audited ownership-transfer workflow.';
  end if;
  update public.parlour_members set is_active=false,deactivated_at=now(),deactivated_by=v_uid,updated_at=now()
    where parlour_id=p_parlour_id and user_id=p_user_id;
  return jsonb_build_object('ok',true,'parlour_id',p_parlour_id,'user_id',p_user_id,'deactivated',true);
end
$$;

create or replace function public.reactivate_branch_member(p_parlour_id uuid,p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_org uuid; v_role text;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p
    join public.organizations o on o.id=p.organization_id and o.status='active'
    where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only a branch owner or organization owner/admin can reactivate team members.';
  end if;
  select role into v_role from public.parlour_members
    where parlour_id=p_parlour_id and user_id=p_user_id for update;
  if not found then raise exception 'Team member not found.'; end if;
  if v_role='owner' then raise exception 'Branch Owner access must be restored through the audited ownership workflow.'; end if;
  update public.parlour_members set is_active=true,deactivated_at=null,deactivated_by=null,updated_at=now()
    where parlour_id=p_parlour_id and user_id=p_user_id;
  return jsonb_build_object('ok',true,'parlour_id',p_parlour_id,'user_id',p_user_id,'reactivated',true);
end
$$;

create or replace function public.revoke_branch_member_invite(p_parlour_id uuid,p_invite_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_org uuid; v_rows int;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p
    join public.organizations o on o.id=p.organization_id and o.status='active'
    where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only a branch owner or organization owner/admin can revoke invitations.';
  end if;
  update public.parlour_member_invites set status='revoked',updated_at=now()
    where id=p_invite_id and parlour_id=p_parlour_id and status='pending';
  get diagnostics v_rows=row_count;
  if v_rows<>1 then raise exception 'Pending invitation not found.'; end if;
  return jsonb_build_object('ok',true,'invite_id',p_invite_id,'revoked',true);
end
$$;

revoke all on function public.get_owner_team_members(uuid) from public,anon,authenticated;
revoke all on function public.invite_branch_member(uuid,text,text) from public,anon,authenticated;
revoke all on function public.change_branch_member_role(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.deactivate_branch_member(uuid,uuid) from public,anon,authenticated;
revoke all on function public.reactivate_branch_member(uuid,uuid) from public,anon,authenticated;
revoke all on function public.revoke_branch_member_invite(uuid,uuid) from public,anon,authenticated;
grant execute on function public.get_owner_team_members(uuid) to authenticated;
grant execute on function public.invite_branch_member(uuid,text,text) to authenticated;
grant execute on function public.change_branch_member_role(uuid,uuid,text) to authenticated;
grant execute on function public.deactivate_branch_member(uuid,uuid) to authenticated;
grant execute on function public.reactivate_branch_member(uuid,uuid) to authenticated;
grant execute on function public.revoke_branch_member_invite(uuid,uuid) to authenticated;

do $verify$
declare v_bad int;
begin
  select count(*) into v_bad
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public'
    and p.proname=any(array[
      'get_owner_team_members','invite_branch_member','change_branch_member_role',
      'deactivate_branch_member','reactivate_branch_member','revoke_branch_member_invite',
      'accept_pending_parlour_invites','set_parlour_member_invite_updated_at'
    ])
    and (
      p.prosecdef is not true
      or not (
        case when p.proname='set_parlour_member_invite_updated_at'
          then 'search_path=pg_catalog, public, pg_temp'=any(coalesce(p.proconfig,array[]::text[]))
          else 'search_path=pg_catalog, public, auth, pg_temp'=any(coalesce(p.proconfig,array[]::text[]))
        end
      )
    );
  if v_bad<>0 then raise exception 'Migration 23 verification failed: % function security/search_path mismatches.',v_bad; end if;
  if has_table_privilege('anon','public.parlour_member_invites','SELECT')
     or has_table_privilege('authenticated','public.parlour_member_invites','SELECT')
     or has_table_privilege('anon','public.parlour_members','INSERT')
     or has_table_privilege('authenticated','public.parlour_members','INSERT')
     or has_table_privilege('authenticated','public.parlour_members','UPDATE')
     or has_table_privilege('authenticated','public.parlour_members','DELETE') then
    raise exception 'Migration 23 verification failed: direct browser table access remains.';
  end if;
  if exists (
    select 1
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public'
      and p.proname=any(array[
        'get_owner_team_members','invite_branch_member','change_branch_member_role',
        'deactivate_branch_member','reactivate_branch_member','revoke_branch_member_invite',
        'accept_pending_parlour_invites','set_parlour_member_invite_updated_at'
      ])
      and (
        has_function_privilege('anon',p.oid,'EXECUTE')
        or exists(select 1 from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) ax where ax.grantee=0 and ax.privilege_type='EXECUTE')
      )
  ) then
    raise exception 'Migration 23 verification failed: anon or PUBLIC can execute a team RPC/trigger function.';
  end if;
  if exists (
    select 1
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public'
      and p.proname=any(array[
        'get_owner_team_members','invite_branch_member','change_branch_member_role',
        'deactivate_branch_member','reactivate_branch_member','revoke_branch_member_invite'
      ])
      and not has_function_privilege('authenticated',p.oid,'EXECUTE')
  ) then
    raise exception 'Migration 23 verification failed: authenticated team RPC grants are incomplete.';
  end if;
  if has_function_privilege('authenticated','public.accept_pending_parlour_invites()','EXECUTE')
     or has_function_privilege('authenticated','public.set_parlour_member_invite_updated_at()','EXECUTE') then
    raise exception 'Migration 23 verification failed: trigger functions must not be browser-executable.';
  end if;
  if not exists (
    select 1 from pg_trigger t
    where t.tgrelid='auth.users'::regclass
      and t.tgname='trg_accept_pending_parlour_invites'
      and not t.tgisinternal and t.tgenabled<>'D'
  ) then raise exception 'Migration 23 verification failed: Auth invite acceptance trigger is missing.'; end if;
end
$verify$;

commit;
