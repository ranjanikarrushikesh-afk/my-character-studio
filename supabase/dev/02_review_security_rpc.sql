-- Parlour Saathi / Dev only
-- Migration 02: review privacy, ownership validation, and moderation-safe submission.
-- Does not change table grants, RLS policies, Storage, or existing review rows.
-- Run only after migration 01 in Parlour-Saathi-Dev.

begin;
set local search_path = pg_catalog, public, auth, pg_temp;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

do $preflight$
begin
  if to_regclass('public.reviews') is null
     or to_regclass('public.appointments') is null
     or to_regclass('public.customers') is null then
    raise exception 'Preflight failed: reviews, appointments, or customers table is missing.';
  end if;
  if not exists (select 1 from information_schema.columns where table_schema='public' and table_name='reviews' and column_name='is_approved')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='reviews' and column_name='customer_user_id')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='appointments' and column_name='customer_user_id')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='customers' and column_name='user_id') then
    raise exception 'Preflight failed: review/customer ownership columns do not match verified Dev schema.';
  end if;
end
$preflight$;

create or replace function public.get_my_submitted_reviews()
returns table (
  id uuid,
  parlour_id uuid,
  appointment_id uuid,
  customer_user_id uuid,
  rating integer,
  comment text,
  is_approved boolean,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
  select r.id, r.parlour_id, r.appointment_id, r.customer_user_id,
         r.rating, r.comment, r.is_approved, r.created_at
  from public.reviews r
  where auth.uid() is not null
    and r.customer_user_id = auth.uid()
  order by r.created_at desc, r.id;
$function$;

-- Public result intentionally omits appointment_id and customer_user_id.
create or replace function public.get_public_parlour_reviews(p_parlour_id uuid)
returns table (
  id uuid,
  parlour_id uuid,
  rating integer,
  comment text,
  is_approved boolean,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
  select r.id, r.parlour_id, r.rating, r.comment, r.is_approved, r.created_at
  from public.reviews r
  join public.parlours p on p.id = r.parlour_id
  left join public.organizations o on o.id = p.organization_id
  where r.parlour_id = p_parlour_id
    and r.is_approved is true
    and p.status = 'published'
    and (p.organization_id is null or o.status = 'active')
  order by r.created_at desc, r.id;
$function$;

create or replace function public.submit_customer_review(
  p_parlour_id uuid,
  p_appointment_id uuid,
  p_rating integer,
  p_comment text default null
)
returns table (
  id uuid,
  parlour_id uuid,
  appointment_id uuid,
  customer_user_id uuid,
  rating integer,
  comment text,
  is_approved boolean,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_user_id uuid := auth.uid();
  v_review public.reviews%rowtype;
  v_owns_appointment boolean;
begin
  if v_user_id is null then
    raise exception 'Authentication required.' using errcode = '28000';
  end if;
  if p_parlour_id is null or p_appointment_id is null then
    raise exception 'Parlour and appointment are required.' using errcode = '22004';
  end if;
  if p_rating is null or p_rating < 1 or p_rating > 5 then
    raise exception 'Rating must be between 1 and 5.' using errcode = '22023';
  end if;
  if length(coalesce(p_comment, '')) > 2000 then
    raise exception 'Review comment is too long.' using errcode = '22023';
  end if;

  select exists (
    select 1
    from public.appointments a
    left join public.customers c
      on c.id = a.customer_id and c.parlour_id = a.parlour_id
    where a.id = p_appointment_id
      and a.parlour_id = p_parlour_id
      and a.status = 'completed'
      and (a.customer_user_id = v_user_id or c.user_id = v_user_id)
  ) into v_owns_appointment;

  if not v_owns_appointment then
    raise exception 'Only the customer of a completed appointment can review it.' using errcode = '42501';
  end if;

  insert into public.reviews (
    parlour_id, appointment_id, customer_user_id, rating, comment, is_approved
  ) values (
    p_parlour_id, p_appointment_id, v_user_id, p_rating,
    nullif(btrim(coalesce(p_comment, '')), ''), false
  )
  returning * into v_review;

  return query
    select v_review.id, v_review.parlour_id, v_review.appointment_id,
           v_review.customer_user_id, v_review.rating, v_review.comment,
           v_review.is_approved, v_review.created_at;
exception
  when unique_violation then
    raise exception 'DUPLICATE_REVIEW' using errcode = '23505';
end;
$function$;

revoke all on function public.get_my_submitted_reviews() from public, anon;
grant execute on function public.get_my_submitted_reviews() to authenticated;

revoke all on function public.get_public_parlour_reviews(uuid) from public, anon;
grant execute on function public.get_public_parlour_reviews(uuid) to anon, authenticated;

revoke all on function public.submit_customer_review(uuid, uuid, integer, text) from public, anon;
grant execute on function public.submit_customer_review(uuid, uuid, integer, text) to authenticated;

comment on function public.get_my_submitted_reviews()
  is 'Returns only reviews submitted by the authenticated customer.';
comment on function public.get_public_parlour_reviews(uuid)
  is 'Returns approved public reviews without customer identity or appointment identifiers.';
comment on function public.submit_customer_review(uuid, uuid, integer, text)
  is 'Creates a review for the authenticated customer own completed appointment; always pending moderation.';

commit;

select jsonb_build_object(
  'database', current_database(),
  'migration', '02_review_security_rpc',
  'functions', coalesce((
    select jsonb_agg(jsonb_build_object(
      'signature', p.oid::regprocedure::text,
      'security_definer', p.prosecdef,
      'search_path', p.proconfig,
      'anon_execute', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'authenticated_execute', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'public_execute', exists (
        select 1 from aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) ax
        where ax.grantee = 0 and ax.privilege_type = 'EXECUTE'
      )
    ) order by p.proname)
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in (
        'get_my_submitted_reviews',
        'get_public_parlour_reviews',
        'submit_customer_review'
      )
  ), '[]'::jsonb),
  'review_rows_changed', false,
  'table_policies_changed', false,
  'table_grants_changed', false,
  'storage_changed', false
)::text as migration_verification;
