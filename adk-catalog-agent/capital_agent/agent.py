from google.adk.agents import LlmAgent
import requests, os

AI_SVC = os.environ.get("AI_SVC", "http://ai-svc:8080")

def suggest(query: str) -> dict:
    try:
        r = requests.post(f"{AI_SVC}/api/suggest", json={"query": query}, timeout=15)
        r.raise_for_status()
        return r.json()
    except Exception as e:
        return {"error": str(e)}

capital_agent = LlmAgent(
    name="catalog_agent",
    model="gemini-2.5-flash-lite",
    description="Shopping assistant that queries Online Boutique via ai-svc and explains top picks.",
    instruction=(
        "When user asks for shopping help, call `suggest(query)` to fetch the 3 recommendations. "
        "Return a concise summary of those 3 picks with names and reasons."
    ),
    tools=[suggest],
)

# ADK loads the symbol "root_agent"
root_agent = capital_agent
