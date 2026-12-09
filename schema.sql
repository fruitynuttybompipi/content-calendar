-- Content Calendar — Supabase setup (Google sign-in version)
-- Paste this whole file into Supabase > SQL Editor > New query > Run.
-- BEFORE the first run: edit the two lines in "Your company" at the bottom.
-- Safe to run again after updates: it keeps your posts, brands and team.

create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;

-- ---------- Company settings (not exposed to the website) ----------
create table if not exists private.app_config (
  id int primary key default 1 check (id = 1),
  email_domain text not null            -- e.g. 'yourbrand.com'
);
alter table private.app_config enable row level security;

-- ---------- Brands ----------
create table if not exists public.brands (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  color text not null default '#6b5bd2',
  logo_url text,
  created_at timestamptz not null default now()
);

-- ---------- Team members (who can sign in; names for "Assigned to") ----------
create table if not exists public.team_members (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) > 0),
  created_at timestamptz not null default now()
);
alter table public.team_members add column if not exists email text;
alter table public.team_members add column if not exists is_owner boolean not null default false;
drop index if exists public.team_members_name_idx;
create unique index if not exists team_members_email_idx on public.team_members (lower(email)) where email is not null;

-- ---------- Posts ----------
create table if not exists public.posts (
  id uuid primary key default gen_random_uuid(),
  brand_id uuid not null references public.brands(id) on delete cascade,
  post_date date not null,
  post_time text,                                   -- optional, 'HH:MM'
  platforms text[] not null default '{}',           -- facebook | instagram | red | whatsapp
  caption text not null check (length(trim(caption)) > 0),
  platform_captions jsonb not null default '{}',    -- optional per-platform overrides
  media jsonb not null default '[]',                -- [{url, thumb, type: 'image'|'video'}]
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
alter table public.posts add column if not exists created_by text;
alter table public.posts add column if not exists updated_by text;
alter table public.posts add column if not exists video_url text;    -- link to a video kept elsewhere (Drive, YouTube)
alter table public.posts add column if not exists reviewed_at timestamptz; -- when the owner last approved or sent it back (team Updates)
alter table public.posts add column if not exists prev jsonb;            -- content as last approved, kept while an edit waits for re-approval
create index if not exists posts_date_idx on public.posts(post_date);

-- ---------- Who is signed in ----------
create or replace function public.my_email() returns text
language sql stable as $$ select lower(coalesce(auth.jwt() ->> 'email', '')) $$;

-- A member: company-domain Google account that is in the team list.
create or replace function public.is_member() returns boolean
language sql stable security definer set search_path = public as $$
  select split_part(public.my_email(), '@', 2) = (select lower(email_domain) from private.app_config where id = 1)
     and exists (select 1 from public.team_members where lower(email) = public.my_email());
$$;

create or replace function public.is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_member() and exists (select 1 from public.team_members where lower(email) = public.my_email() and is_owner);
$$;

create or replace function public.whoami() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('email', public.my_email(), 'member', public.is_member(), 'owner', public.is_owner(),
    'name', (select name from public.team_members where lower(email) = public.my_email()));
$$;

-- Storage meter for the owner's Settings page.
create or replace function public.storage_usage() returns json
language sql stable security definer set search_path = public, storage as $$
  select case when public.is_owner() then json_build_object(
    'files_bytes', coalesce((select sum((metadata ->> 'size')::bigint) from storage.objects where bucket_id = 'media'), 0),
    'files_count', (select count(*) from storage.objects where bucket_id = 'media'),
    'db_bytes', pg_database_size(current_database())) end;
$$;

-- ---------- Approval rules (enforced for everyone) ----------
-- Only the owner can approve; editing an approved post sends it back to pending.
create or replace function public.guard_post_status() returns trigger
language plpgsql as $$
declare owner boolean := public.is_owner();
begin
  new.updated_at := now();
  new.updated_by := nullif(public.my_email(), '');
  if tg_op = 'INSERT' then
    new.created_by := nullif(public.my_email(), '');
    new.reviewed_at := null;
    new.prev := null;
    if new.status in ('approved','posted') and not owner then new.status := 'draft'; end if;
    return new;
  end if;
  new.created_by := old.created_by;
  new.reviewed_at := old.reviewed_at;
  new.prev := old.prev;
  if new.status = 'approved' and old.status is distinct from 'approved' then new.prev := null; end if;
  if owner and new.status is distinct from old.status
     and (new.status = 'approved' or (old.status = 'pending' and new.status = 'draft')) then
    new.reviewed_at := now();
  end if;

  if old.status in ('approved','posted') and new.status in ('approved','posted') and (
       new.caption is distinct from old.caption or
       new.platform_captions is distinct from old.platform_captions or
       new.media is distinct from old.media or
       new.platforms is distinct from old.platforms or
       new.brand_id is distinct from old.brand_id or
       new.hashtags is distinct from old.hashtags or
       new.video_url is distinct from old.video_url) and not owner then
    new.status := 'pending';
    -- keep what the owner approved, so they can see what changed
    new.prev := coalesce(old.prev, jsonb_build_object('caption', old.caption, 'platform_captions', old.platform_captions,
      'media', old.media, 'platforms', old.platforms, 'brand_id', old.brand_id, 'hashtags', old.hashtags, 'video_url', old.video_url));
    return new;
  end if;

  if new.status = 'approved' and old.status not in ('approved','posted') and not owner then
    raise exception 'Only the owner can approve posts';
  end if;
  if new.status = 'posted' and old.status not in ('approved','posted') and not owner then
    raise exception 'Post must be approved before it is marked as posted';
  end if;
  return new;
end $$;

drop trigger if exists guard_post_status on public.posts;
create trigger guard_post_status before insert or update on public.posts
  for each row execute function public.guard_post_status();

-- ---------- Remove the old PIN system ----------
drop function if exists public.check_pin(text);
drop function if exists public.review_post(uuid, text, text, text);
drop function if exists public.save_brand(text, uuid, text, text, text);
drop function if exists public.delete_brand(text, uuid);
drop function if exists public.add_member(text, text);
drop function if exists public.remove_member(text, uuid);
drop table if exists private.settings;

-- ---------- Access: signed-in team members only ----------
alter table public.brands enable row level security;
alter table public.posts enable row level security;
alter table public.team_members enable row level security;
drop policy if exists "link access" on public.brands;
drop policy if exists "link access" on public.posts;
drop policy if exists "read" on public.brands;
drop policy if exists "read" on public.team_members;
drop policy if exists "members read" on public.brands;
drop policy if exists "owner writes" on public.brands;
drop policy if exists "members read" on public.team_members;
drop policy if exists "owner writes" on public.team_members;
drop policy if exists "members" on public.posts;
create policy "members read" on public.brands for select to authenticated using (public.is_member());
create policy "owner writes" on public.brands for all to authenticated using (public.is_owner()) with check (public.is_owner());
create policy "members read" on public.team_members for select to authenticated using (public.is_member());
create policy "owner writes" on public.team_members for all to authenticated using (public.is_owner()) with check (public.is_owner());
create policy "members" on public.posts for all to authenticated using (public.is_member()) with check (public.is_member());

revoke all on public.posts, public.brands, public.team_members from anon;
-- Public view: anyone with the link can see approved and posted posts (read-only), and brands.
drop policy if exists "public read approved" on public.posts;
drop policy if exists "public read" on public.brands;
create policy "public read approved" on public.posts for select to anon, authenticated using (status in ('approved','posted'));
create policy "public read" on public.brands for select to anon, authenticated using (true);
grant select on public.posts, public.brands to anon;
grant usage on schema public to authenticated;
grant select, insert, update, delete on public.posts, public.brands, public.team_members to authenticated;

-- ---------- Telegram IDs for team alerts (owner only; the alerts themselves are in PINPIN's whatsapp.sql) ----------
create table if not exists public.member_telegram (
  email text primary key,
  chat_id text not null check (chat_id ~ '^-?[0-9]{3,20}$')
);
alter table public.member_telegram enable row level security;
drop policy if exists "owner only" on public.member_telegram;
create policy "owner only" on public.member_telegram for all to authenticated using (public.is_owner()) with check (public.is_owner());
revoke all on public.member_telegram from anon;
grant select, insert, update, delete on public.member_telegram to authenticated;
revoke execute on function public.is_member(), public.is_owner(), public.whoami(), public.storage_usage() from public, anon;
grant execute on function public.my_email(), public.is_member(), public.is_owner(), public.whoami(), public.storage_usage() to authenticated;

-- ---------- Storage for visuals and logos ----------
-- Files are public by link (hard-to-guess names); only team members can upload.
insert into storage.buckets (id, name, public) values ('media', 'media', true)
  on conflict (id) do nothing;
drop policy if exists "media read" on storage.objects;
drop policy if exists "media upload" on storage.objects;
create policy "media read" on storage.objects for select to anon, authenticated using (bucket_id = 'media');
create policy "media upload" on storage.objects for insert to authenticated with check (bucket_id = 'media' and public.is_member());

-- ---------- Your company (edit before the first run) ----------
insert into private.app_config (id, email_domain) values (1, 'YOUR-DOMAIN.com')
  on conflict (id) do nothing;
insert into public.team_members (name, email, is_owner) values ('Owner', 'you@YOUR-DOMAIN.com', true)
  on conflict (lower(email)) where email is not null do update set is_owner = true;
