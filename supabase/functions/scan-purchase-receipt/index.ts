import { createClient } from "npm:@supabase/supabase-js@2.119.0";
import { readBoundedJson } from "../admin-create-user/validation.mjs";
import { canScan, parseReceipt, receiptRequest } from "./receipt.mjs";

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "authorization, apikey, content-type, x-client-info, x-forage-device-id, x-forage-login-nonce",
  "Cache-Control": "no-store",
  "X-Content-Type-Options": "nosniff",
};
const fail = (status: number, error: string) =>
  Response.json({ error }, { status, headers });

export default {
  async fetch(req: Request): Promise<Response> {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers });
    if (req.method !== "POST") return fail(405, "method_not_allowed");
    const authorization = req.headers.get("authorization");
    if (!authorization?.startsWith("Bearer ")) return fail(401, "sign_in_required");

    const url = Deno.env.get("SUPABASE_URL");
    const appKey = Deno.env.get("SUPABASE_ANON_KEY");
    const key = Deno.env.get("GEMINI_API_KEY");
    const model = Deno.env.get("GEMINI_MODEL") || "gemini-3.1-flash-lite";
    if (!key || !url || !appKey || !/^gemini-[a-z0-9.-]+$/.test(model)) {
      return fail(503, "scan_not_configured");
    }

    try {
      const caller = createClient(url, appKey, {
        auth: { persistSession: false, autoRefreshToken: false },
        global: { headers: {
          Authorization: authorization,
          "x-forage-device-id": req.headers.get("x-forage-device-id") ?? "",
          "x-forage-login-nonce": req.headers.get("x-forage-login-nonce") ?? "",
        } },
      });
      const { data: { user } } = await caller.auth.getUser(authorization.slice(7));
      if (!user) return fail(401, "sign_in_required");
      const { data: profile, error } = await caller.from("profiles")
        .select("role,status,allowed_pages,writable_pages").eq("id", user.id).maybeSingle();
      if (error || !canScan(profile)) return fail(403, "stock_access_required");

      let body;
      try {
        body = receiptRequest(await readBoundedJson(req, 2_796_300));
      } catch {
        return fail(400, "invalid_photo");
      }

      // Share the assistant quota and its approved-device check before calling Gemini.
      const quota = await caller.rpc("consume_forage_assistant_request");
      if (quota.error?.code === "42501") return fail(403, "device_not_approved");
      if (quota.error) return fail(503, "scan_not_configured");
      if (quota.data !== true) return fail(429, "request_limit");

      const response = await fetch(
        `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`,
        {
          method: "POST",
          signal: AbortSignal.timeout(40_000),
          headers: { "x-goog-api-key": key, "Content-Type": "application/json" },
          body: JSON.stringify(body),
        },
      );
      if (response.status === 429) return fail(429, "request_limit");
      if (!response.ok) return fail(502, "scan_unavailable");
      return Response.json(parseReceipt(await response.json()), { headers });
    } catch {
      // Never log or return photos, upstream errors, credentials or receipt contents.
      return fail(502, "scan_unavailable");
    }
  },
};
