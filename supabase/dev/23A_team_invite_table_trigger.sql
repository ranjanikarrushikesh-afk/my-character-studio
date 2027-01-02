-- Migration 23A: invitation table and Auth acceptance trigger. Run before 23B.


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

commit;
