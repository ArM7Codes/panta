// Panta AI function (Supabase Edge Function, Deno).
// Keeps the Gemini API key on the server. Only signed-in app users can call it.
// Secrets: GEMINI_API_KEY (required), GEMINI_MODEL (optional, tried first)
// If a model is busy, the next free model in the list is tried.
// Request:  { prompt, json?, search?, image?: { mime, data(base64) } }
// Response: { text, sources: [{ url, title }] }

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const out = (obj: unknown, status = 200) =>
  new Response(JSON.stringify(obj), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return out({ error: "POST only" }, 405);
  const key = Deno.env.get("GEMINI_API_KEY");
  if (!key) return out({ error: "GEMINI_API_KEY is not set in Supabase secrets" }, 500);
  // Only signed-in app users may use the AI (protects the free quota).
  const auth = req.headers.get("Authorization") || "";
  const sbUrl = Deno.env.get("SUPABASE_URL")!;
  const apikey = req.headers.get("apikey") || Deno.env.get("SUPABASE_ANON_KEY") || "";
  if (!auth.startsWith("Bearer ")) return out({ error: "Please sign in to use the AI" }, 401);
  const who = await fetch(`${sbUrl}/auth/v1/user`, { headers: { Authorization: auth, apikey } });
  if (!who.ok) return out({ error: "Please sign in to use the AI" }, 401);
  const models = [...new Set([Deno.env.get("GEMINI_MODEL"), "gemini-flash-latest", "gemini-flash-lite-latest", "gemini-2.5-flash", "gemini-2.5-flash-lite"].filter(Boolean))] as string[];
  let b: any;
  try { b = await req.json(); } catch { return out({ error: "bad request" }, 400); }
  const prompt = String(b?.prompt || "").slice(0, 24000);
  if (!prompt) return out({ error: "empty prompt" }, 400);
  const parts: any[] = [{ text: prompt }];
  if (b.image?.data) {
    if (String(b.image.data).length > 6_000_000 || !/^image\/(jpeg|png|webp)$/.test(b.image.mime)) return out({ error: "image too large or wrong type" }, 400);
    parts.push({ inline_data: { mime_type: b.image.mime, data: String(b.image.data) } });
  }
  const body: any = { contents: [{ role: "user", parts }] };
  if (b.search) body.tools = [{ google_search: {} }];
  else if (b.json) body.generationConfig = { responseMimeType: "application/json" };
  let j: any = {}, lastErr = "AI error", lastStatus = 502;
  const t0 = Date.now();
  for (const model of models) {
    if (Date.now() - t0 > 35000) break;
    let r: Response;
    try {
      r = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`, {
        method: "POST", headers: { "Content-Type": "application/json", "x-goog-api-key": key }, body: JSON.stringify(body),
        signal: AbortSignal.timeout(15000), // a stuck model must not hang the app
      });
      j = await r.json();
    } catch { j = null; lastErr = "The AI is busy, please try again"; lastStatus = 503; continue; }
    if (r.ok) break;
    lastErr = j.error?.message || "AI error"; lastStatus = r.status;
    j = null;
    if (![404, 429, 500, 502, 503, 504].includes(r.status)) break; // a real error: don't keep trying
    await new Promise((res) => setTimeout(res, 400));
  }
  if (!j) return out({ error: lastErr }, lastStatus === 429 ? 429 : 502);
  const c = j.candidates?.[0];
  return out({
    text: (c?.content?.parts || []).map((p: any) => p.text || "").join("").trim(),
    sources: (c?.groundingMetadata?.groundingChunks || []).map((g: any) => g.web).filter(Boolean).map((w: any) => ({ url: w.uri, title: w.title })),
  });
});
