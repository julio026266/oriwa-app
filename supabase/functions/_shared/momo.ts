// Oriwa — direct mobile-money collections (no aggregator).
//
//   MTN MoMo Collection API ("Request to Pay")  → PIN prompt on the payer's MTN phone
//   Airtel Money Open API (USSD push)            → PIN prompt on the payer's Airtel phone
//
// Secrets (Supabase → Edge Functions → Secrets). Leave a network's secrets out to keep it off.
//   MTN_ENV             sandbox | mtnuganda           (default sandbox)
//   MTN_COLLECTION_KEY  Collection subscription key (Ocp-Apim-Subscription-Key)
//   MTN_API_USER        API user id (UUID)
//   MTN_API_KEY         API key for that user
//   AIRTEL_ENV          uat | live                    (default uat)
//   AIRTEL_CLIENT_ID    Open API client id
//   AIRTEL_CLIENT_SECRET Open API client secret

export type Network = "MTN" | "AIRTEL";
export type Outcome = "pending" | "successful" | "failed";

/** Accept 0772123456, 772123456, 256772123456 or +256772123456 → "256772123456". */
export function normalizePhone(input: unknown): string | null {
  const d = String(input ?? "").replace(/\D/g, "");
  if (/^07\d{8}$/.test(d)) return "256" + d.slice(1);
  if (/^7\d{8}$/.test(d)) return "256" + d;
  if (/^2567\d{8}$/.test(d)) return d;
  return null;
}

/** Which network a Ugandan number belongs to, from its prefix (null if unknown). */
export function networkOf(phone256: string): Network | null {
  const p = phone256.slice(3, 5);
  if (["76", "77", "78"].includes(p)) return "MTN";
  if (["70", "74", "75"].includes(p)) return "AIRTEL";
  return null;
}

const env = (k: string) => Deno.env.get(k) ?? "";

// ------------------------------------------------------------------ MTN MoMo
function mtnCfg() {
  const target = env("MTN_ENV") || "sandbox";
  const live = target !== "sandbox";
  return {
    ready: !!(env("MTN_COLLECTION_KEY") && env("MTN_API_USER") && env("MTN_API_KEY")),
    base: live ? "https://proxy.momoapi.mtn.com" : "https://sandbox.momodeveloper.mtn.com",
    target,
    currency: live ? "UGX" : "EUR",               // the MTN sandbox only accepts EUR
    key: env("MTN_COLLECTION_KEY"),
  };
}

async function mtnToken(): Promise<string> {
  const c = mtnCfg();
  const res = await fetch(`${c.base}/collection/token/`, {
    method: "POST",
    headers: {
      Authorization: "Basic " + btoa(`${env("MTN_API_USER")}:${env("MTN_API_KEY")}`),
      "Ocp-Apim-Subscription-Key": c.key,
      "X-Target-Environment": c.target,
    },
  });
  const j = await res.json().catch(() => ({}));
  if (!res.ok || !j.access_token) throw new Error(`MTN sign-in failed (${res.status})`);
  return j.access_token;
}

async function mtnRequestToPay(ref: string, amount: number, phone256: string, note: string, callbackUrl: string) {
  const c = mtnCfg();
  const res = await fetch(`${c.base}/collection/v1_0/requesttopay`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${await mtnToken()}`,
      "X-Reference-Id": ref,
      "X-Target-Environment": c.target,
      "Ocp-Apim-Subscription-Key": c.key,
      "Content-Type": "application/json",
      ...(c.target === "sandbox" ? {} : { "X-Callback-Url": callbackUrl }),
    },
    body: JSON.stringify({
      amount: String(amount), currency: c.currency, externalId: ref.slice(0, 20),
      payer: { partyIdType: "MSISDN", partyId: phone256 },
      payerMessage: note.slice(0, 160), payeeNote: note.slice(0, 160),
    }),
  });
  if (res.status !== 202) {
    const t = await res.text().catch(() => "");
    throw new Error(`MTN did not accept the request (${res.status}) ${t.slice(0, 200)}`);
  }
}

async function mtnStatus(ref: string): Promise<{ outcome: Outcome; raw: unknown; amount?: number }> {
  const c = mtnCfg();
  const res = await fetch(`${c.base}/collection/v1_0/requesttopay/${ref}`, {
    headers: { Authorization: `Bearer ${await mtnToken()}`, "X-Target-Environment": c.target, "Ocp-Apim-Subscription-Key": c.key },
  });
  const j = await res.json().catch(() => ({}));
  if (!res.ok) return { outcome: "pending", raw: j };
  const s = String(j.status ?? "").toUpperCase();
  return { outcome: s === "SUCCESSFUL" ? "successful" : s === "FAILED" || s === "REJECTED" || s === "TIMEOUT" ? "failed" : "pending",
    raw: j, amount: Number(j.amount) };
}

// ------------------------------------------------------------------ Airtel Money
function airtelCfg() {
  const live = (env("AIRTEL_ENV") || "uat") === "live";
  return {
    ready: !!(env("AIRTEL_CLIENT_ID") && env("AIRTEL_CLIENT_SECRET")),
    base: live ? "https://openapi.airtel.africa" : "https://openapiuat.airtel.africa",
  };
}

async function airtelToken(): Promise<string> {
  const res = await fetch(`${airtelCfg().base}/auth/oauth2/token`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Accept: "*/*" },
    body: JSON.stringify({ client_id: env("AIRTEL_CLIENT_ID"), client_secret: env("AIRTEL_CLIENT_SECRET"), grant_type: "client_credentials" }),
  });
  const j = await res.json().catch(() => ({}));
  if (!res.ok || !j.access_token) throw new Error(`Airtel sign-in failed (${res.status})`);
  return j.access_token;
}

const airtelHeaders = (token: string) => ({
  Authorization: `Bearer ${token}`, "Content-Type": "application/json", Accept: "*/*",
  "X-Country": "UG", "X-Currency": "UGX",
});

async function airtelCollect(id: string, amount: number, phone256: string) {
  const res = await fetch(`${airtelCfg().base}/merchant/v1/payments/`, {
    method: "POST",
    headers: airtelHeaders(await airtelToken()),
    body: JSON.stringify({
      reference: "Oriwa",
      subscriber: { country: "UG", currency: "UGX", msisdn: phone256.slice(3) },   // Airtel wants 7XXXXXXXX
      transaction: { amount, country: "UG", currency: "UGX", id },
    }),
  });
  const j = await res.json().catch(() => ({}));
  if (!res.ok || j?.status?.success === false) {
    throw new Error(`Airtel did not accept the request (${res.status}) ${j?.status?.message ?? ""}`.trim());
  }
}

async function airtelStatus(id: string): Promise<{ outcome: Outcome; raw: unknown }> {
  const res = await fetch(`${airtelCfg().base}/standard/v1/payments/${id}`, { headers: airtelHeaders(await airtelToken()) });
  const j = await res.json().catch(() => ({}));
  const s = String(j?.data?.transaction?.status ?? "").toUpperCase();   // TS success · TF failed · TIP in progress · TA ambiguous
  return { outcome: s === "TS" ? "successful" : s === "TF" ? "failed" : "pending", raw: j };
}

// ------------------------------------------------------------------ one interface
export function networkReady(n: Network): boolean {
  return n === "MTN" ? mtnCfg().ready : airtelCfg().ready;
}

/** A provider reference: MTN needs a UUID; Airtel accepts a short id. */
export function newReference(n: Network): string {
  return n === "MTN" ? crypto.randomUUID() : "OR" + crypto.randomUUID().replace(/-/g, "").slice(0, 18).toUpperCase();
}

/** Sends the PIN prompt to the payer's phone. Throws with a readable reason. */
export async function startCollection(n: Network, ref: string, amount: number, phone256: string, note: string, callbackUrl: string) {
  if (n === "MTN") await mtnRequestToPay(ref, amount, phone256, note, callbackUrl);
  else await airtelCollect(ref, amount, phone256);
}

/** Asks the network what happened — never trust a callback body on its own. */
export async function collectionStatus(n: Network, ref: string, expectedAmount: number): Promise<{ outcome: Outcome; raw: unknown }> {
  if (n === "MTN") {
    const r = await mtnStatus(ref);
    // In the sandbox the currency is EUR but the amount we send is the same number.
    if (r.outcome === "successful" && r.amount !== undefined && !Number.isNaN(r.amount) && r.amount < expectedAmount) {
      return { outcome: "failed", raw: { mismatch: true, ...(r.raw as object) } };
    }
    return r;
  }
  return airtelStatus(ref);
}
