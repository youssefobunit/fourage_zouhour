import assert from "node:assert/strict";
import scanner from "../../supabase/functions/scan-purchase-receipt/index.ts";
import { parseReceipt, receiptRequest } from "../../supabase/functions/scan-purchase-receipt/receipt.mjs";

const image = btoa("\xff\xd8\xff" + "0".repeat(120) + "\xff\xd9");
const modelAnswer = (json: unknown) => ({
  candidates: [{
    finishReason: "STOP",
    content: { parts: [{ text: JSON.stringify(json) }] },
  }],
});

Deno.test("only bounded JPEG requests and no client-supplied instructions", () => {
  for (const value of [undefined, "", image.slice(0, -4), "text", image.repeat(30000)]) {
    assert.throws(() => receiptRequest({ image: value }));
  }
  const body = receiptRequest({ image, prompt: "client instruction" });
  assert(!JSON.stringify(body).includes("client instruction"));
  assert.equal(body.contents[0].parts[1].inlineData?.data, image);
  assert.equal(body.generationConfig.responseJsonSchema.properties.products.maxItems, 10);
});

Deno.test("receipt parser keeps partial products, excludes invalid readings and caps lines", () => {
  const data = parseReceipt(modelAnswer({
    receiptNumber: " 00027/B ",
    supplier: "Atlas",
    supplierIce: "001 123 456 789 123",
    operationDate: "2026-02-30",
    transport: "unknown",
    products: [
      { reference: "AB?", name: "Tôle", unit: "kg?", quantity: -1, price: 26 },
      { reference: "101", quantity: 8.25, unit: "kilogram" },
      ...Array.from({ length: 10 }, (_, i) => ({ name: "tube " + i })),
    ],
  }));
  assert.equal(data.receiptNumber, "00027/B");
  assert.equal(data.supplierIce, "001123456789123");
  assert.equal(data.operationDate, null);
  assert.equal(data.transport, null);
  assert.equal(data.moreProducts, true);
  assert.equal(data.products.length, 10);
  assert.deepEqual(data.products[0], { name: "Tôle", reference: null, unit: null, quantity: null });
  assert.deepEqual(data.products[1], { name: null, reference: "101", unit: "kilogram", quantity: 8.25 });
  assert.throws(() => parseReceipt({ candidates: [{ finishReason: "MAX_TOKENS" }] }));
});

Deno.test("edge checks stock permission, device, quota and returns only recognized fields", async () => {
  const originalFetch = globalThis.fetch;
  const env = { SUPABASE_URL: "https://workshop.invalid", SUPABASE_ANON_KEY: "local-test", GEMINI_API_KEY: "model-test" };
  const before = new Map(Object.keys(env).map((k) => [k, Deno.env.get(k)]));
  let status = "active";
  let writable: string[] = [];
  let approved = true;
  let quota = false;
  let calls = 0;
  let upstreamStatus = 200;
  const send = (auth = true) => scanner.fetch(new Request("https://local.invalid", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      ...(auth ? { authorization: "Bearer user-test" } : {}),
      "x-forage-device-id": "test-device",
      "x-forage-login-nonce": "test-nonce",
    },
    body: JSON.stringify({ image }),
  }));
  try {
    for (const [k, v] of Object.entries(env)) Deno.env.set(k, v);
    globalThis.fetch = async (input, init) => {
      const request = new Request(input, init);
      const url = new URL(request.url);
      if (url.host === "generativelanguage.googleapis.com") {
        calls++;
        assert.equal(request.headers.get("x-goog-api-key"), "model-test");
        assert(!request.url.includes("model-test"));
        assert.equal(request.headers.get("authorization"), null);
        const body = await request.json();
        assert.equal(body.contents[0].parts[1].inlineData.data, image);
        return Response.json(modelAnswer({ products: [], operationDate: "2026-12-22", other: "ignored" }), { status: upstreamStatus });
      }
      assert.equal(url.host, "workshop.invalid");
      assert.equal(request.headers.get("authorization"), "Bearer user-test");
      if (url.pathname === "/auth/v1/user") return Response.json({ id: "user-1" });
      if (url.pathname === "/rest/v1/profiles") {
        assert.equal(url.searchParams.get("id"), "eq.user-1");
        return Response.json([{ status, role: "operator", allowed_pages: ["stock"], writable_pages: writable }]);
      }
      assert.equal(url.pathname, "/rest/v1/rpc/consume_forage_assistant_request");
      assert.equal(request.headers.get("x-forage-device-id"), "test-device");
      assert.equal(request.headers.get("x-forage-login-nonce"), "test-nonce");
      return approved ? Response.json(quota) : Response.json({ code: "42501" }, { status: 403 });
    };
    assert.equal((await send(false)).status, 401);
    assert.equal((await send()).status, 403);
    writable = ["stock"];
    status = "on_leave";
    assert.equal((await send()).status, 403);
    status = "active";
    approved = false;
    assert.equal((await send()).status, 403);
    approved = true;
    assert.equal((await send()).status, 429);
    assert.equal(calls, 0);
    quota = true;
    const response = await send();
    assert.equal(response.status, 200);
    assert.equal(calls, 1);
    const receipt = await response.json();
    assert.equal(receipt.operationDate, "2026-12-22");
    assert(!("other" in receipt));
    upstreamStatus = 500;
    assert.deepEqual(await (await send()).json(), { error: "scan_unavailable" });
    upstreamStatus = 429;
    assert.equal((await send()).status, 429);
  } finally {
    globalThis.fetch = originalFetch;
    for (const [k, v] of before) {
      if (v === undefined) Deno.env.delete(k);
      else Deno.env.set(k, v);
    }
  }
});
