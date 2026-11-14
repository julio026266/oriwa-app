// Oriwa — momo-collect: start a mobile-money payment (MTN MoMo or Airtel Money).
//
//   POST { purpose: "topup", amount, network: "MTN"|"AIRTEL", phone }   ← Oriwa Captain wallet top-up
//   POST { purpose: "fare",  trip_id, network, phone }                  ← Oriwa Rides fare payment
//
// Requires a signed-in user (JWT). Creates a pending row in public.payments and
// pushes a PIN prompt to the payer's phone. Oriwa Host → Payments → Mode decides how:
//   direct      → straight to MTN MoMo / Airtel Money (see _shared/momo.ts); momo-status confirms
//   flutterwave → through Flutterwave; payment-webhook (and momo-status) confirm
//   manual      → no prompt: the apps show Oriwa's number and Host confirms by hand
// Test mode: set the secret PAYMENTS_MODE=simulate to confirm payments instantly
// without real money (never leave this on live).
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { networkOf, networkReady, newReference, normalizePhone, startCollection, type Network } from "../_shared/momo.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

  const userClient = createClient(url, anonKey, {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
  });
  const { data: { user }, error: userErr } = await userClient.auth.getUser();
  if (userErr || !user) return json({ error: "Sign in first" }, 401);
  const db = createClient(url, serviceKey);

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "Send a JSON body" }, 400); }

  const phone = normalizePhone(body.phone);
  if (!phone) return json({ error: "Enter a Ugandan mobile number, for example 0772123456" }, 400);
  // The network follows the phone number (077/078/076 → MTN, 070/074/075 → Airtel).
  const detected = networkOf(phone);
  const asked = String(body.network ?? "").toUpperCase();
  const network = (detected ?? asked) as Network;
  if (network !== "MTN" && network !== "AIRTEL") return json({ error: "Choose MTN or Airtel" }, 400);

  let amount: number;
  let captainId: string | null = null;
  let riderId: string | null = null;
  let tripId: string | null = null;

  if (body.purpose === "topup") {
    const { data: cap } = await db.from("captains").select("id").eq("user_id", user.id).maybeSingle();
    if (!cap) return json({ error: "Register as an Oriwa Captain first" }, 403);
    amount = Math.round(Number(body.amount));
    if (!Number.isFinite(amount) || amount < 1000 || amount > 500000) {
      return json({ error: "Top-ups must be between UGX 1,000 and UGX 500,000" }, 400);
    }
    captainId = cap.id;
  } else if (body.purpose === "fare") {
    const { data: rider } = await db.from("riders").select("id").eq("user_id", user.id).maybeSingle();
    if (!rider) return json({ error: "Create your Oriwa Rides profile first" }, 403);
    const { data: trip } = await db.from("trips")
      .select("id, rider_id, fare, discount, status, payment_method, payment_status")
      .eq("id", String(body.trip_id ?? "")).maybeSingle();
    if (!trip || trip.rider_id !== rider.id) return json({ error: "Trip not found" }, 404);
    if (trip.payment_method !== "momo" && trip.payment_method !== "airtel") {
      return json({ error: "This trip is not a mobile-money trip" }, 400);
    }
    if (trip.payment_status === "paid") return json({ error: "This trip is already paid" }, 409);
    if (trip.status !== "completed") {
      return json({ error: "You pay the final fare when your trip is complete" }, 400);
    }
    amount = trip.fare - (trip.discount ?? 0);   // final fare (priced to the real drop-off); promos are funded by Oriwa
    if (amount <= 0) return json({ error: "Nothing to pay — your promo covers this trip" }, 409);
    tripId = trip.id;
    riderId = rider.id;
  } else {
    return json({ error: "purpose must be topup or fare" }, 400);
  }

  const simulate = Deno.env.get("PAYMENTS_MODE") === "simulate";
  const { data: settings } = await db.from("settings").select("momo_mode").eq("id", 1).maybeSingle();
  const mode = String(settings?.momo_mode ?? "manual");
  if (!simulate && mode === "manual") {
    return json({ error: "Send the money to Oriwa's number and type the transaction ID" }, 409);
  }
  const direct = !simulate && mode === "direct";
  const flwKey = Deno.env.get("FLW_SECRET_KEY");
  if (direct && !networkReady(network)) {
    return json({ error: `${network === "MTN" ? "MTN MoMo" : "Airtel Money"} payments are not switched on yet. Pay in cash or try the other network.` }, 503);
  }
  if (!simulate && !direct && !flwKey) {
    return json({ error: "Mobile money is not switched on yet. Oriwa Host can add float for you meanwhile." }, 503);
  }

  const txRef = direct ? newReference(network) : `oriwa-${body.purpose}-${crypto.randomUUID()}`;
  const { error: insErr } = await db.from("payments").insert({
    tx_ref: txRef, provider: simulate ? "simulate" : direct ? network.toLowerCase() : "flutterwave", purpose: body.purpose,
    captain_id: captainId, rider_id: riderId, trip_id: tripId, phone, network, amount,
  });
  if (insErr) return json({ error: insErr.message }, 500);
  if (tripId) await db.from("trips").update({ payment_status: "pending" }).eq("id", tripId);

  if (simulate) {
    const { error } = await db.rpc("apply_payment", { p_tx_ref: txRef, p_success: true, p_raw: { simulated: true } });
    if (error) return json({ error: error.message }, 500);
    return json({ tx_ref: txRef, status: "successful", simulated: true, message: "Test payment confirmed." });
  }

  if (direct) {
    try {
      await startCollection(network, txRef, amount, phone, body.purpose === "topup" ? "Oriwa float top-up" : "Oriwa trip fare",
        `${url}/functions/v1/momo-status?ref=${encodeURIComponent(txRef)}`);
    } catch (e) {
      await db.rpc("apply_payment", { p_tx_ref: txRef, p_success: false, p_raw: { error: String(e) } });
      return json({ error: `${network === "MTN" ? "MTN" : "Airtel"} could not send the prompt. Check the number and try again.` }, 502);
    }
    return json({ tx_ref: txRef, status: "pending", network, poll: true,
      message: `Check your phone: enter your ${network === "MTN" ? "MTN MoMo" : "Airtel Money"} PIN to approve UGX ${amount.toLocaleString("en-US")}.` });
  }

  const res = await fetch("https://api.flutterwave.com/v3/charges?type=mobile_money_uganda", {
    method: "POST",
    headers: { Authorization: `Bearer ${flwKey}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      tx_ref: txRef, amount, currency: "UGX", network, phone_number: phone,
      email: user.email ?? `${user.id}@users.oriwa.app`,
    }),
  });
  const flw = await res.json().catch(() => ({}));
  if (!res.ok || flw.status === "error") {
    await db.rpc("apply_payment", { p_tx_ref: txRef, p_success: false, p_raw: flw });
    return json({ error: flw.message ?? "The mobile-money request did not go through" }, 502);
  }
  await db.from("payments").update({ raw: flw }).eq("tx_ref", txRef);
  return json({
    tx_ref: txRef, status: "pending",
    message: "Approve the payment prompt on your phone.", poll: true,
    redirect: flw?.meta?.authorization?.redirect ?? null,
  });
});
