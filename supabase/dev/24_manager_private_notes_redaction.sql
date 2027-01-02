-- Corrective security patch: remove customer-supplied/private appointment notes
-- from the Manager operational payload. Apply in Parlour-Saathi-Dev only.
-- This updates the already-installed Migration 22 RPC without changing rows.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
begin
  if to_regprocedure('public.get_manager_parlour_data(uuid)') is null then
    raise exception 'Preflight failed: get_manager_parlour_data(uuid) is missing. Apply the workspace data-separation migration first.';
  end if;
end
$preflight$;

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

revoke all on function public.get_manager_parlour_data(uuid) from public,anon,authenticated;
grant execute on function public.get_manager_parlour_data(uuid) to authenticated;

comment on function public.get_manager_parlour_data(uuid) is
'Manager workspace operational payload. Excludes owner settings, publication metadata, appointment notes and customer auth identifiers.';

do $verify$
declare v_def text;
begin
  select pg_get_functiondef('public.get_manager_parlour_data(uuid)'::regprocedure) into v_def;
  if position('array[''manager'']' in lower(v_def))=0 then
    raise exception 'Verification failed: Manager membership check is missing.';
  end if;
  if position('- ''customer_user_id'' - ''notes''' in lower(v_def))=0 then
    raise exception 'Verification failed: Manager appointment payload still includes private notes or customer auth identifiers.';
  end if;
  if not (
    (select p.prosecdef is true
       and p.proconfig is not null
       and 'search_path=pg_catalog, public, auth, pg_temp'=any(p.proconfig)
       and not has_function_privilege('anon',p.oid,'EXECUTE')
       and not exists(select 1 from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) ax where ax.grantee=0 and ax.privilege_type='EXECUTE')
       and has_function_privilege('authenticated',p.oid,'EXECUTE')
     from pg_proc p where p.oid='public.get_manager_parlour_data(uuid)'::regprocedure)
  ) then
    raise exception 'Verification failed: Manager RPC security or execute grants are incorrect.';
  end if;
end
$verify$;

commit;
