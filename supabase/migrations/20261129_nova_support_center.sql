-- NOVA AI Support Center
-- Customers can only read and create their own tickets/messages.
-- Staff access is granted only through trusted auth.users.app_metadata.

create table if not exists public.nova_support_tickets (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  subject text not null check (char_length(trim(subject)) between 4 and 120),
  category text not null default 'general'
    check (category in ('general','billing','technical','account','security','feature')),
  status text not null default 'open'
    check (status in ('open','in_progress','answered','closed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.nova_support_messages (
  id uuid primary key default gen_random_uuid(),
  ticket_id uuid not null references public.nova_support_tickets(id) on delete cascade,
  author_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(trim(body)) between 1 and 8000),
  created_at timestamptz not null default now()
);

create index if not exists nova_support_tickets_user_created_idx
  on public.nova_support_tickets(user_id, created_at desc);
create index if not exists nova_support_messages_ticket_created_idx
  on public.nova_support_messages(ticket_id, created_at asc);

alter table public.nova_support_tickets enable row level security;
alter table public.nova_support_messages enable row level security;

grant select, insert, update on public.nova_support_tickets to authenticated;
grant select, insert on public.nova_support_messages to authenticated;
revoke all on public.nova_support_tickets from anon;
revoke all on public.nova_support_messages from anon;

drop policy if exists nova_support_ticket_select on public.nova_support_tickets;
create policy nova_support_ticket_select
  on public.nova_support_tickets for select to authenticated
  using (
    user_id = (select auth.uid())
    or coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') in ('support','admin')
  );

drop policy if exists nova_support_ticket_insert on public.nova_support_tickets;
create policy nova_support_ticket_insert
  on public.nova_support_tickets for insert to authenticated
  with check (user_id = (select auth.uid()));

drop policy if exists nova_support_ticket_staff_update on public.nova_support_tickets;
create policy nova_support_ticket_staff_update
  on public.nova_support_tickets for update to authenticated
  using (coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') in ('support','admin'))
  with check (coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') in ('support','admin'));

drop policy if exists nova_support_message_select on public.nova_support_messages;
create policy nova_support_message_select
  on public.nova_support_messages for select to authenticated
  using (
    exists (
      select 1 from public.nova_support_tickets t
      where t.id = ticket_id
        and (
          t.user_id = (select auth.uid())
          or coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') in ('support','admin')
        )
    )
  );

drop policy if exists nova_support_message_insert on public.nova_support_messages;
create policy nova_support_message_insert
  on public.nova_support_messages for insert to authenticated
  with check (
    author_id = (select auth.uid())
    and exists (
      select 1 from public.nova_support_tickets t
      where t.id = ticket_id
        and (
          (t.user_id = (select auth.uid()) and t.status <> 'closed')
          or coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') in ('support','admin')
        )
    )
  );

create or replace function public.nova_support_touch_ticket()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.nova_support_tickets
     set updated_at = now()
   where id = new.ticket_id;
  return new;
end;
$$;

revoke all on function public.nova_support_touch_ticket() from public, anon, authenticated;

drop trigger if exists nova_support_message_touch_ticket on public.nova_support_messages;
create trigger nova_support_message_touch_ticket
  after insert on public.nova_support_messages
  for each row execute function public.nova_support_touch_ticket();
