from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

app = FastAPI(
    title="HSM CUE AI API",
    version="0.1.0",
    description="Backend foundation for HSM personal assistant.",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["http://localhost:5000", "http://localhost:8080"],
    allow_credentials=False,
    allow_methods=["GET", "POST"],
    allow_headers=["Content-Type", "Authorization"],
)

class ChatRequest(BaseModel):
    message: str = Field(min_length=1, max_length=8000)
    language: str = Field(default="ar", max_length=8)

class ChatResponse(BaseModel):
    reply: str
    mode: str = "starter"

@app.get("/health")
async def health():
    return {"status": "ok", "service": "hsm-cue-ai-api", "version": "0.1.0"}

@app.post("/v1/chat", response_model=ChatResponse)
async def chat(request: ChatRequest):
    # Safe starter response. A model provider will be added through
    # server-side environment variables in a later phase.
    return ChatResponse(
        reply=(
            "استلمت رسالتك. واجهة المحادثة تعمل، لكن محرك الذكاء الاصطناعي "
            "لم يُربط بعد. أضف مزوداً من إعدادات الخادم لتفعيل الإجابات الذكية."
        ),
        mode="starter",
    )
