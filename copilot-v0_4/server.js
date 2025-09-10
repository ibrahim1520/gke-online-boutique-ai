import express from "express";
import fetch from "node-fetch";

const app = express();
app.use(express.json());

const GEMINI_API_KEY = (process.env.GEMINI_API_KEY || "").trim();
const BOUTIQUE_URL  = (process.env.BOUTIQUE_URL  || "http://frontend:80").trim();

/* -------- UI -------- */
app.get("/", (_req, res) => {
  res.type("html").send(`<!doctype html><html lang="en"><head>
<meta charset="utf-8"/><title>Copilot on GKE</title>
<style>
  body{font-family:system-ui,-apple-system,Segoe UI,Roboto,Ubuntu,"Helvetica Neue",Arial;max-width:900px;margin:40px auto;padding:0 16px}
  h1{margin-bottom:8px} small{color:#6b7280}
  .grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(320px,1fr));gap:16px;margin-top:16px}
  .card{border:1px solid #e5e7eb;border-radius:14px;padding:16px;box-shadow:0 1px 2px rgba(0,0,0,.04)}
  textarea,input{width:100%;padding:10px;border:1px solid #e5e7eb;border-radius:10px;margin:8px 0 12px}
  button{padding:10px 14px;border:1px solid #d1d5db;border-radius:10px;background:#f9fafb;cursor:pointer}
  pre{background:#f3f4f6;border-radius:10px;padding:12px;overflow:auto;white-space:pre-wrap}
  code{background:#f3f4f6;border-radius:6px;padding:2px 6px}
</style></head><body>
<h1>Copilot on GKE</h1><small>Health: <a href="/healthz">/healthz</a> · Boutique URL: <code>${BOUTIQUE_URL}</code></small>
<div class="grid">
  <div class="card">
    <h3>/chat</h3><p>Send a message; Gemini replies.</p>
    <textarea id="chatMsg">Give me 2 gift ideas for a tech lover</textarea>
    <button onclick="runChat()">Send</button><pre id="chatOut"></pre>
  </div>
  <div class="card">
    <h3>/recs</h3><p>Recommendations. Uses Online Boutique if reachable, else Gemini fallback.</p>
    <input id="recsCtx" value="Online Boutique user likes electronics"/>
    <button onclick="runRecs()">Recommend</button><pre id="recsOut"></pre>
  </div>
</div>
<script>
async function runChat(){
  const msg=document.getElementById('chatMsg').value, out=document.getElementById('chatOut'); out.textContent='Loading...';
  try{const r=await fetch('/chat',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({message:msg})});
      out.textContent=JSON.stringify(await r.json(),null,2);}catch(e){out.textContent=String(e)}
}
async function runRecs(){
  const ctx=document.getElementById('recsCtx').value, out=document.getElementById('recsOut'); out.textContent='Loading...';
  try{const r=await fetch('/recs',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({context:ctx})});
      out.textContent=JSON.stringify(await r.json(),null,2);}catch(e){out.textContent=String(e)}
}
</script></body></html>`);
});

/* -------- Health -------- */
app.get("/healthz", (_req, res) => res.json({ status: "ok" }));

/* -------- Chat (Gemini) -------- */
app.post("/chat", async (req, res) => {
  try {
    if (!GEMINI_API_KEY) return res.status(500).json({ error: "GEMINI_API_KEY missing" });
    const msg = req.body?.message || "Say hello in 3 words";
    const r = await fetch("https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent", {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-goog-api-key": GEMINI_API_KEY },
      body: JSON.stringify({ contents: [{ role: "user", parts: [{ text: msg }]}] })
    });
    const j = await r.json();
    const reply = j?.candidates?.[0]?.content?.parts?.[0]?.text?.trim() || "No reply";
    res.json({ reply });
  } catch (e) { res.status(500).json({ error: String(e) }); }
});

/* -------- Debug: what do we get from Boutique? -------- */
app.get("/debug/boutique", async (_req, res) => {
  try {
    const r = await fetch(BOUTIQUE_URL, { method: "GET" });
    const ok = r.ok; const ct = r.headers.get("content-type") || "";
    const text = await r.text();
    // show only the first 1000 chars to keep response small
    res.json({ url: BOUTIQUE_URL, ok, contentType: ct, sampleHTML: text.slice(0, 1000) });
  } catch (e) {
    res.status(500).json({ error: String(e) });
  }
});

/* -------- Recs: Boutique products -> Gemini curation -------- */
app.post("/recs", async (req, res) => {
  const context = (req.body?.context || "generic").trim();

  // tiny helper with timeout
  const fetchWithTO = async (url, ms = 2500) => {
    const controller = new AbortController(); const t = setTimeout(() => controller.abort(), ms);
    try { const r = await fetch(url, { signal: controller.signal }); clearTimeout(t); return r; }
    catch { clearTimeout(t); return null; }
  };

  let productNames = [];

  // (A) Try JSON (some forks expose it)
  try {
    const jsonr = await fetchWithTO(`${BOUTIQUE_URL}/api/products`, 2000);
    if (jsonr && jsonr.ok && (jsonr.headers.get("content-type")||"").includes("application/json")) {
      const arr = await jsonr.json();
      productNames = (Array.isArray(arr) ? arr : []).map(p => p.name).filter(Boolean);
    }
  } catch {}

  // (B) Parse HTML robustly
  if (productNames.length === 0) {
    try {
      const hr = await fetchWithTO(`${BOUTIQUE_URL}/`, 2500);
      if (hr && hr.ok) {
        const html = await hr.text();
        const names = new Set();

        // <a href="/product/...">Name</a> (most reliable)
        for (const m of html.matchAll(/<a[^>]*href="\/product\/[^"]*"[^>]*>([^<]{2,120})<\/a>/gi)) {
          const s = m[1].replace(/\s+/g,' ').trim(); if (s && !/[<>\n]/.test(s)) names.add(s);
        }
        // <h5 class="card-title">Name</h5>
        for (const m of html.matchAll(/<h5[^>]*class="[^"]*card-title[^"]*"[^>]*>([^<]{2,120})<\/h5>/gi)) {
          names.add(m[1].replace(/\s+/g,' ').trim());
        }
        // Common label spans
        for (const m of html.matchAll(/<span[^>]*class="[^"]*(?:product|title)[^"]*"[^>]*>([^<]{2,120})<\/span>/gi)) {
          names.add(m[1].replace(/\s+/g,' ').trim());
        }

        productNames = Array.from(names).filter(Boolean).slice(0, 20);
      }
    } catch {}
  }

  // If we have any products, ask Gemini to curate best 3 for context
  try {
    if (productNames.length > 0) {
      if (!GEMINI_API_KEY) return res.status(500).json({ error: "GEMINI_API_KEY missing" });
      const prompt =
        `You are a shopping assistant. User context: "${context}".\n` +
        `Product list from the store:\n- ${productNames.join("\n- ")}\n\n` +
        `Pick the best 3 for this user. Return a short bullet list: "• NAME — reason".`;

      const r = await fetch("https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent", {
        method: "POST",
        headers: { "Content-Type": "application/json", "x-goog-api-key": GEMINI_API_KEY },
        body: JSON.stringify({ contents: [{ role: "user", parts: [{ text: prompt }]}] })
      });
      const j = await r.json();
      const text = j?.candidates?.[0]?.content?.parts?.[0]?.text?.trim() || "";

      return res.json({ source: "boutique+gemini", usedProducts: productNames.slice(0,10), recs: text });
    }
  } catch {}

  // Fallback: pure Gemini (still valid)
  try {
    if (!GEMINI_API_KEY) return res.status(500).json({ error: "GEMINI_API_KEY missing" });
    const prompt = `Recommend 3 concise product ideas for: ${context}. Return a bullet list.`;
    const r = await fetch("https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent", {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-goog-api-key": GEMINI_API_KEY },
      body: JSON.stringify({ contents: [{ role: "user", parts: [{ text: prompt }]}] })
    });
    const j = await r.json();
    const text = j?.candidates?.[0]?.content?.parts?.[0]?.text?.trim() || "";
    return res.json({ source: "gemini", recs: text });
  } catch (e) {
    return res.status(500).json({ error: String(e) });
  }
});

const port = process.env.PORT || 8080;
app.listen(port, () => console.log(`copilot listening on :${port}`));
