import os, uvicorn
from fastapi import FastAPI
from google.adk.cli.fast_api import get_fast_api_app

app: FastAPI = get_fast_api_app(
    agents_dir=".",                        # looks for capital_agent/root_agent
    session_service_uri="sqlite:///./sessions.db",
    allow_origins=["*"],
    web=True                               # serve the ADK web UI
)

if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=int(os.environ.get("PORT", 8080)))
