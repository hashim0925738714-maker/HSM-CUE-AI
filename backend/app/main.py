import json
import os
from typing import Literal

import httpx
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

APP_VERSION = "0.3.0"
PROVIDER_URL = os.getenv("HSM_AI_BASE_URL", "").strip().rstrip("/")
PROVIDER_KEY = os.getenv("HSM_AI_API_KEY", "").strip()
PROVIDER_MODEL = os.getenv("HSM_AI_MODEL", "").strip()
ALLOWED_ORIGINS = [
    item.strip()
    for item in os.getenv("HSM_CORS_ORIGINS", "").split(",")
    if item.strip()
]


def load_providers() -> dict[str, dict[str, str]]:
    """Load provider credentials only from server environment variables."""
    raw = os.getenv("HSM_AI_PROVIDERS", "").strip()
    configured: dict[str, dict[str, str]] = {}
    if raw:
        try:
            parsed = json.loads(raw)
            if not isinstance(parsed, dict):
                raise ValueError("HSM_AI_PROVIDERS must be a JSON object")
            for provider_id, item in parsed.items():
                if not isinstance(provider_id, str) or not provider_id.replace("-", "").replace("_", "").isalnum():
                    continue
                if not isinstance(item, dict):
                    continue
                base_url = str(item.get("base_url", "")).strip().rstrip("/")
                api_key = str(item.get("api_key", "")).strip()
                model = str(item.get("model", "")).strip()
                label = str(item.get("label", provider_id)).strip()[:60]
                if base_url.startswith("https://") and api_key and model:
                    configured[provider_id] = {
                        "base_url": base_url,
                        "api_key": api_key,
                        "model": model,
                        "label": label or provider_id,
                    }
        except (json.JSONDecodeError, ValueError):
            # Invalid provider configuration is ignored; no secret is returned.
            configured = {}

    if not configured and PROVIDER_URL.startswith("https://") and PROVIDER_KEY and PROVIDER_MODEL:
        configured["default"] = {
            "base_url": PROVIDER_URL,
            "api_key": PROVIDER_KEY,
            "model": PROVIDER_MODEL,
            "label": "المزود الافتراضي",
        }
    return configured


app = FastAPI(
    title="HSM CUE AI API",
    version=APP_VERSION,
    description="Backend API for HSM CUE AI. AI provider credentials stay server-side.",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=ALLOWED_ORIGINS,
    allow_credentials=False,
    allow_methods=["GET", "POST"],
    allow_headers=["Content-Type", "Authorization"],
)


class ChatRequest(BaseModel):
    message: str = Field(min_length=1, max_length=8000)
    language: Literal["ar", "en"] = "ar"
    provider_id: str | None = Field(default=None, min_length=1, max_length=80)


class ChatResponse(BaseModel):
    reply: str
    mode: str
    provider_id: str


@app.get("/health")
async def health():
    providers = load_providers()
    return {
        "status": "ok",
        "service": "hsm-cue-ai-api",
        "version": APP_VERSION,
        "ai_configured": bool(providers),
        "provider_count": len(providers),
    }


@app.get("/v1/providers")
async def list_providers():
    """Return public provider labels and model names, never credentials or base URLs."""
    providers = load_providers()
    return {
        "providers": [
            {"id": provider_id, "label": item["label"], "model": item["model"]}
            for provider_id, item in sorted(providers.items())
        ]
    }


@app.post("/v1/chat", response_model=ChatResponse)
async def chat(request: ChatRequest):
    providers = load_providers()
    if not providers:
        raise HTTPException(
            status_code=503,
            detail="No AI provider is configured on the server.",
        )

    provider_id = request.provider_id or next(iter(sorted(providers)))
    provider = providers.get(provider_id)
    if provider is None:
        raise HTTPException(status_code=400, detail="Unknown or unavailable AI provider.")

    payload = {
        "model": provider["model"],
        "messages": [
            {
                "role": "system",
                "content": (
                    "You are HSM CUE AI, a helpful personal assistant. "
                    "Reply in Arabic when language is ar and English when language is en. "
                    "Be clear, safe, and never claim to have performed external actions "
                    "unless a connected tool confirms completion."
                ),
            },
            {"role": "user", "content": request.message},
        ],
        "temperature": 0.4,
    }

    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(45.0)) as client:
            response = await client.post(
                f'{provider["base_url"]}/chat/completions',
                headers={
                    "Authorization": f'Bearer {provider["api_key"]}',
                    "Content-Type": "application/json",
                },
                json=payload,
            )
            response.raise_for_status()
            data = response.json()
        reply = data["choices"][0]["message"]["content"]
        if not isinstance(reply, str) or not reply.strip():
            raise ValueError("Empty provider response")
        return ChatResponse(
            reply=reply.strip(),
            mode="live",
            provider_id=provider_id,
        )
    except httpx.TimeoutException:
        raise HTTPException(status_code=504, detail="AI provider timed out. Please try again.")
    except httpx.HTTPStatusError as exc:
        status = exc.response.status_code
        if status == 429:
            raise HTTPException(status_code=503, detail="AI provider is busy or rate-limited.")
        raise HTTPException(status_code=502, detail="AI provider request failed.")
    except (httpx.HTTPError, KeyError, IndexError, TypeError, ValueError):
        raise HTTPException(status_code=502, detail="Could not get a valid response from the AI provider.")
