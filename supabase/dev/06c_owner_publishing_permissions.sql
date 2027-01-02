-- Parlour Saathi / Dev only
-- Migration 06: owner settings, owner dashboard reads, profile, services, customers and publishing.
-- Adds RPC contracts only. Does not change existing rows, table grants, RLS policies or Storage.
begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
create or replace function public.get_owner_publish_readiness(p_parlour_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_p public.parlours%rowtype; v_missing text[]:=array[]::text[];
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select p.* into v_p from public.parlours p join public.organizations o on o.id=p.organization_id and o.status='active' where p.id=p_parlour_id and p.status<>'suspended';
  if not found or v_p.organization_id is null then raise exception 'Parlour unavailable.'; end if;
  v_org:=v_p.organization_id;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only an owner can check publishing readiness.';
  end if;
  if length(btrim(coalesce(v_p.name,'')))<2 then v_missing:=array_append(v_missing,'Add the parlour name (Settings).'); end if;
  if coalesce(v_p.phone,'') !~ '^[6-9][0-9]{9}$' then v_missing:=array_append(v_missing,'Add a valid 10-digit contact number (Settings).'); end if;
  if length(btrim(coalesce(v_p.address,'')))=0 then v_missing:=array_append(v_missing,'Add the parlour address (Settings).'); end if;
  if length(btrim(coalesce(v_p.city,'')))=0 then v_missing:=array_append(v_missing,'Add the city (Settings).'); end if;
  if not exists(select 1 from public.services s where s.parlour_id=p_parlour_id and s.is_active and length(btrim(s.name))>0) then
    v_missing:=array_append(v_missing,'Add at least one active service (Services tab).');
  end if;
  if not exists(select 1 from public.business_hours h where h.parlour_id=p_parlour_id and h.is_open
      and h.opening_time is not null and h.closing_time>h.opening_time) then
    v_missing:=array_append(v_missing,'Set business hours with at least one open day (Settings).');
  end if;
  if exists(select 1 from public.business_hours h where h.parlour_id=p_parlour_id and h.is_open
      and (h.opening_time is null or h.closing_time is null or h.closing_time<=h.opening_time
        or ((h.break_start is null)<>(h.break_end is null))
        or (h.break_start is not null and (h.break_end<=h.break_start or h.break_start<h.opening_time or h.break_end>h.closing_time)))) then
    v_missing:=array_append(v_missing,'Fix opening, closing or break times in Settings.');
  end if;
  return jsonb_build_object('status',v_p.status,'missing',to_jsonb(v_missing));
end $$;

create or replace function public.publish_owner_parlour(p_parlour_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, pg_temp
as $$
declare v_org uuid; v_p public.parlours%rowtype; v_ready jsonb; v_missing jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  select * into v_p from public.parlours where id=p_parlour_id for update;
  if not found or v_p.organization_id is null then raise exception 'Parlour unavailable.'; end if;
  v_org:=v_p.organization_id;
  if not (public.has_organization_role(v_org,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(p_parlour_id,array['owner']::text[])) then
    raise exception 'Only an owner can publish this parlour.';
  end if;
  if v_p.status='published' then return jsonb_build_object('ok',true,'status','published','missing','[]'::jsonb); end if;
  if v_p.status<>'draft' then raise exception 'Only a draft parlour can be published.'; end if;
  v_ready:=public.get_owner_publish_readiness(p_parlour_id);
  v_missing:=v_ready->'missing';
  if jsonb_array_length(v_missing)>0 then return jsonb_build_object('ok',false,'status',v_p.status,'missing',v_missing); end if;
  update public.parlours set status='published' where id=p_parlour_id and status='draft';
  return jsonb_build_object('ok',true,'status','published','missing','[]'::jsonb);
end $$;

-- Tight, explicit RPC ACLs. No table grants or RLS policy changes in this migration.
revoke all on function public.get_my_profile() from public,anon;
revoke all on function public.save_my_profile(text,text) from public,anon;
revoke all on function public.save_owner_parlour_settings(uuid,jsonb,text[],jsonb) from public,anon;
revoke all on function public.get_owner_parlour_data(uuid) from public,anon;
revoke all on function public.save_owner_service(uuid,uuid,text,text,numeric,int,boolean) from public,anon;
revoke all on function public.delete_owner_service(uuid,uuid) from public,anon;
revoke all on function public.upsert_branch_customer(uuid,text,text) from public,anon;
revoke all on function public.get_owner_publish_readiness(uuid) from public,anon;
revoke all on function public.publish_owner_parlour(uuid) from public,anon;
grant execute on function public.get_my_profile() to authenticated;
grant execute on function public.save_my_profile(text,text) to authenticated;
grant execute on function public.save_owner_parlour_settings(uuid,jsonb,text[],jsonb) to authenticated;
grant execute on function public.get_owner_parlour_data(uuid) to authenticated;
grant execute on function public.save_owner_service(uuid,uuid,text,text,numeric,int,boolean) to authenticated;
grant execute on function public.delete_owner_service(uuid,uuid) to authenticated;
grant execute on function public.upsert_branch_customer(uuid,text,text) to authenticated;
grant execute on function public.get_owner_publish_readiness(uuid) to authenticated;
grant execute on function public.publish_owner_parlour(uuid) to authenticated;

do $verify$
declare v_count int; v_bad int;
begin
  select count(*) into v_count from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname=any(array['get_my_profile','save_my_profile','save_owner_parlour_settings','get_owner_parlour_data','save_owner_service','delete_owner_service','upsert_branch_customer','get_owner_publish_readiness','publish_owner_parlour']);
  if v_count<>9 then raise exception 'Migration 06 verification failed: expected 9 functions, found %.',v_count; end if;
  select count(*) into v_bad from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname=any(array['get_my_profile','save_my_profile','save_owner_parlour_settings','get_owner_parlour_data','save_owner_service','delete_owner_service','upsert_branch_customer','get_owner_publish_readiness','publish_owner_parlour'])
    and (not p.prosecdef or not ('search_path=pg_catalog, public, auth, pg_temp'=any(coalesce(p.proconfig,array[]::text[])))
      or has_function_privilege('anon',p.oid,'EXECUTE')
      or exists(select 1 from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) ax where ax.grantee=0 and ax.privilege_type='EXECUTE')
      or not has_function_privilege('authenticated',p.oid,'EXECUTE'));
  if v_bad<>0 then raise exception 'Migration 06 verification failed: % function ACL/security mismatches.',v_bad; end if;
end $verify$;

select jsonb_build_object(
 'migration','06_owner_operations_rpc',
 'database',current_database(),
 'functions',jsonb_build_array(
  'get_my_profile()','save_my_profile(text,text)','save_owner_parlour_settings(uuid,jsonb,text[],jsonb)',
  'get_owner_parlour_data(uuid)','save_owner_service(uuid,uuid,text,text,numeric,integer,boolean)',
  'delete_owner_service(uuid,uuid)','upsert_branch_customer(uuid,text,text)',
  'get_owner_publish_readiness(uuid)','publish_owner_parlour(uuid)'
 ),
 'security_definer',true,'fixed_search_path',true,'authenticated_execute',true,
 'anon_execute',false,'public_execute',false,
 'table_grants_changed',false,'table_policies_changed',false,'storage_changed',false,
 'existing_rows_changed',false
)::text as migration_06_verification;
commit;