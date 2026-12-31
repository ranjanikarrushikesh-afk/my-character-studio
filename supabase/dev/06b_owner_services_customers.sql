-- Parlour Saathi / Dev only
-- Migration 06: owner settings, owner dashboard reads, profile, services, customers and publishing.
-- Adds RPC contracts only. Does not change existing rows, table grants, RLS policies or Storage.
begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
create or replace function public.save_owner_service(
  p_parlour_id uuid,p_service_id uuid,p_name text,p_description text,p_price numeric,p_duration_minutes int,p_is_active boolean
)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_uid uuid:=auth.uid(); v_org uuid; v_row public.services%rowtype;
begin
  if v_uid is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager']::text[])) then
    raise exception 'You do not have permission to manage services.';
  end if;
  if p_service_id is null or length(btrim(coalesce(p_name,'')))<2 or length(btrim(p_name))>100
     or coalesce(p_price,-1)<0 or p_price>1000000 or coalesce(p_duration_minutes,0) not between 5 and 720 then
    raise exception 'Invalid service name, price or duration.';
  end if;
  if exists(select 1 from public.services s where s.id=p_service_id and s.parlour_id<>p_parlour_id) then
    raise exception 'Service ID belongs to another branch.';
  end if;
  insert into public.services(id,parlour_id,name,description,price,duration_minutes,is_active)
  values(p_service_id,p_parlour_id,btrim(p_name),nullif(btrim(coalesce(p_description,'')),''),p_price,p_duration_minutes,coalesce(p_is_active,true))
  on conflict(id) do update set name=excluded.name,description=excluded.description,price=excluded.price,
    duration_minutes=excluded.duration_minutes,is_active=excluded.is_active
  where services.parlour_id=excluded.parlour_id
  returning * into v_row;
  if v_row.id is null then raise exception 'Service save could not be confirmed.'; end if;
  return to_jsonb(v_row);
end $$;

create or replace function public.delete_owner_service(p_parlour_id uuid,p_service_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_used boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager']::text[])) then
    raise exception 'You do not have permission to manage services.';
  end if;
  perform 1 from public.services where id=p_service_id and parlour_id=p_parlour_id for update;
  if not found then raise exception 'Service not found in this branch.'; end if;
  select exists(select 1 from public.appointment_services x where x.service_id=p_service_id) into v_used;
  if v_used then
    update public.services set is_active=false where id=p_service_id and parlour_id=p_parlour_id;
    return jsonb_build_object('deactivated',true,'deleted',false);
  end if;
  delete from public.services where id=p_service_id and parlour_id=p_parlour_id;
  return jsonb_build_object('deactivated',false,'deleted',true);
end $$;

create or replace function public.upsert_branch_customer(p_parlour_id uuid,p_name text,p_phone text)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_phone text; v_row public.customers%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select p.organization_id into v_org from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_org is null then raise exception 'Parlour unavailable.'; end if;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner','manager','receptionist']::text[])) then
    raise exception 'You do not have permission to manage customers.';
  end if;
  v_phone:=regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');
  if length(btrim(coalesce(p_name,'')))<2 or length(btrim(p_name))>120 or v_phone !~ '^[6-9][0-9]{9}$' then
    raise exception 'Enter a valid customer name and 10-digit Indian mobile number.';
  end if;
  insert into public.customers(parlour_id,name,phone) values(p_parlour_id,btrim(p_name),v_phone)
  on conflict(parlour_id,phone) do update set name=excluded.name
  returning * into v_row;
  return to_jsonb(v_row);
end $$;
revoke all on function public.save_owner_service(uuid,uuid,text,text,numeric,integer,boolean) from public, anon, authenticated;
revoke all on function public.delete_owner_service(uuid,uuid) from public, anon, authenticated;
revoke all on function public.upsert_branch_customer(uuid,text,text) from public, anon, authenticated;
commit;
