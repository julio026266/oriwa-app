// Oriwa Host — mobile-money payments (collections + driver payouts).
//
// Two interchangeable rails for the Uganda market:
//   1) MTN MoMo Open API directly (Collections + Disbursements)
//   2) A unified aggregator (Flutterwave) covering MTN + Airtel in one payload
//
// These wrap the live telco/aggregator HTTP APIs. They are side-effecting and
// require real credentials, so they are NOT exercised by the pure smoke test;
// `recordPayment()` / wallet accounting in dispatch.js is what the engine uses.
// Network calls use global fetch (Node 18+). All amounts are UGX.

import { randomUUID } from 'node:crypto';

const MOMO = {
  baseUrl: process.env.MOMO_BASE_URL || 'https://sandbox.momodeveloper.mtn.com',
  subscriptionKey: process.env.MOMO_SUBSCRIPTION_KEY,
  apiUser: process.env.MOMO_API_USER,     // UUID from the MoMo developer portal
  apiKey: process.env.MOMO_API_KEY,
  target: process.env.MOMO_TARGET || 'sandbox',
};

async function momoToken(product = 'collection') {
  const creds = Buffer.from(`${MOMO.apiUser}:${MOMO.apiKey}`).toString('base64');
  const r = await fetch(`${MOMO.baseUrl}/${product}/token/`, {
    method: 'POST',
    headers: { Authorization: `Basic ${creds}`, 'Ocp-Apim-Subscription-Key': MOMO.subscriptionKey },
  });
  if (!r.ok) throw new Error(`MoMo token failed: ${r.status}`);
  return (await r.json()).access_token;
}

/** Request To Pay — collect a fare / wallet top-up from a phone (MTN). */
export async function momoRequestToPay({ amount, phone, externalId, note = 'Oriwa ride' }) {
  const token = await momoToken('collection');
  const referenceId = randomUUID();
  const r = await fetch(`${MOMO.baseUrl}/collection/v1_0/requesttopay`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${token}`,
      'X-Reference-Id': referenceId,
      'X-Target-Environment': MOMO.target,
      'Ocp-Apim-Subscription-Key': MOMO.subscriptionKey,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      amount: String(amount), currency: 'UGX', externalId,
      payer: { partyIdType: 'MSISDN', partyId: phone }, // 2567xxxxxxxx
      payerMessage: 'Oriwa ride payment', payeeNote: note,
    }),
  });
  if (!r.ok) throw new Error(`requestToPay failed: ${r.status}`);
  return { provider: 'momo', referenceId, status: 'PENDING' };
}

/** Disbursement — pay a captain out to their MTN wallet. */
export async function momoPayout({ amount, phone, externalId }) {
  const token = await momoToken('disbursement');
  const referenceId = randomUUID();
  const r = await fetch(`${MOMO.baseUrl}/disbursement/v1_0/transfer`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${token}`,
      'X-Reference-Id': referenceId,
      'X-Target-Environment': MOMO.target,
      'Ocp-Apim-Subscription-Key': MOMO.subscriptionKey,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      amount: String(amount), currency: 'UGX', externalId,
      payee: { partyIdType: 'MSISDN', partyId: phone },
      payerMessage: 'Oriwa captain payout', payeeNote: 'Earnings withdrawal',
    }),
  });
  if (!r.ok) throw new Error(`payout failed: ${r.status}`);
  return { provider: 'momo', referenceId, status: 'PROCESSING' };
}

// ---- Unified aggregator (Flutterwave) covering MTN + Airtel Uganda ----
const FLW = {
  baseUrl: 'https://api.flutterwave.com/v3',
  secret: process.env.FLW_SECRET_KEY,
};

/** Charge a passenger/captain via MTN or Airtel mobile money (one payload). */
export async function aggregatorCharge({ amount, phone, network, email, txRef }) {
  const r = await fetch(`${FLW.baseUrl}/charges?type=mobile_money_uganda`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${FLW.secret}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      amount, currency: 'UGX', network, // 'MTN' | 'AIRTEL'
      phone_number: phone, email, tx_ref: txRef,
    }),
  });
  const data = await r.json();
  return { provider: 'flutterwave', ok: r.ok, data };
}

/** Pay a captain out via the aggregator (MTN or Airtel). */
export async function aggregatorPayout({ amount, phone, bank, narration, reference }) {
  const r = await fetch(`${FLW.baseUrl}/transfers`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${FLW.secret}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      account_bank: bank, account_number: phone, amount, currency: 'UGX', narration, reference,
    }),
  });
  const data = await r.json();
  return { provider: 'flutterwave', ok: r.ok, data };
}

/** Normalise a telco/aggregator webhook into a simple result. */
export function parseWebhook(body) {
  const ok = body?.status === 'successful' || body?.data?.status === 'SUCCESSFUL';
  return {
    success: !!ok,
    txRef: body?.tx_ref || body?.data?.externalId || body?.data?.tx_ref || null,
    amount: body?.amount || body?.data?.amount || null,
  };
}
