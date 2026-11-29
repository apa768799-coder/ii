-- Optimize NOVA support RLS policies and foreign-key lookups.
drop policy if exists nova_support_ticket_select on public.nova_support_tickets;
create policy nova_support_ticket_select
  on public.nova_support_tickets for select to authenticated
  using (
    user_id = (select auth.uid())
    or coalesce(((select auth.jwt()) -> 'app_metadata' ->> 'role'), '') in ('support','admin')
  );

drop policy if exists nova_support_ticket_staff_update on public.nova_support_tickets;
create policy nova_support_ticket_staff_update
  on public.nova_support_tickets for update to authenticated
  using (coalesce(((select auth.jwt()) -> 'app_metadata' ->> 'role'), '') in ('support','admin'))
  with check (coalesce(((select auth.jwt()) -> 'app_metadata' ->> 'role'), '') in ('support','admin'));

drop policy if exists nova_support_message_select on public.nova_support_messages;
create policy nova_support_message_select
  on public.nova_support_messages for select to authenticated
  using (
    exists (
      select 1 from public.nova_support_tickets t
      where t.id = ticket_id
        and (
          t.user_id = (select auth.uid())
          or coalesce(((select auth.jwt()) -> 'app_metadata' ->> 'role'), '') in ('support','admin')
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
          or coalesce(((select auth.jwt()) -> 'app_metadata' ->> 'role'), '') in ('support','admin')
        )
    )
  );

create index if not exists nova_support_messages_author_idx
  on public.nova_support_messages(author_id);
