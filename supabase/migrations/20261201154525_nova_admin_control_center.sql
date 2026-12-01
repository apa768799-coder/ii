-- NOVA AI Control Center schema.
-- Admin access is provisioned out-of-band for the project owner; never seed admin UIDs in public client code.

create table if not exists public.nova_admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  note text
);
alter table public.nova_admin_users enable row level security;
revoke all on table public.nova_admin_users from public, anon, authenticated;
grant all on table public.nova_admin_users to service_role;

create table if not exists public.nova_admin_events (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users(id) on delete set null,
  feature text not null check (char_length(feature) between 1 and 40),
  model text,
  success boolean not null,
  status_code integer,
  duration_ms integer check (duration_ms is null or duration_ms >= 0),
  error_code text,
  created_at timestamptz not null default now()
);
create index if not exists nova_admin_events_created_idx
  on public.nova_admin_events (created_at desc);
create index if not exists nova_admin_events_model_created_idx
  on public.nova_admin_events (model, created_at desc)
  where model is not null;
alter table public.nova_admin_events enable row level security;
revoke all on table public.nova_admin_events from public, anon, authenticated;
grant all on table public.nova_admin_events to service_role;
