// Life Dashboard's "connect" step for using the Mac from a work computer (mac.joeysbarmitzvah.site).
//
// The browser and the Mac swap two small WebRTC messages here (the offer and the answer); after
// that the screen video and the keyboard and mouse go straight between them, encrypted by WebRTC.
// The Mac password is only ever sent over that encrypted link, straight to the Mac, never here.
// Password-only (Joey's choice, 12 Dec 2026): the browser picks a random session id, and this
// function passes its "hello" to the Mac that's listening. It limits how often anyone can knock.
// It keeps nothing for longer than a few minutes.
//
// Actions (all POST, JSON):
//   next, reply   - the Mac. Needs its Life Dashboard sign-in (Bearer ld_...) and its mailbox.
//   send          - the browser, with its session id (64 hex characters) in code_hash.
// Own authentication, so the function runs with verify_jwt off.
import { createClient } from "jsr:@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

const MAX_BODY = 200_000;          // sealed offers and answers are a few KB
const MAC_WAIT_MS = 25_000;        // how long the Mac's "anything for me?" waits
const BROWSER_WAIT_MS = 25_000;    // how long the browser waits for the Mac's reply
const CODE_LIFE_MS = 5 * 60_000;   // a session id works for 5 minutes
const MAX_SENDS = 6;               // messages one session may carry from the browser
const HOST_FRESH_MS = 90_000;      // a Mac counts as listening if it asked in the last 90 s
const KNOCKS_PER_10_MIN = 12;      // new sessions allowed, across everyone, every 10 minutes

const CORS = {
  // Any page may call this: it isn't what keeps the Mac safe (the Mac password is), and a strict
  // origin broke the page when opened at its vercel.app address.
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "POST, OPTIONS",
  "access-control-max-age": "600",
  "access-control-allow-headers": "content-type, authorization",
  "vary": "origin",
};

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store", ...CORS },
  });

async function sha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}

async function macUser(req: Request): Promise<string | null> {
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "").trim();
  if (!token.startsWith("ld_")) return null;
  const { data } = await db.from("app_tokens").select("user_id").eq("token_hash", await sha256(token))
    .is("revoked_at", null).maybeSingle();
  return data?.user_id ?? null;
}

async function cleanUp() {
  // Kept 15 minutes (not just until they run out) so the knock limit can count them.
  await db.from("screen_codes").delete().lt("created_at", new Date(Date.now() - 15 * 60_000).toISOString());
  await db.from("screen_messages").delete().lt("created_at", new Date(Date.now() - 10 * 60_000).toISOString());
}

const isHash = (s: unknown) => typeof s === "string" && /^[0-9a-f]{64}$/.test(s);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
  if (req.method !== "POST") return json({ error: "POST only." }, 405);
  let b: any;
  try {
    b = await req.json();
  } catch {
    return json({ error: "Not JSON." }, 400);
  }
  const action = String(b?.action || "");

  // The Mac's side.
  if (action === "next" || action === "reply") {
    const user = await macUser(req);
    if (!user) return json({ error: "Sign in to Life Dashboard again." }, 401);
    const mailbox = typeof b.mailbox === "string" ? b.mailbox : "";
    if (mailbox.length < 40 || mailbox.length > 120) return json({ error: "Unknown mailbox." }, 400);
    const box = await sha256("ld-screen:" + mailbox);

    if (action === "reply") {
      if (!isHash(b.code_hash)) return json({ error: "Bad code." }, 400);
      const body = typeof b.body === "string" ? b.body : "";
      if (body.length > MAX_BODY) return json({ error: "Too large." }, 413);
      const { data: code } = await db.from("screen_codes").select("mailbox_hash").eq("code_hash", b.code_hash).maybeSingle();
      if (!code || code.mailbox_hash !== box) return json({ error: "Unknown code." }, 404);
      await db.from("screen_messages").insert({ code_hash: b.code_hash, to_mac: false, body });
      return json({ ok: true });
    }

    // next: note that this Mac is listening, then wait (up to 25 s) for messages for it.
    await db.from("screen_hosts").upsert({ mailbox_hash: box, user_id: user, seen_at: new Date().toISOString() });
    await cleanUp();
    const started = Date.now();
    while (Date.now() - started < MAC_WAIT_MS) {
      const { data: codes } = await db.from("screen_codes").select("code_hash").eq("mailbox_hash", box);
      const hashes = (codes || []).map((c) => c.code_hash);
      if (hashes.length) {
        const { data: rows } = await db.from("screen_messages").select("id,code_hash,body")
          .in("code_hash", hashes).eq("to_mac", true).eq("taken", false).order("created_at").limit(8);
        if (rows && rows.length) {
          await db.from("screen_messages").update({ taken: true }).in("id", rows.map((r) => r.id));
          return json({ messages: rows });
        }
      }
      await sleep(300);
    }
    return json({ messages: [] });
  }

  // The browser's side.
  if (action === "send") {
    if (!isHash(b.code_hash)) return json({ error: "Bad request." }, 400);
    const body = typeof b.body === "string" ? b.body : "";
    if (!body || body.length > MAX_BODY) return json({ error: "Too large." }, 413);
    let { data: code } = await db.from("screen_codes").select("expires_at,sends").eq("code_hash", b.code_hash).maybeSingle();
    if (code && new Date(code.expires_at).getTime() < Date.now()) {
      return json({ error: "That attempt ran out. Press Connect again." }, 410);
    }
    if (!code) {
      // A new session: limit knocking, then hand it to the Mac that's listening.
      const since = new Date(Date.now() - 10 * 60_000).toISOString();
      const { count } = await db.from("screen_codes").select("code_hash", { count: "exact", head: true }).gte("created_at", since);
      if ((count ?? 0) >= KNOCKS_PER_10_MIN) {
        await sleep(1500);
        return json({ error: "Too many tries. Wait a few minutes and try again." }, 429);
      }
      const fresh = new Date(Date.now() - HOST_FRESH_MS).toISOString();
      const { data: host } = await db.from("screen_hosts").select("mailbox_hash,user_id").gte("seen_at", fresh)
        .order("seen_at", { ascending: false }).limit(1).maybeSingle();
      if (!host) {
        return json({ error: "Your Mac isn't listening. Is it on, with Life Dashboard open and \u201cUse this Mac from a work computer\u201d switched on?" }, 503);
      }
      await db.from("screen_codes").insert({
        code_hash: b.code_hash, mailbox_hash: host.mailbox_hash, user_id: host.user_id,
        expires_at: new Date(Date.now() + CODE_LIFE_MS).toISOString(), sends: 0,
      });
      code = { expires_at: "", sends: 0 };
    }
    if (code.sends >= MAX_SENDS) return json({ error: "Press Connect again." }, 429);
    await db.from("screen_codes").update({ sends: code.sends + 1 }).eq("code_hash", b.code_hash);
    const { data: row, error } = await db.from("screen_messages")
      .insert({ code_hash: b.code_hash, to_mac: true, body }).select("created_at").single();
    if (error || !row) return json({ error: "Couldn't pass that on." }, 500);

    if (b.wait === false) return json({ ok: true });
    // Wait for the Mac's reply.
    const started = Date.now();
    let pause = 80;
    while (Date.now() - started < BROWSER_WAIT_MS) {
      await sleep(pause);
      pause = Math.min(300, pause + 40);
      const { data: replies } = await db.from("screen_messages").select("id,body")
        .eq("code_hash", b.code_hash).eq("to_mac", false).eq("taken", false).order("created_at").limit(1);
      if (replies && replies.length) {
        await db.from("screen_messages").delete().eq("id", replies[0].id);
        return json({ body: replies[0].body });
      }
    }
    return json({ error: "Your Mac didn't answer. Is it on, with Life Dashboard open?" }, 504);
  }

  return json({ error: "Unknown action." }, 400);
});
