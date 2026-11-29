-- NOVA COMMUNITY: public prompt and project gallery with private author controls.
create table if not exists public.nova_community_posts (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references auth.users(id) on delete cascade,
  author_label text not null default 'NOVA Creator' check (char_length(trim(author_label)) between 1 and 40),
  title text not null check (char_length(trim(title)) between 4 and 120),
  body text not null check (char_length(trim(body)) between 10 and 12000),
  category text not null default 'ideas'
    check (category in ('ideas','prompts','projects','questions','showcase')),
  status text not null default 'published'
    check (status in ('published','hidden')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.nova_community_comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.nova_community_posts(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  author_label text not null default 'NOVA Creator' check (char_length(trim(author_label)) between 1 and 40),
  body text not null check (char_length(trim(body)) between 1 and 3000),
  created_at timestamptz not null default now()
);
create table if not exists public.nova_community_reactions (
  post_id uuid not null references public.nova_community_posts(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(post_id,user_id)
);
create index if not exists nova_community_posts_feed_idx on public.nova_community_posts(status,created_at desc);
create index if not exists nova_community_posts_author_idx on public.nova_community_posts(author_id,created_at desc);
create index if not exists nova_community_comments_post_idx on public.nova_community_comments(post_id,created_at asc);
create index if not exists nova_community_comments_author_idx on public.nova_community_comments(author_id);
alter table public.nova_community_posts enable row level security;
alter table public.nova_community_comments enable row level security;
alter table public.nova_community_reactions enable row level security;
grant select,insert,update,delete on public.nova_community_posts to anon,authenticated;
grant select,insert,update,delete on public.nova_community_comments to anon,authenticated;
grant select,insert,delete on public.nova_community_reactions to anon,authenticated;
drop policy if exists nova_community_posts_read on public.nova_community_posts;
create policy nova_community_posts_read on public.nova_community_posts for select to anon,authenticated
using (status='published' or author_id=(select auth.uid()) or coalesce(((select auth.jwt())->'app_metadata'->>'role'),'') in ('support','admin'));
drop policy if exists nova_community_posts_insert on public.nova_community_posts;
create policy nova_community_posts_insert on public.nova_community_posts for insert to authenticated
with check(author_id=(select auth.uid()) and status='published');
drop policy if exists nova_community_posts_update on public.nova_community_posts;
create policy nova_community_posts_update on public.nova_community_posts for update to authenticated
using(author_id=(select auth.uid()) or coalesce(((select auth.jwt())->'app_metadata'->>'role'),'') in ('support','admin'))
with check(author_id=(select auth.uid()) or coalesce(((select auth.jwt())->'app_metadata'->>'role'),'') in ('support','admin'));
drop policy if exists nova_community_posts_delete on public.nova_community_posts;
create policy nova_community_posts_delete on public.nova_community_posts for delete to authenticated
using(author_id=(select auth.uid()) or coalesce(((select auth.jwt())->'app_metadata'->>'role'),'') in ('support','admin'));
drop policy if exists nova_community_comments_read on public.nova_community_comments;
create policy nova_community_comments_read on public.nova_community_comments for select to anon,authenticated
using(exists(select 1 from public.nova_community_posts p where p.id=post_id and p.status='published'));
drop policy if exists nova_community_comments_insert on public.nova_community_comments;
create policy nova_community_comments_insert on public.nova_community_comments for insert to authenticated
with check(author_id=(select auth.uid()) and exists(select 1 from public.nova_community_posts p where p.id=post_id and p.status='published'));
drop policy if exists nova_community_comments_delete on public.nova_community_comments;
create policy nova_community_comments_delete on public.nova_community_comments for delete to authenticated
using(author_id=(select auth.uid()) or coalesce(((select auth.jwt())->'app_metadata'->>'role'),'') in ('support','admin'));
drop policy if exists nova_community_reactions_read on public.nova_community_reactions;
create policy nova_community_reactions_read on public.nova_community_reactions for select to anon,authenticated using(true);
drop policy if exists nova_community_reactions_insert on public.nova_community_reactions;
create policy nova_community_reactions_insert on public.nova_community_reactions for insert to authenticated
with check(user_id=(select auth.uid()) and exists(select 1 from public.nova_community_posts p where p.id=post_id and p.status='published'));
drop policy if exists nova_community_reactions_delete on public.nova_community_reactions;
create policy nova_community_reactions_delete on public.nova_community_reactions for delete to authenticated
using(user_id=(select auth.uid()));
