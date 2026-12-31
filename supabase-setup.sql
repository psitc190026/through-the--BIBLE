-- Through the Bible: friends and groups
-- Paste all of this into Supabase → SQL Editor → New query, then click Run.
-- Safe to run more than once.

-- 1. Tables ---------------------------------------------------------------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null default '' check (char_length(name) <= 60),
  updated_at timestamptz not null default now()
);

create table if not exists public.groups (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 60),
  owner uuid not null default auth.uid() references auth.users(id) on delete cascade,
  invite_code text not null unique default upper(substr(md5(gen_random_uuid()::text), 1, 6)),
  -- 'leader': only the owner and admins see members' progress
  -- 'all'   : every member sees everyone in the group
  visibility text not null default 'leader' check (visibility in ('leader', 'all')),
  created_at timestamptz not null default now()
);

create table if not exists public.members (
  group_id uuid not null references public.groups(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'member' check (role in ('owner', 'admin', 'member')),
  goals text[],  -- goals the leader chose for this member (empty = all)
  joined_at timestamptz not null default now(),
  primary key (group_id, user_id)
);
create index if not exists members_user_idx on public.members(user_id);

-- One summary row per person, written by the app. It holds only the goals that person chose to share.
create table if not exists public.progress (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

alter table public.profiles enable row level security;
alter table public.groups   enable row level security;
alter table public.members  enable row level security;
alter table public.progress enable row level security;

-- 2. Helper checks (run with owner rights so the rules below don't loop) ---
create or replace function public.my_role(g uuid) returns text
language sql stable security definer set search_path = public as $$
  select role from members where group_id = g and user_id = auth.uid()
$$;

-- Do I share any group with this person? (lets members see each other's names)
create or replace function public.shares_group(target uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from members me join members them on them.group_id = me.group_id
    where me.user_id = auth.uid() and them.user_id = target)
$$;

-- May I see this person's progress?
create or replace function public.can_view(target uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select target = auth.uid() or exists (
    select 1
    from members me
    join members them on them.group_id = me.group_id
    join groups gr on gr.id = me.group_id
    where me.user_id = auth.uid() and them.user_id = target
      and (me.role in ('owner', 'admin') or gr.visibility = 'all'))
$$;

-- 3. Access rules ---------------------------------------------------------
drop policy if exists "profiles read"   on public.profiles;
drop policy if exists "profiles insert" on public.profiles;
drop policy if exists "profiles update" on public.profiles;
create policy "profiles read"   on public.profiles for select to authenticated using (id = auth.uid() or public.shares_group(id));
create policy "profiles insert" on public.profiles for insert to authenticated with check (id = auth.uid());
create policy "profiles update" on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "groups read"   on public.groups;
drop policy if exists "groups create" on public.groups;
drop policy if exists "groups update" on public.groups;
drop policy if exists "groups delete" on public.groups;
create policy "groups read"   on public.groups for select to authenticated using (owner = auth.uid() or public.my_role(id) is not null);
create policy "groups create" on public.groups for insert to authenticated with check (owner = auth.uid());
create policy "groups update" on public.groups for update to authenticated using (public.my_role(id) = 'owner') with check (owner = auth.uid());
create policy "groups delete" on public.groups for delete to authenticated using (public.my_role(id) = 'owner');

drop policy if exists "members read"   on public.members;
drop policy if exists "members update" on public.members;
drop policy if exists "members delete" on public.members;
create policy "members read"   on public.members for select to authenticated using (public.my_role(group_id) is not null);
-- only the owner changes roles, and never their own row
create policy "members update" on public.members for update to authenticated
  using (public.my_role(group_id) = 'owner' and user_id <> auth.uid())
  with check (role in ('admin', 'member'));
-- leave a group yourself (unless you own it), or the owner removes someone
create policy "members delete" on public.members for delete to authenticated
  using ((user_id = auth.uid() and role <> 'owner') or (public.my_role(group_id) = 'owner' and user_id <> auth.uid()));
-- no insert rule: people join only through join_group() below, and owners are added automatically

drop policy if exists "progress read"   on public.progress;
drop policy if exists "progress insert" on public.progress;
drop policy if exists "progress update" on public.progress;
create policy "progress read"   on public.progress for select to authenticated using (public.can_view(user_id));
create policy "progress insert" on public.progress for insert to authenticated with check (user_id = auth.uid());
create policy "progress update" on public.progress for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

-- 4. Creating and joining groups -----------------------------------------
create or replace function public.add_owner_member() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into members (group_id, user_id, role) values (new.id, new.owner, 'owner')
  on conflict (group_id, user_id) do update set role = 'owner';
  return new;
end $$;
drop trigger if exists groups_add_owner on public.groups;
create trigger groups_add_owner after insert on public.groups
  for each row execute function public.add_owner_member();

alter table public.members add column if not exists goals text[];
drop function if exists public.join_group(text);
create or replace function public.join_group(code text, goals text[] default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare g uuid;
begin
  if auth.uid() is null then raise exception 'Please sign in first'; end if;
  select id into g from groups where invite_code = upper(trim(code));
  if g is null then raise exception 'Invite code not found'; end if;
  insert into members (group_id, user_id, goals) values (g, auth.uid(), goals)
  on conflict (group_id, user_id) do nothing;
  return g;
end $$;

-- The owner can make a fresh invite code (old one stops working)
create or replace function public.new_invite_code(g uuid) returns text
language plpgsql security definer set search_path = public as $$
declare c text;
begin
  if public.my_role(g) is distinct from 'owner' then raise exception 'Only the group owner can do this'; end if;
  c := upper(substr(md5(gen_random_uuid()::text), 1, 6));
  update groups set invite_code = c where id = g;
  return c;
end $$;

revoke all on function public.join_group(text, text[]) from public, anon;
revoke all on function public.new_invite_code(uuid) from public, anon;
grant execute on function public.join_group(text, text[]) to authenticated;
grant execute on function public.new_invite_code(uuid) to authenticated;
grant select, insert, update, delete on public.profiles, public.groups, public.members, public.progress to authenticated;
