from fastapi import FastAPI
from pydantic import BaseModel
import os
import httpx
import google.generativeai as genai

app = FastAPI(title="Copilot Service")

class ChatIn(BaseModel):
    message: str

class RecsIn(BaseModel):
    query: str | None = None

@app.on_event("startup")
def setup():
    key = os.getenv("GEMINI_API_KEY")
    if key:
        genai.configure(api_key=key)

@app.get("/healthz")
def healthz():
    return {"status": "ok"}

@app.post("/chat")
def chat(body: ChatIn):
    key = os.getenv("GEMINI_API_KEY")
    if not key:
        return {"error": "GEMINI_API_KEY missing"}
    genai.configure(api_key=key)
    model = genai.GenerativeModel("gemini-1.5-flash")
    resp = model.generate_content(f"Answer briefly and helpfully: {body.message}")
    text = resp.text.strip() if getattr(resp, "text", None) else "No response"
    return {"reply": text}

@app.post("/recs")
def recs(body: RecsIn):
    key = os.getenv("GEMINI_API_KEY")
    if not key:
        return {"error": "GEMINI_API_KEY missing"}

    BOUTIQUE_URL = os.getenv("BOUTIQUE_URL", "http://frontend:8080")

    # pull a product list from the Online Boutique frontend (try common endpoints)
    catalog = None
    for path in ("/api/products", "/api/catalog", "/api"):
        try:
            r = httpx.get(f"{BOUTIQUE_URL}{path}", timeout=5)
            if r.headers.get("content-type","").startswith("application/json"):
                catalog = r.json()
                break
        except Exception:
            continue
    if catalog is None:
        return {"error": f"Could not reach Boutique at {BOUTIQUE_URL}"}

    # normalize product list shape
    items = catalog.get("items", catalog) if isinstance(catalog, dict) else catalog
    items = items if isinstance(items, list) else []

    # keep a small sample for the prompt
    sample = [
        {"id": p.get("id"), "name": p.get("name"), "price": p.get("priceUsd") or p.get("price")}
        for p in items[:10]
    ]

    # ask Gemini to suggest 3 items
    genai.configure(api_key=key)
    model = genai.GenerativeModel("gemini-1.5-flash")
    user_need = body.query or "general tech gifts"
    prompt = (
        "You are a helpful shopping assistant. From the list of products I give you, "
        f"suggest 3 items for: {user_need}. Return a short bullet list.\n\n"
        f"Products:\n{sample}"
    )
    resp = model.generate_content(prompt)
    text = resp.text.strip() if getattr(resp, "text", None) else "No response"
    return {"products_sampled": len(sample), "suggestions": text}
