-- NOVA AI: monthly token quota per authenticated account.
-- Default limit: 100,000 tokens per UTC calendar month.

create table if not exists public.nova_token_usage (
  user_id uuid primary key references auth.users(id) on delete cascade,
  period_start date not null,
  used_tokens bigint not null default 0 check (used_tokens >= 0),
  reserved_tokens bigint not null default 0 check (reserved_tokens >= 0),
  updated_at timestamptz not null default now()
);

alter table public.nova_token_usage enable row level security;
revoke all on public.nova_token_usage from anon, authenticated;
grant all on public.nova_token_usage to service_role;

create or replace function public.nova_usage_reserve(
  p_user_id uuid,
  p_reserved_tokens bigint
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period date := date_trunc('month', timezone('utc', now()))::date;
  v_limit constant bigint := 100000;
  v_row public.nova_token_usage%rowtype;
  v_reserve bigint := greatest(1, least(coalesce(p_reserved_tokens, 1), v_limit));
begin
  insert into public.nova_token_usage(user_id, period_start)
  values (p_user_id, v_period)
  on conflict (user_id) do nothing;

  select * into v_row
  from public.nova_token_usage
  where user_id = p_user_id
  for update;

  if v_row.period_start <> v_period then
    update public.nova_token_usage
      set period_start = v_period,
          used_tokens = 0,
          reserved_tokens = 0,
          updated_at = now()
      where user_id = p_user_id
      returning * into v_row;
  end if;

  if v_row.used_tokens + v_row.reserved_tokens + v_reserve > v_limit then
    return jsonb_build_object(
      'allowed', false,
      'limit_tokens', v_limit,
      'used_tokens', v_row.used_tokens,
      'reserved_tokens', v_row.reserved_tokens,
      'remaining_tokens', greatest(0, v_limit - v_row.used_tokens - v_row.reserved_tokens),
      'period_start', v_period
    );
  end if;

  update public.nova_token_usage
    set reserved_tokens = reserved_tokens + v_reserve,
        updated_at = now()
    where user_id = p_user_id
    returning * into v_row;

  return jsonb_build_object(
    'allowed', true,
    'limit_tokens', v_limit,
    'used_tokens', v_row.used_tokens,
    'reserved_tokens', v_row.reserved_tokens,
    'remaining_tokens', greatest(0, v_limit - v_row.used_tokens - v_row.reserved_tokens),
    'period_start', v_period
  );
end;
$$;

create or replace function public.nova_usage_settle(
  p_user_id uuid,
  p_period_start date,
  p_reserved_tokens bigint,
  p_actual_tokens bigint
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_limit constant bigint := 100000;
  v_row public.nova_token_usage%rowtype;
begin
  update public.nova_token_usage
    set reserved_tokens = greatest(0, reserved_tokens - greatest(0, coalesce(p_reserved_tokens, 0))),
        used_tokens = used_tokens + greatest(0, coalesce(p_actual_tokens, 0)),
        updated_at = now()
    where user_id = p_user_id and period_start = p_period_start
    returning * into v_row;

  if not found then
    return jsonb_build_object('period_changed', true);
  end if;

  return jsonb_build_object(
    'limit_tokens', v_limit,
    'used_tokens', v_row.used_tokens,
    'reserved_tokens', v_row.reserved_tokens,
    'remaining_tokens', greatest(0, v_limit - v_row.used_tokens - v_row.reserved_tokens),
    'period_start', v_row.period_start
  );
end;
$$;

create or replace function public.nova_get_my_balance()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_period date := date_trunc('month', timezone('utc', now()))::date;
  v_limit constant bigint := 100000;
  v_row public.nova_token_usage%rowtype;
begin
  if v_user is null then
    raise exception 'Not authenticated' using errcode = '28000';
  end if;

  insert into public.nova_token_usage(user_id, period_start)
  values (v_user, v_period)
  on conflict (user_id) do nothing;

  select * into v_row
  from public.nova_token_usage
  where user_id = v_user
  for update;

  if v_row.period_start <> v_period then
    update public.nova_token_usage
      set period_start = v_period,
          used_tokens = 0,
          reserved_tokens = 0,
          updated_at = now()
      where user_id = v_user
      returning * into v_row;
  end if;

  return jsonb_build_object(
    'limit_tokens', v_limit,
    'used_tokens', v_row.used_tokens,
    'reserved_tokens', v_row.reserved_tokens,
    'remaining_tokens', greatest(0, v_limit - v_row.used_tokens - v_row.reserved_tokens),
    'period_start', v_row.period_start
  );
end;
$$;

revoke all on function public.nova_usage_reserve(uuid, bigint) from public, anon, authenticated;
revoke all on function public.nova_usage_settle(uuid, date, bigint, bigint) from public, anon, authenticated;
revoke all on function public.nova_get_my_balance() from public, anon;
grant execute on function public.nova_usage_reserve(uuid, bigint) to service_role;
grant execute on function public.nova_usage_settle(uuid, date, bigint, bigint) to service_role;
grant execute on function public.nova_get_my_balance() to authenticated;
