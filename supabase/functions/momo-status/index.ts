// Oriwa — momo-status: confirms a mobile-money payment by asking the network.
//
//   App:      POST { tx_ref } with the user's sign-in token → { status, message }
//             (Oriwa Rides / Captain poll this while the PIN prompt is on the phone)
//   Callback: MTN calls  …/functions/v1/momo-status?ref=<tx_ref>
//             Airtel calls …/functions/v1/momo-status  with { transaction: { id } }
//             (set this URL as the callback in the Airtel developer portal)
//
// A callback body is never trusted: every outcome is re-checked with MTN, Airtel or
// Flutterwave before a wallet is credited or a fare is marked paid (apply_payment).
// Deployed with verify_jwt = false because the networks cannot sign in; the app path
// checks the user's token itself.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { collectionStatus, type Network, type Outcome } from "../_shared/momo.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, PUT, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const TIMEOUT_MIN = 10;   // an unanswered prompt is given up after this long

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });

  const url = Deno.env.get("SUPABASE_URL")!;
  const db = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const body = await req.json().catch(() => ({} as Record<string, unknown>));
  const qRef = new URL(req.url).searchParams.get("ref");
  const airtelRef = (body as any)?.transaction?.id;
  const fromApp = !qRef && !airtelRef && typeof (body as any)?.tx_ref === "string";
  const txRef = String(qRef ?? airtelRef ?? (body as any)?.tx_ref ?? "");
  if (!txRef) return json({ error: "tx_ref missing" }, 400);

  const { data: p } = await db.from("payments")
    .select("id, tx_ref, provider, purpose, status, amount, network, captain_id, rider_id, created_at")
    .eq("tx_ref", txRef).maybeSingle();

  if (fromApp) {
    const userClient = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: { user } } = await userClient.auth.getUser();
    if (!user) return json({ error: "Sign in first" }, 401);
    if (!p) return json({ error: "Payment not found" }, 404);
    const [{ data: cap }, { data: rider }] = await Promise.all([
      db.from("captains").select("id").eq("user_id", user.id).maybeSingle(),
      db.from("riders").select("id").eq("user_id", user.id).maybeSingle(),
    ]);
    if (p.captain_id !== cap?.id && p.rider_id !== rider?.id) return json({ error: "Payment not found" }, 404);
  } else if (!p) {
    return json({ received: true });
  }

  let status = p!.status as Outcome;
  if (status === "pending") {
    let outcome: Outcome = "pending";
    let raw: unknown = null;
    try {
      if (p!.provider === "mtn" || p!.provider === "airtel") {
        ({ outcome, raw } = await collectionStatus(p!.network as Network, p!.tx_ref, p!.amount));
      } else if (p!.provider === "flutterwave" && Deno.env.get("FLW_SECRET_KEY")) {
        const v = await fetch(`https://api.flutterwave.com/v3/transactions/verify_by_reference?tx_ref=${encodeURIComponent(p!.tx_ref)}`,
          { headers: { Authorization: `Bearer ${Deno.env.get("FLW_SECRET_KEY")}` } });
        const j = await v.json().catch(() => null);
        raw = j;
        const s = j?.data?.status;
        if (v.ok && s === "successful" && j?.data?.tx_ref === p!.tx_ref && Number(j?.data?.amount) >= p!.amount && j?.data?.currency === "UGX") {
          outcome = "successful";
        } else if (s === "failed") outcome = "failed";
      }
    } catch (e) {
      raw = { check_error: String(e) };
    }
    const ageMin = (Date.now() - new Date(p!.created_at).getTime()) / 60000;
    if (outcome === "pending" && ageMin > TIMEOUT_MIN && p!.provider !== "manual") {
      outcome = "failed"; raw = { timeout: true, last: raw };
    }
    if (outcome !== "pending") {
      const { data: done, error } = await db.rpc("apply_payment", { p_tx_ref: p!.tx_ref, p_success: outcome === "successful", p_raw: raw });
      if (error) return json({ error: error.message }, 500);
      status = (done as any)?.status ?? outcome;
    }
  }

  if (!fromApp) return json({ received: true });
  const what = p!.purpose === "topup" ? "Your float has been topped up" : "Your fare is paid";
  return json({
    status,
    message: status === "successful" ? `${what}. Thank you!`
      : status === "failed" ? "The payment was not completed. No money was taken — try again."
      : "Waiting for you to enter your PIN on your phone…",
  });
});
