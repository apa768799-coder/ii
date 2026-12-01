import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const FIREBASE_PROJECT_ID = "nova-ai-b6481";
const FIREBASE_API_KEY = "AIzaSyDDFEqBGWRnQDOTqZtyF61-083bsrsoP4";
const REDIRECT_URL = "https://apa768799-coder.github.io/ii/";
const ALLOWED_ORIGIN = "https://apa768799-coder.github.io";
const corsHeaders = {
  "Access-Control-Allow-Origin": ALLOWED_ORIGIN,
  "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

// Firebase Identity Toolkit validates the signed ID token and returns its verified claims.
async function verifyFirebaseToken(idToken: string) {
  const response = await fetch(
    `https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=${FIREBASE_API_KEY}`,
    {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ idToken }),
      signal: AbortSignal.timeout(10000),
    },
  );
  if (!response.ok) return null;
  const payload = await response.json();
  const user = payload?.users?.[0];
  if (!user || user.disabled || user.emailVerified !== true) return null;
  const email = typeof user.email === "string" ? user.email.trim().toLowerCase() : "";
  if (!user.localId || !email || !email.includes("@")) return null;
  const providers = Array.isArray(user.providerUserInfo) ? user.providerUserInfo : [];
  return {
    uid: String(user.localId),
    email,
    displayName: typeof user.displayName === "string" ? user.displayName.slice(0, 120) : null,
    provider: String(providers[0]?.providerId || "password"),
  };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    const origin = req.headers.get("Origin") || "";
    if (origin && origin !== ALLOWED_ORIGIN) return new Response("Forbidden", { status: 403, headers: corsHeaders });
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const origin = req.headers.get("Origin") || "";
  if (origin && origin !== ALLOWED_ORIGIN) return json({ error: "Origin not allowed" }, 403);

  const idToken = (req.headers.get("Authorization") || "").match(/^Bearer\s+(\S+)$/i)?.[1];
  if (!idToken) return json({ error: "Firebase authentication required." }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) {
    console.error("NOVA auth bridge is missing Supabase server credentials.");
    return json({ error: "Сервер авторизации временно недоступен." }, 500);
  }

  let firebaseUser;
  try {
    firebaseUser = await verifyFirebaseToken(idToken);
  } catch (error) {
    console.error("Firebase token verification failed:", error);
    return json({ error: "Не удалось проверить Firebase-сессию. Попробуй ещё раз." }, 502);
  }
  if (!firebaseUser) return json({ error: "Подтверди email в Firebase и войди снова." }, 401);

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  try {
    let matchingUser = null;
    for (let page = 1; page <= 100; page++) {
      const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 1000 });
      if (error) throw error;
      matchingUser = (data?.users || []).find(
        (candidate) => candidate.email?.trim().toLowerCase() === firebaseUser.email,
      ) || null;
      if (matchingUser || !data?.users || data.users.length < 1000) break;
    }

    if (matchingUser) {
      const metadata = {
        ...(matchingUser.user_metadata || {}),
        firebase_uid: firebaseUser.uid,
        firebase_provider: firebaseUser.provider,
      };
      const { error } = await admin.auth.admin.updateUserById(matchingUser.id, {
        email_confirm: true,
        user_metadata: metadata,
      });
      if (error) throw error;
    } else {
      const randomPassword = `${crypto.randomUUID()}-${crypto.randomUUID()}-NOVA`;
      const { data, error } = await admin.auth.admin.createUser({
        email: firebaseUser.email,
        password: randomPassword,
        email_confirm: true,
        user_metadata: {
          firebase_uid: firebaseUser.uid,
          firebase_provider: firebaseUser.provider,
          display_name: firebaseUser.displayName,
        },
      });
      if (error) throw error;
      matchingUser = data.user;
    }

    const { data: linkData, error: linkError } = await admin.auth.admin.generateLink({
      type: "magiclink",
      email: firebaseUser.email,
      options: { redirectTo: REDIRECT_URL },
    });
    if (linkError) throw linkError;
    const tokenHash = linkData?.properties?.hashed_token;
    if (typeof tokenHash !== "string" || !tokenHash) throw new Error("Missing magic-link token hash.");

    return json({
      success: true,
      token_hash: tokenHash,
      user_id: matchingUser.id,
      email: firebaseUser.email,
      firebase_project: FIREBASE_PROJECT_ID,
    });
  } catch (error) {
    console.error("NOVA Firebase-to-backend account bridge failed:", error);
    return json({ error: "Не удалось связать Firebase-аккаунт с сервером NOVA AI." }, 500);
  }
});
