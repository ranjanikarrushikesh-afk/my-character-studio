-- Parlour Saathi / Dev only
-- Migration 23B: Owner team RPCs and permissions. Run after 23A.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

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
