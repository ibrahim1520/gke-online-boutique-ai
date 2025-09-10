import os, json, re
from typing import List
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel

# robust import for generated stubs
try:
    from app.gen import demo_pb2, demo_pb2_grpc
except Exception:
    import sys
    sys.path.append("/app/app/gen")
    import demo_pb2, demo_pb2_grpc

import grpc
import vertexai
from vertexai.generative_models import GenerativeModel

PRODUCT_CATALOG_ADDR = os.getenv("PRODUCT_CATALOG_ADDR", "productcatalogservice:3550")
VERTEX_PROJECT = os.getenv("GOOGLE_CLOUD_PROJECT")
VERTEX_LOCATION = os.getenv("VERTEX_LOCATION", "us-central1")
GEMINI_MODEL = os.getenv("GEMINI_MODEL", "gemini-2.5-flash-lite")

app = FastAPI(title="ai-svc", version="1.0.1")

class SuggestRequest(BaseModel):
    query: str

class Suggestion(BaseModel):
    product_id: str
    product_name: str
    reason: str

class SuggestResponse(BaseModel):
    suggestions: List[Suggestion]

def list_products():
    with grpc.insecure_channel(PRODUCT_CATALOG_ADDR) as channel:
        stub = demo_pb2_grpc.ProductCatalogServiceStub(channel)
        resp = stub.ListProducts(demo_pb2.Empty())
        return resp.products

def build_prompt(query: str, products) -> str:
    items = []
    for p in products:
        desc = (p.description or "").replace("\n"," ")
        items.append(f"- {p.id}: {p.name} — {desc[:200]}")
    catalog = "\n".join(items[:20])
    return f"""You are an e-commerce assistant.
User query: {query}
From this product catalog, choose exactly 3 products and explain why (1–2 lines each).
Return JSON ONLY: an array of 3 objects with keys: product_id, product_name, reason.
Catalog:
{catalog}
"""

@app.on_event("startup")
def init_vertex():
    if not VERTEX_PROJECT:
        raise RuntimeError("GOOGLE_CLOUD_PROJECT env var is required")
    vertexai.init(project=VERTEX_PROJECT, location=VERTEX_LOCATION)

@app.get("/healthz")
def healthz():
    return {"ok": True}

def _get_text_from_response(out) -> str:
    # Prefer .text; fallback to concatenating parts
    try:
        if getattr(out, "text", None):
            return out.text
    except Exception:
        pass
    try:
        parts = out.candidates[0].content.parts
        return "".join(getattr(p, "text", "") for p in parts)
    except Exception:
        return str(out)

@app.post("/api/suggest", response_model=SuggestResponse)
def suggest(payload: SuggestRequest):
    try:
        products = list_products()
    except Exception as e:
        raise HTTPException(status_code=502, detail=f"Catalog error: {e}")

    try:
        model = GenerativeModel(GEMINI_MODEL)
        # Ask explicitly for JSON
        try:
            out = model.generate_content(
                build_prompt(payload.query, products),
                generation_config={"response_mime_type": "application/json"}
            )
        except TypeError:
            # Some older SDKs don’t accept generation_config; fall back
            out = model.generate_content(build_prompt(payload.query, products))

        text = _get_text_from_response(out).strip()

        # If code fences exist, strip them
        if text.startswith("```"):
            text = text.strip("`")
            text = "\n".join(line for line in text.splitlines() if not line.lower().startswith("json"))

        # Try strict JSON first
        try:
            arr = json.loads(text)
        except Exception:
            # Fallback: extract the first JSON array substring
            m = re.search(r"\\[.*?\\]", text, flags=re.S)
            if not m:
                raise
            arr = json.loads(m.group(0))

        by_id = {p.id: p for p in products}
        by_name = {p.name: p for p in products}
        final = []
        for item in (arr[:3] if isinstance(arr, list) else []):
            pid = item.get("product_id")
            pname = item.get("product_name")
            reason = item.get("reason", "")
            if not pid and pname in by_name:
                pid = by_name[pname].id
            if not pname and pid in by_id:
                pname = by_id[pid].name
            if pid and pname:
                final.append({"product_id": pid, "product_name": pname, "reason": reason})
        if not final:
            final = [{"product_id": p.id, "product_name": p.name, "reason": "Relevant"} for p in products[:3]]
        return {"suggestions": final}
    except Exception as e:
        raise HTTPException(status_code=502, detail=f"Gemini error: {e}")
