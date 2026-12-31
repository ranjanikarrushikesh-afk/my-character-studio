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
  if not has_function_privilege('authenticated','public.get_owner_parlour_data(uuid)','EXECUTE') then
    raise exception 'Migration 09 verification failed: authenticated execute grant missing.';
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
