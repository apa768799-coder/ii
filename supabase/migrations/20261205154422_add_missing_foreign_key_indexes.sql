-- Add covering indexes for foreign keys flagged by the Supabase performance advisor.
create index if not exists nova_admin_events_actor_user_id_idx
  on public.nova_admin_events (actor_user_id);

create index if not exists nova_promo_redemptions_code_idx
  on public.nova_promo_redemptions (code);
