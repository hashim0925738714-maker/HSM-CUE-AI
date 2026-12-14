import os
from typing import Literal

import httpx
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

APP_VERSION = "0.2.0"
PROVIDER_URL = os.getenv("HSM_AI_BASE_URL", "").strip().rstrip("/")
PROVIDER_KEY = os.getenv("HSM_AI_API_KEY", "").strip()
PROVIDER_MODEL = os.getenv("HSM_AI_MODEL", "").strip()
ALLOWED_ORIGINS = [
    item.strip()
    for item in os.getenv("HSM_CORS_ORIGINS", "").split(",")
    if item.strip()
]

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


class ChatResponse(BaseModel):
    reply: str
    mode: str


@app.get("/health")
async def health():
    return {
        "status": "ok",
        "service": "hsm-cue-ai-api",
        "version": APP_VERSION,
        "ai_configured": bool(PROVIDER_URL and PROVIDER_KEY and PROVIDER_MODEL),
    }


@app.post("/v1/chat", response_model=ChatResponse)
async def chat(request: ChatRequest):
    if not (PROVIDER_URL and PROVIDER_KEY and PROVIDER_MODEL):
        raise HTTPException(
            status_code=503,
            detail="AI provider is not configured. Set HSM_AI_BASE_URL, HSM_AI_API_KEY and HSM_AI_MODEL on the server.",
        )

    if not PROVIDER_URL.startswith("https://"):
        raise HTTPException(
            status_code=503,
            detail="The AI provider URL must use HTTPS.",
        )

    payload = {
        "model": PROVIDER_MODEL,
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
                f"{PROVIDER_URL}/chat/completions",
                headers={
                    "Authorization": f"Bearer {PROVIDER_KEY}",
                    "Content-Type": "application/json",
                },
                json=payload,
            )
            response.raise_for_status()
            data = response.json()
        reply = data["choices"][0]["message"]["content"]
        if not isinstance(reply, str) or not reply.strip():
            raise ValueError("Empty provider response")
        return ChatResponse(reply=reply.strip(), mode="live")
    except httpx.TimeoutException:
        raise HTTPException(status_code=504, detail="AI provider timed out. Please try again.")
    except httpx.HTTPStatusError as exc:
        # Do not expose provider response bodies or credentials to the client.
        status = exc.response.status_code
        if status == 429:
            raise HTTPException(status_code=503, detail="AI provider is busy or rate-limited.")
        raise HTTPException(status_code=502, detail="AI provider request failed.")
    except (httpx.HTTPError, KeyError, IndexError, TypeError, ValueError):
        raise HTTPException(status_code=502, detail="Could not get a valid response from the AI provider.")
