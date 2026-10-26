// Oriwa — payment-webhook: Flutterwave calls this when a MoMo/Airtel payment settles.
// Public URL (no JWT): https://<project-ref>.supabase.co/functions/v1/payment-webhook
// Authenticated by the `verif-hash` header (set FLW_WEBHOOK_HASH to the secret hash
// you configure in the Flutterwave dashboard). Every success is re-verified with
// Flutterwave's API before a wallet is credited or a fare is marked paid.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ok: true });

  const expectedHash = Deno.env.get("FLW_WEBHOOK_HASH");
  if (!expectedHash || req.headers.get("verif-hash") !== expectedHash) {
    return json({ error: "unauthorized" }, 401);
  }

  const body = await req.json().catch(() => null);
  const data = body?.data ?? body;
  const txRef: string | undefined = data?.tx_ref ?? data?.txRef;
  if (!txRef) return json({ received: true, ignored: "no tx_ref" });

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: payment } = await db.from("payments").select("amount, status").eq("tx_ref", txRef).maybeSingle();
  if (!payment) return json({ received: true, ignored: "unknown tx_ref" });
  if (payment.status !== "pending") return json({ received: true, already: payment.status });

  // Never trust the callback body alone: ask Flutterwave what really happened.
  let success = false;
  let verified: any = null;
  const flwKey = Deno.env.get("FLW_SECRET_KEY");
  if (flwKey && data?.id) {
    const v = await fetch(`https://api.flutterwave.com/v3/transactions/${data.id}/verify`, {
      headers: { Authorization: `Bearer ${flwKey}` },
    });
    verified = await v.json().catch(() => null);
    success = v.ok && verified?.status === "success" &&
      verified?.data?.status === "successful" &&
      verified?.data?.tx_ref === txRef &&
      verified?.data?.currency === "UGX" &&
      Number(verified?.data?.amount) >= payment.amount;
  }

  const reported = String(data?.status ?? "").toLowerCase();
  if (!success && reported !== "failed") {
    // Unverified or still processing: leave it pending; Flutterwave retries.
    return json({ received: true, pending: true });
  }

  const { error } = await db.rpc("apply_payment", { p_tx_ref: txRef, p_success: success, p_raw: verified ?? body });
  if (error) return json({ error: error.message }, 500);
  return json({ received: true, success });
});
