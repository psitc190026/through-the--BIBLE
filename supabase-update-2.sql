-- Through the Bible: update 2 — choose which goals each friend does
-- Paste into Supabase → SQL Editor → New query, then click Run. Safe to run more than once.

-- Goals the leader chose for each member (empty = all goals)
alter table public.members add column if not exists goals text[];

-- Joining can carry the goals picked on the invite link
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
revoke all on function public.join_group(text, text[]) from public, anon;
grant execute on function public.join_group(text, text[]) to authenticated;
