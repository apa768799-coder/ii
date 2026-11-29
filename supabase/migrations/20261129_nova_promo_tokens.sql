-- NOVA AI promo-token system
-- Promo NOVA1000000 gives 1,000,000 non-expiring bonus tokens.
-- First 100 account redemptions; one redemption per account.

alter table public.nova_token_usage
  add column if not exists promo_tokens bigint not null default 0 check (promo_tokens >= 0),
  add column if not exists reserved_promo_tokens bigint not null default 0 check (reserved_promo_tokens >= 0);

create table if not exists public.nova_promo_codes (
  code text primary key,
  bonus_tokens bigint not null check (bonus_tokens > 0),
  max_redemptions integer not null check (max_redemptions > 0),
  redeemed_count integer not null default 0 check (redeemed_count >= 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.nova_promo_redemptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  code text not null references public.nova_promo_codes(code),
  bonus_tokens bigint not null check (bonus_tokens > 0),
  redeemed_at timestamptz not null default now(),
  unique (user_id, code)
);

alter table public.nova_promo_codes enable row level security;
alter table public.nova_promo_redemptions enable row level security;
revoke all on public.nova_promo_codes from anon, authenticated;
revoke all on public.nova_promo_redemptions from anon, authenticated;
grant all on public.nova_promo_codes to service_role;
grant all on public.nova_promo_redemptions to service_role;

insert into public.nova_promo_codes(code, bonus_tokens, max_redemptions, is_active)
values ('NOVA1000000', 1000000, 100, true)
on conflict (code) do nothing;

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
  v_request bigint := greatest(1, coalesce(p_reserved_tokens, 1));
  v_month_available bigint;
  v_promo_available bigint;
  v_month_reserve bigint;
  v_promo_reserve bigint;
begin
  if p_user_id is null then
    return jsonb_build_object('allowed', false, 'error', 'not_authenticated');
  end if;

  insert into public.nova_token_usage(user_id, period_start)
  values (p_user_id, v_period)
  on conflict (user_id) do nothing;

  select * into v_row from public.nova_token_usage where user_id = p_user_id for update;

  if v_row.period_start <> v_period then
    update public.nova_token_usage
      set period_start = v_period, used_tokens = 0, reserved_tokens = 0,
          reserved_promo_tokens = 0, updated_at = now()
      where user_id = p_user_id returning * into v_row;
  end if;

  v_month_available := greatest(0, v_limit - v_row.used_tokens - v_row.reserved_tokens);
  v_promo_available := greatest(0, v_row.promo_tokens - v_row.reserved_promo_tokens);
  v_month_reserve := least(v_request, v_month_available);
  v_promo_reserve := v_request - v_month_reserve;

  if v_promo_reserve > v_promo_available then
    return jsonb_build_object(
      'allowed', false, 'limit_tokens', v_limit, 'used_tokens', v_row.used_tokens,
      'reserved_tokens', v_row.reserved_tokens, 'promo_tokens', v_row.promo_tokens,
      'reserved_promo_tokens', v_row.reserved_promo_tokens,
      'monthly_remaining_tokens', v_month_available,
      'promo_remaining_tokens', v_promo_available,
      'remaining_tokens', v_month_available + v_promo_available,
      'period_start', v_period
    );
  end if;

  update public.nova_token_usage
    set reserved_tokens = reserved_tokens + v_month_reserve,
        reserved_promo_tokens = reserved_promo_tokens + v_promo_reserve,
        updated_at = now()
    where user_id = p_user_id returning * into v_row;

  return jsonb_build_object(
    'allowed', true, 'limit_tokens', v_limit, 'used_tokens', v_row.used_tokens,
    'reserved_tokens', v_row.reserved_tokens, 'promo_tokens', v_row.promo_tokens,
    'reserved_promo_tokens', v_row.reserved_promo_tokens,
    'monthly_remaining_tokens', greatest(0, v_limit - v_row.used_tokens - v_row.reserved_tokens),
    'promo_remaining_tokens', greatest(0, v_row.promo_tokens - v_row.reserved_promo_tokens),
    'remaining_tokens',
      greatest(0, v_limit - v_row.used_tokens - v_row.reserved_tokens)
      + greatest(0, v_row.promo_tokens - v_row.reserved_promo_tokens),
    'monthly_reserved_tokens', v_month_reserve, 'promo_reserved_tokens', v_promo_reserve,
    'period_start', v_period
  );
end;
$$;

drop function if exists public.nova_usage_settle(uuid, date, bigint, bigint);
create or replace function public.nova_usage_settle(
  p_user_id uuid,
  p_period_start date,
  p_monthly_reserved_tokens bigint,
  p_promo_reserved_tokens bigint,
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
  v_month_reserved bigint := greatest(0, coalesce(p_monthly_reserved_tokens, 0));
  v_promo_reserved bigint := greatest(0, coalesce(p_promo_reserved_tokens, 0));
  v_actual bigint := least(greatest(0, coalesce(p_actual_tokens, 0)), v_month_reserved + v_promo_reserved);
  v_month_actual bigint;
  v_promo_actual bigint;
begin
  select * into v_row from public.nova_token_usage
   where user_id = p_user_id and period_start = p_period_start for update;

  if not found then return jsonb_build_object('period_changed', true); end if;

  v_month_actual := least(v_actual, v_month_reserved);
  v_promo_actual := least(greatest(0, v_actual - v_month_actual), v_promo_reserved);

  update public.nova_token_usage
    set reserved_tokens = greatest(0, reserved_tokens - v_month_reserved),
        reserved_promo_tokens = greatest(0, reserved_promo_tokens - v_promo_reserved),
        used_tokens = used_tokens + v_month_actual,
        promo_tokens = greatest(0, promo_tokens - v_promo_actual),
        updated_at = now()
    where user_id = p_user_id returning * into v_row;

  return jsonb_build_object(
    'limit_tokens', v_limit, 'used_tokens', v_row.used_tokens,
    'reserved_tokens', v_row.reserved_tokens, 'promo_tokens', v_row.promo_tokens,
    'reserved_promo_tokens', v_row.reserved_promo_tokens,
    'monthly_remaining_tokens', greatest(0, v_limit - v_row.used_tokens - v_row.reserved_tokens),
    'promo_remaining_tokens', greatest(0, v_row.promo_tokens - v_row.reserved_promo_tokens),
    'remaining_tokens',
      greatest(0, v_limit - v_row.used_tokens - v_row.reserved_tokens)
      + greatest(0, v_row.promo_tokens - v_row.reserved_promo_tokens),
    'period_start', v_row.period_start
  );
end;
$$;

create or replace function public.nova_redeem_promo(p_user_id uuid, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period date := date_trunc('month', timezone('utc', now()))::date;
  v_code public.nova_promo_codes%rowtype;
  v_usage public.nova_token_usage%rowtype;
  v_normalized_code text := upper(trim(coalesce(p_code, '')));
begin
  if p_user_id is null then return jsonb_build_object('success', false, 'error', 'not_authenticated'); end if;

  select * into v_code from public.nova_promo_codes where code = v_normalized_code for update;
  if not found or not v_code.is_active then return jsonb_build_object('success', false, 'error', 'invalid_code'); end if;
  if v_code.redeemed_count >= v_code.max_redemptions then return jsonb_build_object('success', false, 'error', 'promo_limit_reached'); end if;

  if exists (select 1 from public.nova_promo_redemptions where user_id = p_user_id and code = v_normalized_code) then
    return jsonb_build_object('success', false, 'error', 'already_redeemed');
  end if;

  insert into public.nova_token_usage(user_id, period_start)
  values (p_user_id, v_period) on conflict (user_id) do nothing;

  select * into v_usage from public.nova_token_usage where user_id = p_user_id for update;
  if v_usage.period_start <> v_period then
    update public.nova_token_usage
      set period_start = v_period, used_tokens = 0, reserved_tokens = 0,
          reserved_promo_tokens = 0, updated_at = now()
      where user_id = p_user_id returning * into v_usage;
  end if;

  insert into public.nova_promo_redemptions(user_id, code, bonus_tokens)
  values (p_user_id, v_normalized_code, v_code.bonus_tokens)
  on conflict (user_id, code) do nothing;
  if not found then return jsonb_build_object('success', false, 'error', 'already_redeemed'); end if;

  update public.nova_promo_codes set redeemed_count = redeemed_count + 1 where code = v_normalized_code;
  update public.nova_token_usage
    set promo_tokens = promo_tokens + v_code.bonus_tokens, updated_at = now()
    where user_id = p_user_id returning * into v_usage;

  return jsonb_build_object(
    'success', true, 'bonus_tokens', v_code.bonus_tokens, 'limit_tokens', 100000,
    'used_tokens', v_usage.used_tokens, 'reserved_tokens', v_usage.reserved_tokens,
    'promo_tokens', v_usage.promo_tokens, 'reserved_promo_tokens', v_usage.reserved_promo_tokens,
    'monthly_remaining_tokens', greatest(0, 100000 - v_usage.used_tokens - v_usage.reserved_tokens),
    'promo_remaining_tokens', greatest(0, v_usage.promo_tokens - v_usage.reserved_promo_tokens),
    'remaining_tokens',
      greatest(0, 100000 - v_usage.used_tokens - v_usage.reserved_tokens)
      + greatest(0, v_usage.promo_tokens - v_usage.reserved_promo_tokens),
    'period_start', v_usage.period_start
  );
end;
$$;

revoke all on function public.nova_usage_reserve(uuid, bigint) from public, anon, authenticated;
revoke all on function public.nova_usage_settle(uuid, date, bigint, bigint, bigint) from public, anon, authenticated;
revoke all on function public.nova_redeem_promo(uuid, text) from public, anon, authenticated;
grant execute on function public.nova_usage_reserve(uuid, bigint) to service_role;
grant execute on function public.nova_usage_settle(uuid, date, bigint, bigint, bigint) to service_role;
grant execute on function public.nova_redeem_promo(uuid, text) to service_role;
