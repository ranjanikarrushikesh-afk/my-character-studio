-- Parlour Saathi / Dev only
-- Migration 07: public business-logo bucket with branch-owner scoped uploads/deletes.
-- Execute only after Migration 06 is verified in Parlour-Saathi-Dev.
-- No existing Storage objects are modified or deleted.
begin;
set local search_path=pg_catalog,public,auth,storage,pg_temp;
set local lock_timeout='5s';
set local statement_timeout='60s';

do $preflight$
begin
  if to_regclass('storage.buckets') is null or to_regclass('storage.objects') is null then
    raise exception 'Migration 07 preflight failed: Supabase Storage tables are unavailable.';
  end if;
  if to_regprocedure('public.has_parlour_role(uuid,text[])') is null
     or to_regprocedure('public.has_organization_role(uuid,text[])') is null then
    raise exception 'Migration 07 preflight failed: authorization helpers are missing.';
  end if;
  if exists(select 1 from storage.buckets where id='parlour-logos' and public is false) then
    raise exception 'Migration 07 stopped: bucket parlour-logos already exists as private; inspect it before changing visibility.';
  end if;
end
$preflight$;

create or replace function public.can_manage_parlour_logo(p_object_name text)
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_uid uuid:=auth.uid();
  v_branch_text text;
  v_branch_id uuid;
  v_org_id uuid;
begin
  if v_uid is null or p_object_name is null then return false; end if;
  if p_object_name !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/logo-[a-z0-9-]+\.(png|jpg|jpeg|webp|gif)$' then
    return false;
  end if;
  v_branch_text:=split_part(p_object_name,'/',1);
  v_branch_id:=v_branch_text::uuid;
  select p.organization_id into v_org_id
  from public.parlours p
  join public.organizations o on o.id=p.organization_id and o.status='active'
  where p.id=v_branch_id and p.status<>'suspended';
  if not found or v_org_id is null then return false; end if;
  return public.has_organization_role(v_org_id,array['org_owner','org_admin']::text[])
      or public.has_parlour_role(v_branch_id,array['owner']::text[]);
end
$function$;

revoke all on function public.can_manage_parlour_logo(text) from public,anon;
grant execute on function public.can_manage_parlour_logo(text) to authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('parlour-logos','parlour-logos',true,2097152,array['image/png','image/jpeg','image/webp','image/gif'))
on conflict(id) do update set
  public=true,
  file_size_limit=excluded.file_size_limit,
  allowed_mime_types=excluded.allowed_mime_types;

drop policy if exists parlour_logos_owner_insert on storage.objects;
create policy parlour_logos_owner_insert
on storage.objects for insert to authenticated
with check(bucket_id='parlour-logos' and public.can_manage_parlour_logo(name));

drop policy if exists parlour_logos_owner_delete on storage.objects;
create policy parlour_logos_owner_delete
on storage.objects for delete to authenticated
using(bucket_id='parlour-logos' and public.can_manage_parlour_logo(name));

do $verify$
declare
  v_public boolean;
  v_size bigint;
  v_types text[];
  v_insert boolean;
  v_delete boolean;
  v_fn oid;
begin
  select public,file_size_limit,allowed_mime_types
    into v_public,v_size,v_types
  from storage.buckets where id='parlour-logos';
  if not found or not v_public or v_size<>2097152 then
    raise exception 'Migration 07 verification failed: bucket settings mismatch.';
  end if;
  select exists(select 1 from pg_policies where schemaname='storage' and tablename='objects' and policyname='parlour_logos_owner_insert'),
         exists(select 1 from pg_policies where schemaname='storage' and tablename='objects' and policyname='parlour_logos_owner_delete')
    into v_insert,v_delete;
  v_fn:=to_regprocedure('public.can_manage_parlour_logo(text)');
  if not v_insert or not v_delete or v_fn is null
     or not (select prosecdef from pg_proc where oid=v_fn)
     or has_function_privilege('anon',v_fn,'EXECUTE')
     or exists(select 1 from aclexplode(coalesce((select proacl from pg_proc where oid=v_fn),acldefault('f',(select proowner from pg_proc where oid=v_fn)))) ax where ax.grantee=0 and ax.privilege_type='EXECUTE')
     or not has_function_privilege('authenticated',v_fn,'EXECUTE') then
    raise exception 'Migration 07 verification failed: Storage policies or helper ACL mismatch.';
  end if;
end
$verify$;

select jsonb_build_object(
  'migration','07_parlour_logo_storage',
  'database',current_database(),
  'bucket','parlour-logos',
  'public_logo_delivery',true,
  'max_file_size_bytes',2097152,
  'allowed_mime_types',array['image/png','image/jpeg','image/webp','image/gif'],
  'owner_scoped_insert_policy',exists(select 1 from pg_policies where schemaname='storage' and tablename='objects' and policyname='parlour_logos_owner_insert'),
  'owner_scoped_delete_policy',exists(select 1 from pg_policies where schemaname='storage' and tablename='objects' and policyname='parlour_logos_owner_delete'),
  'existing_storage_objects_changed',false
)::text as migration_07_verification;
commit;
