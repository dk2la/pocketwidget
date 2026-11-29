// Pocket server.
//
// One small job, and it keeps nothing about the person: the Trial remembers
// when it started on each Mac, so that reinstalling the app or wiping its
// local data does not restart it.
//
// Trial contract:
//   POST /trial   {"macId":"<64 lowercase hex chars>"}
//   200           {"trialStartedAt": <unix seconds>, "serverTime": <unix seconds>}
//
//   429           {"error": "rate_limited"}: too many new Trials from one
//                 address; the app treats it like a failed connection
//
// Privacy: the only thing ever stored is the hashed Mac ID (KV key) and the
// Trial start date (KV value). Nothing is logged; no IP or headers are kept.
// The caller's address is only handed to Cloudflare's rate limiter, which
// counts it for a minute and keeps nothing.

import { json, readBody } from "./http.js";

const MAX_BODY_BYTES = 1024;
const MAC_ID_PATTERN = /^[0-9a-f]{64}$/;

export default {
  async fetch(request, env) {
    switch (new URL(request.url).pathname) {
      case "/trial":
        return trial(request, env);
      default:
        return json({ error: "not_found" }, 404);
    }
  },
};

async function trial(request, env) {
  if (request.method !== "POST") {
    return json({ error: "method_not_allowed" }, 405, { Allow: "POST" });
  }

  const declaredLength = Number(request.headers.get("content-length") ?? 0);
  if (declaredLength > MAX_BODY_BYTES) {
    return json({ error: "payload_too_large" }, 413);
  }

  const body = await readBody(request, MAX_BODY_BYTES);
  if (body === null) {
    return json({ error: "payload_too_large" }, 413);
  }

  let payload;
  try {
    payload = JSON.parse(body);
  } catch {
    return json({ error: "invalid_json" }, 400);
  }

  const macId = payload !== null && typeof payload === "object" ? payload.macId : undefined;
  if (typeof macId !== "string" || !MAC_ID_PATTERN.test(macId)) {
    return json({ error: "invalid_mac_id" }, 400);
  }

  // The server's time goes back too: the app counts Trial days from it,
  // so a Mac with its clock set back gains nothing.
  const now = Math.floor(Date.now() / 1000);
  const stored = parseTimestamp(await env.TRIALS.get(macId));
  if (stored !== null) {
    return json({ trialStartedAt: stored, serverTime: now }, 200);
  }

  // Only starting a new Trial writes, so only that is limited: junk
  // requests must not use up the store's daily writes. Macs that already
  // have a Trial are never turned away.
  if (env.NEW_TRIALS) {
    const address = request.headers.get("cf-connecting-ip") ?? "unknown";
    const { success } = await env.NEW_TRIALS.limit({ key: address });
    if (!success) {
      return json({ error: "rate_limited" }, 429, { "Retry-After": "60" });
    }
  }

  await env.TRIALS.put(macId, String(now));
  return json({ trialStartedAt: now, serverTime: now }, 200);
}

// A stored value is only trusted if it is a plain positive integer.
function parseTimestamp(value) {
  if (typeof value !== "string" || !/^[0-9]{1,15}$/.test(value)) return null;
  const seconds = Number(value);
  return seconds > 0 ? seconds : null;
}
