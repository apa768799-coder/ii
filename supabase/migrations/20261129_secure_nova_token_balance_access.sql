-- Remove the direct client-executable balance RPC.
-- The nova-balance Edge Function validates the user and reads the row using service_role.
drop function if exists public.nova_get_my_balance();

revoke all on table public.nova_token_usage from anon, authenticated;
grant all on table public.nova_token_usage to service_role;

drop policy if exists nova_token_usage_select_own on public.nova_token_usage;
create policy nova_token_usage_select_own
  on public.nova_token_usage
  for select
  to authenticated
  using ((select auth.uid()) = user_id);
