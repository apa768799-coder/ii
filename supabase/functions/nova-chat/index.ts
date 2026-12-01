import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const MONTHLY_LIMIT = 100000;
const MAX_OUTPUT_TOKENS = 4096;
const ALLOWED_MODELS = [
  "free/glm-5.3-flashx",
  "free/hy4-flash",
  "free/gemini-4-hydrogen",
  "free/mimo-v2.6-pro",
  "free/qwen-3.8-max",
  "free/kimi-k3",
  "free/deepseek-v4.1-flash",
  "free/gemini-3.8-flash",
  "free/glm-5.3-flash",
  "free/deepseek-v4-pro-0813",
  "free/muse-spark-1.3",
  "free/hy4",
  "free/minimax-m3.1-flash",
  "free/gpt-6-luna",
  "free/glm-5.3",
  "free/mimo-v2.6-flash",
  "free/minimax-m3",
  "free/claude-sonnet-4.6",
  "free/claude-opus-4.6",
  "free/gemini-3.1-pro",
  "free/kimi-k2.8",
  "free/drex-v2.0",
  "free/jev-1.13",
  "free/deepseek-v4-flash-0731",
];

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function estimateInputTokens(messages: Array<{ role: string; content: string }>) {
  const chars = messages.reduce((total, message) => total + message.content.length, 0);
  // Conservative upper-bound estimate before the provider returns exact usage.
  return chars;
}

async function settleUsage(
  admin: ReturnType<typeof createClient>,
  userId: string,
  periodStart: string,
  monthlyReservedTokens: number,
  promoReservedTokens: number,
  actualTokens: number,
) {
  const { data, error } = await admin.rpc("nova_usage_settle", {
    p_user_id: userId,
    p_period_start: periodStart,
    p_monthly_reserved_tokens: monthlyReservedTokens,
    p_promo_reserved_tokens: promoReservedTokens,
    p_actual_tokens: actualTokens,
  });
  if (error) {
    console.error("Failed to settle NOVA token usage:", error.message);
    return null;
  }
  return data;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authHeader = req.headers.get("Authorization") || "";
  if (!/^Bearer\s+\S+/i.test(authHeader)) {
    return json({ error: "Войди в аккаунт NOVA AI, чтобы использовать модели." }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const apiKey = Deno.env.get("APINEX_API_KEY");

  if (!supabaseUrl || !anonKey || !serviceRoleKey || !apiKey) {
    console.error("NOVA function secrets are incomplete.");
    return json({ error: "Сервер NOVA AI не настроен. Обратись в поддержку." }, 500);
  }

  const authClient = createClient(supabaseUrl, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: authHeader } },
  });
  const { data: authData, error: authError } = await authClient.auth.getUser();
  if (authError || !authData.user) {
    return json({ error: "Сессия недействительна. Войди в аккаунт ещё раз." }, 401);
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let body: any;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Некорректный JSON запроса." }, 400);
  }

  const model = body?.model;
  const messages = body?.messages;
  if (typeof model !== "string" || !ALLOWED_MODELS.includes(model)) {
    return json({ error: "Unsupported model" }, 400);
  }
  if (!Array.isArray(messages) || messages.length === 0 || messages.length > 100) {
    return json({ error: "Invalid messages" }, 400);
  }
  let totalCharacters = 0;
  for (const message of messages) {
    if (
      !message ||
      !["system", "user", "assistant"].includes(message.role) ||
      typeof message.content !== "string" ||
      message.content.length > 100000
    ) {
      return json({ error: "Invalid message format" }, 400);
    }
    totalCharacters += message.content.length;
  }

  if (totalCharacters + MAX_OUTPUT_TOKENS > MONTHLY_LIMIT) {
    return json({
      error: "Сообщение слишком большое для оставшегося лимита. Сократи контекст и попробуй снова.",
    }, 413);
  }

  const reservedTokens = estimateInputTokens(messages) + MAX_OUTPUT_TOKENS;
  const { data: reservation, error: reserveError } = await admin.rpc("nova_usage_reserve", {
    p_user_id: authData.user.id,
    p_reserved_tokens: reservedTokens,
  });
  if (reserveError || !reservation) {
    console.error("NOVA quota reservation failed:", reserveError?.message);
    return json({ error: "Не удалось проверить лимит токенов. Попробуй ещё раз." }, 500);
  }
  if (!reservation.allowed) {
    return json({
      error: "Токены закончились. Месячный баланс обновится в начале следующего месяца; бонусы можно получить по промокоду.",
      quota: reservation,
    }, 429);
  }

  let upstream: Response;
  try {
    upstream = await fetch("https://api.apinex.bond/v1/chat/completions", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Authorization": `Bearer ${apiKey}`,
      },
      body: JSON.stringify({
        model,
        messages,
        temperature: 0.35,
        max_tokens: MAX_OUTPUT_TOKENS,
      }),
      signal: AbortSignal.timeout(75000),
    });
  } catch (error) {
    await settleUsage(
      admin,
      authData.user.id,
      reservation.period_start,
      Number(reservation.monthly_reserved_tokens) || 0,
      Number(reservation.promo_reserved_tokens) || 0,
      0,
    );
    console.error("APInex network error:", error);
    return json({ error: "Не удалось связаться с AI-провайдером. Попробуй позже." }, 502);
  }

  let result: any;
  try {
    result = await upstream.json();
  } catch {
    await settleUsage(
      admin,
      authData.user.id,
      reservation.period_start,
      Number(reservation.monthly_reserved_tokens) || 0,
      Number(reservation.promo_reserved_tokens) || 0,
      0,
    );
    return json({ error: "APInex вернул некорректный ответ." }, 502);
  }

  if (!upstream.ok) {
    await settleUsage(
      admin,
      authData.user.id,
      reservation.period_start,
      Number(reservation.monthly_reserved_tokens) || 0,
      Number(reservation.promo_reserved_tokens) || 0,
      0,
    );
    console.error("APInex request failed:", upstream.status);
    return json(
      { error: upstream.status === 429 ? "APInex временно ограничил запросы. Попробуй позже." : "Ошибка запроса к AI-провайдеру." },
      upstream.status === 429 ? 429 : 502,
    );
  }

  const providerUsage = result?.usage || {};
  const actualTokens = Number.isFinite(Number(providerUsage.total_tokens))
    ? Math.max(0, Number(providerUsage.total_tokens))
    : Number.isFinite(Number(providerUsage.prompt_tokens)) || Number.isFinite(Number(providerUsage.completion_tokens))
      ? Math.max(0, Number(providerUsage.prompt_tokens || 0)) + Math.max(0, Number(providerUsage.completion_tokens || 0))
      : estimateInputTokens(messages) + Math.ceil(String(result?.choices?.[0]?.message?.content || "").length / 2);

  const quota = await settleUsage(
    admin,
    authData.user.id,
    reservation.period_start,
    Number(reservation.monthly_reserved_tokens) || 0,
    Number(reservation.promo_reserved_tokens) || 0,
    actualTokens,
  );

  return json({ ...result, nova_quota: quota }, 200);
});
