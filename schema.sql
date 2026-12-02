-- Content Calendar — Supabase setup
-- Paste this whole file into Supabase > SQL Editor > New query > Run.
-- BEFORE the first run: change 'CHANGE-ME' near the bottom to your own owner PIN.
-- Safe to run again after updates: it keeps your data and your existing PIN.

create extension if not exists pgcrypto with schema extensions;

-- ---------- Brands ----------
create table if not exists public.brands (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  color text not null default '#6b5bd2',
  logo_url text,
  created_at timestamptz not null default now()
);

-- ---------- Team members (names for "Assigned to") ----------
create table if not exists public.team_members (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) > 0),
  created_at timestamptz not null default now()
);
create unique index if not exists team_members_name_idx on public.team_members (lower(name));

-- ---------- Posts ----------
create table if not exists public.posts (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands(id) on delete cascade,
  post_date date not null,
  post_time text,                                   -- optional, 'HH:MM'
  platforms text[] not null default '{}',           -- facebook | instagram | red | whatsapp
  caption text not null check (length(trim(caption)) > 0),
  platform_captions jsonb not null default '{}',    -- optional per-platform overrides
  media jsonb not null default '[]',                -- [{url, type: 'image'|'video'}]
  hashtags text,
  assignee text,
  notes text,
  status text not null default 'draft'
    check (status in ('draft','pending','approved','posted')),
  review_note text,                                 -- owner's feedback when sending back
  live_url text,                                    -- only for posted
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists posts_date_idx on public.posts(post_date);

-- ---------- Owner PIN (private schema is not exposed to the API) ----------
create schema if not exists private;
create table if not exists private.settings (
  id int primary key default 1 check (id = 1),
  pin_hash text not null
);
alter table private.settings enable row level security; -- no policies: only the PIN functions can read it

-- Team cannot set 'approved' themselves; editing an approved post sends it back to pending.
create or replace function public.guard_post_status() returns trigger
language plpgsql as $$
declare approving boolean := coalesce(current_setting('app.approving', true), '') = 'yes';
begin
  new.updated_at := now();
  if approving then return new; end if;

  if tg_op = 'INSERT' then
    if new.status in ('approved','posted') then new.status := 'draft'; end if;
    return new;
  end if;

  -- content changed on an approved/posted post -> needs approval again
  if old.status in ('approved','posted') and (
       new.caption is distinct from old.caption or
       new.platform_captions is distinct from old.platform_captions or
       new.media is distinct from old.media or
       new.platforms is distinct from old.platforms or
       new.brand_id is distinct from old.brand_id or
       new.hashtags is distinct from old.hashtags) then
    new.status := 'pending';
    return new;
  end if;

  if new.status = 'approved' and old.status not in ('approved','posted') then
    raise exception 'Only the owner can approve posts';
  end if;
  if new.status = 'posted' and old.status not in ('approved','posted') then
    raise exception 'Post must be approved before it is marked as posted';
  end if;
  return new;
end $$;

drop trigger if exists guard_post_status on public.posts;
create trigger guard_post_status before insert or update on public.posts
  for each row execute function public.guard_post_status();

create or replace function public.check_pin(p_pin text) returns boolean
language sql security definer set search_path = public, extensions as $$
  select exists(select 1 from private.settings where pin_hash = crypt(p_pin, pin_hash));
$$;

-- p_decision: 'approve' or 'reject' (reject sends back to draft with a note)
create or replace function public.review_post(p_id uuid, p_pin text, p_decision text, p_note text default null)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.check_pin(p_pin) then raise exception 'Wrong PIN'; end if;
  perform set_config('app.approving', 'yes', true);
  update public.posts
     set status = case when p_decision = 'approve' then 'approved' else 'draft' end,
         review_note = nullif(trim(coalesce(p_note, '')), '')
   where id = p_id;
end $$;

-- ---------- Settings changes (brands, team members) need the PIN ----------
create or replace function public.save_brand(p_pin text, p_id uuid, p_name text, p_color text, p_logo_url text)
returns public.brands language plpgsql security definer set search_path = public, extensions as $$
declare r public.brands;
begin
  if not public.check_pin(p_pin) then raise exception 'Wrong PIN'; end if;
  if p_id is null then
    insert into public.brands (name, color, logo_url) values (trim(p_name), p_color, p_logo_url) returning * into r;
  else
    update public.brands set name = trim(p_name), color = p_color, logo_url = p_logo_url where id = p_id returning * into r;
  end if;
  return r;
end $$;

create or replace function public.delete_brand(p_pin text, p_id uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.check_pin(p_pin) then raise exception 'Wrong PIN'; end if;
  delete from public.brands where id = p_id;
end $$;

create or replace function public.add_member(p_pin text, p_name text) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.check_pin(p_pin) then raise exception 'Wrong PIN'; end if;
  insert into public.team_members (name) values (trim(p_name)) on conflict (lower(name)) do nothing;
end $$;

create or replace function public.remove_member(p_pin text, p_id uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.check_pin(p_pin) then raise exception 'Wrong PIN'; end if;
  delete from public.team_members where id = p_id;
end $$;

-- ---------- Access (no logins) ----------
-- Posts: anyone with the link can view and edit. Brands and team: view only; changes go through the PIN functions above.
alter table public.brands enable row level security;
alter table public.posts enable row level security;
alter table public.team_members enable row level security;
drop policy if exists "link access" on public.brands;
drop policy if exists "link access" on public.posts;
drop policy if exists "read" on public.brands;
drop policy if exists "read" on public.team_members;
create policy "read" on public.brands for select to anon, authenticated using (true);
create policy "read" on public.team_members for select to anon, authenticated using (true);
create policy "link access" on public.posts for all to anon, authenticated using (true) with check (true);
-- Table access for the website (needed when new tables are not exposed automatically)
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on public.posts to anon, authenticated;
grant select on public.brands, public.team_members to anon, authenticated;
grant execute on function public.check_pin(text) to anon, authenticated;
grant execute on function public.review_post(uuid, text, text, text) to anon, authenticated;
grant execute on function public.save_brand(text, uuid, text, text, text) to anon, authenticated;
grant execute on function public.delete_brand(text, uuid) to anon, authenticated;
grant execute on function public.add_member(text, text) to anon, authenticated;
grant execute on function public.remove_member(text, uuid) to anon, authenticated;

-- ---------- Storage for visuals and logos ----------
insert into storage.buckets (id, name, public) values ('media', 'media', true)
  on conflict (id) do nothing;
drop policy if exists "media read" on storage.objects;
drop policy if exists "media upload" on storage.objects;
create policy "media read"   on storage.objects for select to anon, authenticated using (bucket_id = 'media');
create policy "media upload" on storage.objects for insert to anon, authenticated with check (bucket_id = 'media');

-- ---------- Your owner PIN (set on the first run only) ----------
insert into private.settings (id, pin_hash) values (1, extensions.crypt('CHANGE-ME', extensions.gen_salt('bf')))
  on conflict (id) do nothing;
-- To change the PIN later, run this line on its own:
-- update private.settings set pin_hash = extensions.crypt('NEW-PIN', extensions.gen_salt('bf')) where id = 1;
