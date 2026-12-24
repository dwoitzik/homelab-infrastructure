// Writes the AI answers for SearXNG. Deployment and limits: README.md next to this file.
import { DurableObject } from "cloudflare:workers";

const MODEL = "@cf/openai/gpt-oss-120b";
const MAX_PROMPT_CHARS = 12000;
const MAX_TOKENS = 900;
// The account gets 10,000 neurons a day for free; stop well before that.
const DAILY_NEURONS = 9000;
const NEURONS_PER_INPUT_TOKEN = 0.031818;
const NEURONS_PER_OUTPUT_TOKEN = 0.068182;

export class Budget extends DurableObject {
  // Books the worst case first, so parallel requests cannot overshoot.
  async reserve(neurons) {
    const day = new Date().toISOString().slice(0, 10);
    let state = (await this.ctx.storage.get("state")) || { day, used: 0 };
    if (state.day !== day) state = { day, used: 0 };
    if (state.used + neurons > DAILY_NEURONS) return null;
    state.used += neurons;
    await this.ctx.storage.put("state", state);
    return day;
  }

  async settle(day, difference) {
    const state = await this.ctx.storage.get("state");
    if (!state || state.day !== day) return;
    state.used = Math.max(0, state.used + difference);
    await this.ctx.storage.put("state", state);
  }

  async used() {
    return (await this.ctx.storage.get("state")) || null;
  }
}

async function authorized(request, env) {
  const token = (request.headers.get("Authorization") || "").replace(/^Bearer /, "");
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token));
  const hex = [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
  return hex === env.TOKEN_SHA256;
}

async function settleFromStream(stream, budget, day, reserved) {
  let tail = "";
  const decoder = new TextDecoder();
  for await (const chunk of stream) tail = (tail + decoder.decode(chunk, { stream: true })).slice(-3000);
  const input = [...tail.matchAll(/"prompt_tokens":(\d+)/g)].pop();
  const output = [...tail.matchAll(/"completion_tokens":(\d+)/g)].pop();
  if (!input || !output) return;
  const real = input[1] * NEURONS_PER_INPUT_TOKEN + output[1] * NEURONS_PER_OUTPUT_TOKEN;
  await budget.settle(day, real - reserved);
}

export default {
  async fetch(request, env, ctx) {
    if (!(await authorized(request, env))) return new Response("not found", { status: 404 });
    const budget = env.BUDGET.get(env.BUDGET.idFromName("daily"));
    if (request.method === "GET") return Response.json(await budget.used());
    if (request.method !== "POST") return new Response("method not allowed", { status: 405 });

    const prompt = String((await request.json()).prompt || "").slice(0, MAX_PROMPT_CHARS);
    if (!prompt) return new Response("no prompt", { status: 400 });
    // Two characters per token is more than any real text needs.
    const reserved = (prompt.length / 2 + 200) * NEURONS_PER_INPUT_TOKEN + MAX_TOKENS * NEURONS_PER_OUTPUT_TOKEN;
    const day = await budget.reserve(reserved);
    if (!day) return new Response("daily limit reached", { status: 429 });
    try {
      const stream = await env.AI.run(MODEL, {
        messages: [{ role: "user", content: prompt }],
        max_tokens: MAX_TOKENS,
        temperature: 0.2,
        reasoning_effort: "low",
        stream: true,
      });
      const [client, meter] = stream.tee();
      ctx.waitUntil(settleFromStream(meter, budget, day, reserved));
      return new Response(client, { headers: { "Content-Type": "text/event-stream", "Cache-Control": "no-store" } });
    } catch (error) {
      ctx.waitUntil(budget.settle(day, -reserved));
      return new Response("model unavailable", { status: 502 });
    }
  },
};
