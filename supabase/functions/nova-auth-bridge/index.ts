import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { importX509, jwtVerify } from "https://esm.sh/jose@5.9.6";

const FIREBASE_PROJECT_ID = "nova-ai-b6481";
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

// Verify Firebase ID tokens cryptographically against Google's rotating signing certificates.
// This avoids turning a temporary Identity Toolkit REST/API-key problem into a login outage.
let firebaseCertCache: Record<string, string> | null = null;
let firebaseCertCacheExpiresAt = 0;

async function getFirebaseSigningCertificates(forceRefresh = false): Promise<Record<string, string>> {
  if (!forceRefresh && firebaseCertCache && Date.now() < firebaseCertCacheExpiresAt) {
    return firebaseCertCache;
  }
  const response = await fetch(
    "https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com",
    { signal: AbortSignal.timeout(10000) },
  );
  if (!response.ok) {
    throw new Error(`Firebase signing certificates unavailable (HTTP ${response.status}).`);
  }
  const certificates = await response.json() as Record<string, string>;
  if (!certificates || typeof certificates !== "object") {
    throw new Error("Firebase signing certificates response was invalid.");
  }
  const cacheControl = response.headers.get("cache-control") || "";
  const maxAge = Number(cacheControl.match(/max-age=(\\d+)/i)?.[1] || 3600);
  firebaseCertCache = certificates;
  firebaseCertCacheExpiresAt = Date.now() + Math.max(60, Math.min(maxAge, 21600)) * 1000;
  return certificates;
}

async function verifyFirebaseToken(idToken: string) {
  const { payload } = await jwtVerify(
    idToken,
    async (header) => {
      if (header.alg !== "RS256" || typeof header.kid !== "string") {
        throw new Error("Firebase ID token has an unsupported signing header.");
      }
      let certificates = await getFirebaseSigningCertificates();
      let certificate = certificates[header.kid];
      if (!certificate) {
        certificates = await getFirebaseSigningCertificates(true);
        certificate = certificates[header.kid];
      }
      if (!certificate) throw new Error("Firebase signing certificate was not found for this token.");
      return await importX509(certificate, "RS256");
    },
    {
      algorithms: ["RS256"],
      issuer: `https://securetoken.google.com/${FIREBASE_PROJECT_ID}`,
      audience: FIREBASE_PROJECT_ID,
      clockTolerance: 5,
    },
  );

  const uid = typeof payload.sub === "string" ? payload.sub : "";
  const tokenUid = typeof payload.user_id === "string" ? payload.user_id : uid;
  const email = typeof payload.email === "string" ? payload.email.trim().toLowerCase() : "";
  if (!uid || uid.length > 128 || tokenUid !== uid || !email || !email.includes("@")) {
    throw new Error("Verified Firebase ID token is missing required account claims.");
  }

  const firebaseClaims = payload.firebase && typeof payload.firebase === "object"
    ? payload.firebase as Record<string, unknown>
    : {};
  const provider = typeof firebaseClaims.sign_in_provider === "string"
    ? firebaseClaims.sign_in_provider
    : "password";

  // Best-effort account-state lookup. The signed JWT remains the source of identity;
  // an unavailable lookup endpoint must not block a valid Firebase session.
  try {
    const lookup = await fetch(
      `https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=${"AIzaSyDDFEqBGWRnQDOTqZtyF61-083bsrsoP4"}`,
      {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ idToken }),
        signal: AbortSignal.timeout(5000),
      },
    );
    if (lookup.ok) {
      const accountPayload = await lookup.json();
      const account = accountPayload?.users?.[0];
      if (!account || account.disabled === true || account.localId !== uid) {
        throw new Error("Firebase account is missing or disabled.");
      }
    } else {
      console.warn("[NOVA] Firebase account-state lookup unavailable; relying on verified signed ID token.", lookup.status);
    }
  } catch (error) {
    if (error instanceof Error && error.message === "Firebase account is missing or disabled.") throw error;
    console.warn("[NOVA] Firebase account-state lookup failed; relying on verified signed ID token:", error);
  }

  return {
    uid,
    email,
    displayName: typeof payload.name === "string" ? payload.name.slice(0, 120) : null,
    provider,
    emailVerified: payload.email_verified === true,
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
  if (!firebaseUser) return json({ error: "Firebase-сессия недействительна или аккаунт отключён. Войди снова." }, 401);

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  try {
    let linkedFirebaseUser = null;
    let emailMatchedUser = null;
    for (let page = 1; page <= 100; page++) {
      const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 1000 });
      if (error) throw error;
      const users = data?.users || [];
      linkedFirebaseUser = users.find(
        (candidate) => candidate.user_metadata?.firebase_uid === firebaseUser.uid,
      ) || linkedFirebaseUser;
      if (!emailMatchedUser) {
        emailMatchedUser = users.find(
          (candidate) => candidate.email?.trim().toLowerCase() === firebaseUser.email,
        ) || null;
      }
      if (linkedFirebaseUser || users.length < 1000) break;
    }

    let matchingUser = linkedFirebaseUser;
    if (!matchingUser && emailMatchedUser) {
      if (!firebaseUser.emailVerified) {
        return json({
          error: "Аккаунт с таким email уже существует. Для безопасного объединения сначала войди через Google или подтверди адрес в Firebase.",
        }, 409);
      }
      matchingUser = emailMatchedUser;
    }

    if (matchingUser) {
      const metadata = {
        ...(matchingUser.user_metadata || {}),
        firebase_uid: firebaseUser.uid,
        firebase_provider: firebaseUser.provider,
        firebase_email_verified: firebaseUser.emailVerified,
      };
      const update = {
        user_metadata: metadata,
        ...(firebaseUser.emailVerified ? { email_confirm: true } : {}),
      };
      const { error } = await admin.auth.admin.updateUserById(matchingUser.id, update);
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
          firebase_email_verified: firebaseUser.emailVerified,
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
