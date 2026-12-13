import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.119.0";
import { readBoundedJson } from "../admin-create-user/validation.mjs";

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "authorization, apikey, content-type, x-client-info, x-forage-device-id, x-forage-login-nonce",
  "Cache-Control": "no-store",
  "X-Content-Type-Options": "nosniff",
};
const reply = (status: number, error: string) =>
  Response.json({ error }, { status, headers });

const system = [
  "You are the FORAGE app assistant. Answer general questions briefly in the user's language, including Moroccan Darija, Arabic or French.",
  "For an in-app lookup or a request to open a product, machine, page, or creation form, call find_workspace.",
  "Requests such as add/create a product, purchase, sale, depot, client, supplier, machine, or internal consumption are navigation requests: call find_workspace with the matching action title and open=true.",
  "Use the name/reference without filler words. Keep product references unchanged. For pages use names such as Produits, Stock, Dépôts, Machines, Équipe, Validations, Analyses or Paramètres.",
  "Set open to true only if the user asks to navigate. The app will show matches when ambiguous.",
  "For an actual inventory balance use get_stock with the product name/reference and an optional named depot. Never invent stock numbers or say a screen has opened.",
  "The app executes tools locally and presents their results. Return a single tool call per turn.",
].join("\n");

const tools = [
  {
    type: "function",
    function: {
      name: "find_workspace",
      description: "Find a product, machine or page in the FORAGE app.",
      parameters: {
        type: "object",
        properties: {
          query: { type: "string", description: "Name or product reference" },
          open: { type: "boolean", description: "The user explicitly asks to open the result" },
        },
        required: ["query", "open"],
        additionalProperties: false,
      },
    },
  },
  {
    type: "function",
    function: {
      name: "get_stock",
      description: "Read the available stock of a product across all depots or in a named depot.",
      parameters: {
        type: "object",
        properties: {
          product: { type: "string", description: "Product name or reference" },
          depot: { type: "string", description: "Optional depot name" },
        },
        required: ["product"],
        additionalProperties: false,
      },
    },
  },
];

type Message = { role: "user" | "assistant"; content: string };

function parseMessages(body: unknown): Message[] {
  if (typeof body !== "object" || body === null || !("messages" in body) ||
      !Array.isArray(body.messages) || body.messages.length < 1 ||
      body.messages.length > 9) {
    throw new Error("invalid_messages");
  }
  const messages = body.messages.map((message): Message => {
    if (!message || (message.role !== "user" && message.role !== "assistant") ||
        typeof message.content !== "string" || !message.content.trim() ||
        message.content.length > (message.role === "user" ? 600 : 1400)) {
      throw new Error("invalid_message");
    }
    return { role: message.role, content: message.content };
  });
  if (messages.at(-1)?.role !== "user") throw new Error("missing_question");
  return messages;
}

export default {
  async fetch(req: Request): Promise<Response> {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers });
    if (req.method !== "POST") return reply(405, "method_not_allowed");

    const authorization = req.headers.get("authorization");
    if (!authorization?.startsWith("Bearer ")) return reply(401, "sign_in_required");
    const url = Deno.env.get("SUPABASE_URL");
    const appKey = Deno.env.get("SUPABASE_ANON_KEY");
    const modelKey = Deno.env.get("NVIDIA_API_KEY");
    if (!url || !appKey || !modelKey) return reply(503, "assistant_not_configured");

    let messages: Message[];
    try {
      messages = parseMessages(await readBoundedJson(req, 32_768));
    } catch (_) {
      return reply(400, "invalid_question");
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
      const { data, error, status } = await caller.rpc("consume_forage_assistant_request");
      if (status === 401) return reply(401, "sign_in_required");
      if (error?.code === "42501") return reply(403, "device_not_approved");
      if (error) return reply(503, "assistant_not_configured");
      if (data !== true) return reply(429, "request_limit");

      const request: RequestInit = {
        method: "POST",
        signal: AbortSignal.timeout(28_000),
        headers: {
          Authorization: `Bearer ${modelKey}`,
          Accept: "text/event-stream",
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          model: "nvidia/nemotron-3.5-bolt-e4b",
          messages: [{ role: "system", content: system }, ...messages],
          tools,
          tool_choice: "auto",
          parallel_tool_calls: false,
          chat_template_kwargs: { enable_thinking: false },
          temperature: 1,
          top_p: 0.95,
          max_tokens: 550,
          stream: true,
        }),
      };
      const endpoint = "https://integrate.api.nvidia.com/v1/chat/completions";
      let upstream = await fetch(endpoint, request);
      if (!upstream.ok) {
        console.warn(`NVIDIA assistant returned HTTP ${upstream.status}`);
      }
      if (upstream.status >= 500) {
        await upstream.body?.cancel();
        await new Promise((resolve) => setTimeout(resolve, 350));
        upstream = await fetch(endpoint, request);
        if (!upstream.ok) {
          console.warn(`NVIDIA assistant retry returned HTTP ${upstream.status}`);
        }
      }
      if (!upstream.ok || !upstream.body ||
          !upstream.headers.get("content-type")?.includes("text/event-stream")) {
        if (upstream.ok) console.warn("NVIDIA assistant returned no event stream");
        await upstream.body?.cancel();
        return upstream.status === 429
          ? reply(429, "provider_busy")
          : reply(502, "provider_unavailable");
      }
      return new Response(upstream.body, {
        headers: { ...headers, "Content-Type": "text/event-stream" },
      });
    } catch (error) {
      console.warn(`Assistant request failed (${error instanceof Error ? error.name : "unknown"})`);
      return reply(502, "provider_unavailable");
    }
  },
};
