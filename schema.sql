-- Content Calendar — Supabase setup
-- Paste this whole file into Supabase > SQL Editor > New query > Run. Run it once.
-- BEFORE running: change 'CHANGE-ME' near the bottom to your own approval PIN.

create extension if not exists pgcrypto with schema extensions;

-- ---------- Brands ----------
create table if not exists public.brands (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  color text not null default '#6b5bd2',
  logo_url text,
  created_at timestamptz not null default now()
);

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

-- ---------- Access: anyone with the link can view and edit (no logins) ----------
alter table public.brands enable row level security;
alter table public.posts enable row level security;
drop policy if exists "link access" on public.brands;
drop policy if exists "link access" on public.posts;
create policy "link access" on public.brands for all to anon, authenticated using (true) with check (true);
create policy "link access" on public.posts  for all to anon, authenticated using (true) with check (true);
grant execute on function public.check_pin(text) to anon, authenticated;
grant execute on function public.review_post(uuid, text, text, text) to anon, authenticated;

-- ---------- Storage for visuals and logos ----------
insert into storage.buckets (id, name, public) values ('media', 'media', true)
  on conflict (id) do nothing;
drop policy if exists "media read" on storage.objects;
drop policy if exists "media upload" on storage.objects;
create policy "media read"   on storage.objects for select to anon, authenticated using (bucket_id = 'media');
create policy "media upload" on storage.objects for insert to anon, authenticated with check (bucket_id = 'media');

-- ---------- Your approval PIN ----------
insert into private.settings (id, pin_hash) values (1, crypt('CHANGE-ME', gen_salt('bf')))
  on conflict (id) do update set pin_hash = excluded.pin_hash;
