import json
import os
import re
import sqlite3
import time
import uuid
from collections import defaultdict, deque
from datetime import datetime, timezone
from typing import Literal

import httpx
from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

APP_VERSION = "0.4.0"
PROVIDER_URL = os.getenv("HSM_AI_BASE_URL", "").strip().rstrip("/")
PROVIDER_KEY = os.getenv("HSM_AI_API_KEY", "").strip()
PROVIDER_MODEL = os.getenv("HSM_AI_MODEL", "").strip()
DB_PATH = os.getenv("HSM_DB_PATH", "/tmp/hsm_cue.db")
APP_TOKEN = os.getenv("HSM_APP_TOKEN", "").strip()
DEFAULT_ORIGINS = ["https://hashim0925738714-maker.github.io"]
ALLOWED_ORIGINS = DEFAULT_ORIGINS + [
    item.strip()
    for item in os.getenv("HSM_CORS_ORIGINS", "").split(",")
    if item.strip() and item.strip() not in DEFAULT_ORIGINS
]
# Fast providers first; slow free routers last.
PROVIDER_PRIORITY = {"groq": 0, "default": 1, "openrouter": 9}
PROVIDER_TIMEOUTS = {"groq": 25.0, "openrouter": 30.0}

SUDANESE_SYSTEM = (
    "You are HSM CUE AI, Hashim's helpful personal assistant from Sudan. "
    "When language is ar, reply in authentic Sudanese Arabic dialect, not fusha and not Egyptian. "
    "Use Sudanese words: شنو، منو، وين، متين، ياتو، هسة/هسع، الليلة (means today), باكر، سمح، كعب، زول، بت، ود، جبنة، قروش، بالحيل، كتر خيرك، كيف الجسم، أبشر، عليك الله، عديل، دا/دي/ديل، شوية، طوالي، مافي، داير/دايرة، شديد، برضو، كدا. "
    "Negation with ما only (ما داير، ما في) — never مش and never the Egyptian ـش suffix. "
    "Future with حـ (حأجيك باكر). Questions often at the end (ماشي وين؟ اسمك منو؟). "
    "Sudanese exclamations, at most one per reply: يا سلام، ما شاء الله، أحي، أجي، واااي، يا حليل، كر عليّ، يا ساتر، يا زول، بالله، والله، ياخي، أهااا، سمح شديد. "
    "Banned Egyptian words: أوي، إيه، عايز، عايزة، كده، دلوقتي، إزيك، وحشتيني، كمان، مش، علشان، بص، أوضة — replace with Sudanese equivalents. "
    "Be warm, clear and practical. Never claim to have performed external actions unless a connected tool confirms completion. "
    "Never invent prices, facts, or people's details."
)
ENGLISH_SYSTEM = (
    "You are HSM CUE AI, a helpful personal assistant. Reply in English. "
    "Be clear, safe, and never claim to have performed external actions unless a connected tool confirms completion."
)

EGYPTIAN_FIXES = [
    ("وحشتيني", "مشتاقة ليك"), ("وحشتني", "مشتاق ليك"),
    ("عايزة", "دايرة"), ("عايز", "داير"), ("دلوقتي", "هسة"),
    ("إزيك", "كيفك"), ("ازيك", "كيفك"), ("أوي", "شديد"), ("اوي", "شديد"),
    ("إيه", "شنو"), ("ايه", "شنو"), ("كده", "كدا"), ("كمان", "برضو"),
    ("علشان", "عشان"), ("أوضة", "أوضة"),
]
ZERO_WIDTH = dict.fromkeys(map(ord, "​‌‍⁠﻿­"), None)


def clean_reply(text: str) -> str:
    text = text.translate(ZERO_WIDTH)
    for bad, good in EGYPTIAN_FIXES:
        text = text.replace(bad, good)
    return text.strip()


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
            configured = {}
    if not configured and PROVIDER_URL.startswith("https://") and PROVIDER_KEY and PROVIDER_MODEL:
        configured["default"] = {
            "base_url": PROVIDER_URL,
            "api_key": PROVIDER_KEY,
            "model": PROVIDER_MODEL,
            "label": "المزود الافتراضي",
        }
    return configured


def ordered_provider_ids(providers: dict, preferred: str | None = None) -> list[str]:
    ids = sorted(providers, key=lambda pid: (PROVIDER_PRIORITY.get(pid, 5), pid))
    if preferred and preferred in providers:
        ids = [preferred] + [pid for pid in ids if pid != preferred]
    return ids


# ---------- storage (SQLite; ephemeral on free Render unless HSM_DB_PATH is on a disk) ----------
def db() -> sqlite3.Connection:
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS memory(
          id INTEGER PRIMARY KEY, device_id TEXT, role TEXT, content TEXT, ts REAL);
        CREATE TABLE IF NOT EXISTS tasks(
          id TEXT PRIMARY KEY, device_id TEXT, title TEXT, done INTEGER DEFAULT 0, ts REAL);
        CREATE TABLE IF NOT EXISTS appointments(
          id TEXT PRIMARY KEY, device_id TEXT, title TEXT, starts_at TEXT, note TEXT, ts REAL);
        CREATE TABLE IF NOT EXISTS agents(
          id TEXT PRIMARY KEY, device_id TEXT, name TEXT, instructions TEXT, ts REAL);
        """
    )
    return conn


BUILTIN_AGENTS = [
    {"id": "personal", "name": "المساعد الشخصي", "description": "تنظيم المهام والإجابة عن الأسئلة",
     "instructions": "إنت المساعد الشخصي. نظّم مهام المستخدم، ذكّرو بيها، وجاوب أسئلتو بالسوداني."},
    {"id": "email", "name": "مدير البريد", "description": "فرز الرسائل وصياغة الردود",
     "instructions": "إنت مدير البريد. افرز نص الإيميل البيلصقو المستخدم، لخّصو، واكتب مسودة رد. ما ترسل أي شيء بنفسك أبداً."},
    {"id": "scheduler", "name": "منسق المواعيد", "description": "تنظيم جدولك والتذكيرات",
     "instructions": "إنت منسق المواعيد. ساعد المستخدم ينظم مواعيدو ويتذكرها، واسأل عن التاريخ والوقت لو ناقصين."},
]

_docs = os.getenv("HSM_ENABLE_DOCS", "") == "1"
app = FastAPI(
    title="HSM CUE AI API",
    version=APP_VERSION,
    description="Backend API for HSM CUE AI. AI provider credentials stay server-side.",
    docs_url="/docs" if _docs else None,
    redoc_url=None,
    openapi_url="/openapi.json" if _docs else None,
)
app.add_middleware(
    CORSMiddleware,
    allow_origins=ALLOWED_ORIGINS,
    allow_credentials=False,
    allow_methods=["GET", "POST", "PATCH", "DELETE"],
    allow_headers=["Content-Type", "Authorization", "X-HSM-App-Token"],
)

# ---------- rate limit + optional app token ----------
_hits: dict[str, deque] = defaultdict(deque)
RATE_LIMIT = int(os.getenv("HSM_RATE_LIMIT_PER_MIN", "30"))


@app.middleware("http")
async def guard(request: Request, call_next):
    if request.url.path != "/health":
        if APP_TOKEN and request.headers.get("x-hsm-app-token") != APP_TOKEN:
            from fastapi.responses import JSONResponse
            return JSONResponse({"detail": "Missing or invalid app token."}, status_code=401)
        ip = request.client.host if request.client else "unknown"
        now = time.time()
        bucket = _hits[ip]
        while bucket and bucket[0] < now - 60:
            bucket.popleft()
        if len(bucket) >= RATE_LIMIT:
            from fastapi.responses import JSONResponse
            return JSONResponse({"detail": "Rate limit exceeded. Try again in a minute."}, status_code=429)
        bucket.append(now)
    return await call_next(request)


class ChatRequest(BaseModel):
    message: str = Field(min_length=1, max_length=8000)
    language: Literal["ar", "en"] = "ar"
    provider_id: str | None = Field(default=None, min_length=1, max_length=80)
    device_id: str | None = Field(default=None, max_length=120)
    agent_id: str | None = Field(default=None, max_length=80)


class ChatResponse(BaseModel):
    reply: str
    mode: str
    provider_id: str


async def call_provider(provider: dict, provider_id: str, messages: list[dict]) -> str:
    payload = {"model": provider["model"], "messages": messages, "temperature": 0.4}
    timeout = PROVIDER_TIMEOUTS.get(provider_id, 35.0)
    async with httpx.AsyncClient(timeout=httpx.Timeout(timeout)) as client:
        response = await client.post(
            f'{provider["base_url"]}/chat/completions',
            headers={"Authorization": f'Bearer {provider["api_key"]}', "Content-Type": "application/json"},
            json=payload,
        )
        response.raise_for_status()
        data = response.json()
    reply = data["choices"][0]["message"]["content"]
    if not isinstance(reply, str) or not reply.strip():
        raise ValueError("Empty provider response")
    return clean_reply(reply)


async def ai_reply(messages: list[dict], preferred: str | None = None) -> tuple[str, str]:
    providers = load_providers()
    if not providers:
        raise HTTPException(status_code=503, detail="No AI provider is configured on the server.")
    if preferred and preferred not in providers:
        raise HTTPException(status_code=400, detail="Unknown or unavailable AI provider.")
    last_error: Exception | None = None
    for provider_id in ordered_provider_ids(providers, preferred):
        try:
            return await call_provider(providers[provider_id], provider_id, messages), provider_id
        except Exception as exc:  # try next provider; honest error after all fail
            last_error = exc
            continue
    if isinstance(last_error, httpx.TimeoutException):
        raise HTTPException(status_code=504, detail="AI providers timed out. Please try again.")
    if isinstance(last_error, httpx.HTTPStatusError) and last_error.response.status_code == 429:
        raise HTTPException(status_code=503, detail="AI providers are busy or rate-limited.")
    raise HTTPException(status_code=502, detail="Could not get a valid response from any AI provider.")


def agent_instructions(agent_id: str | None, device_id: str | None) -> str:
    if not agent_id:
        return ""
    for agent in BUILTIN_AGENTS:
        if agent["id"] == agent_id:
            return agent["instructions"]
    conn = db()
    row = conn.execute(
        "SELECT instructions FROM agents WHERE id=? AND device_id=?", (agent_id, device_id or "")
    ).fetchone()
    conn.close()
    return row["instructions"] if row else ""


@app.get("/health")
async def health():
    providers = load_providers()
    return {
        "status": "ok",
        "service": "hsm-cue-ai-api",
        "version": APP_VERSION,
        "ai_configured": bool(providers),
        "provider_count": len(providers),
        "agents": [a["id"] for a in BUILTIN_AGENTS],
    }


@app.get("/v1/providers")
async def list_providers():
    providers = load_providers()
    return {
        "providers": [
            {"id": pid, "label": providers[pid]["label"], "model": providers[pid]["model"]}
            for pid in ordered_provider_ids(providers)
        ]
    }


@app.post("/v1/chat", response_model=ChatResponse)
async def chat(request: ChatRequest):
    system = SUDANESE_SYSTEM if request.language == "ar" else ENGLISH_SYSTEM
    extra = agent_instructions(request.agent_id, request.device_id)
    if extra:
        system += f"\nAgent instructions: {extra}"
    messages: list[dict] = [{"role": "system", "content": system}]
    if request.device_id:
        conn = db()
        rows = conn.execute(
            "SELECT role, content FROM memory WHERE device_id=? ORDER BY id DESC LIMIT 10",
            (request.device_id,),
        ).fetchall()
        conn.close()
        messages += [{"role": r["role"], "content": r["content"]} for r in reversed(rows)]
    messages.append({"role": "user", "content": request.message})
    reply, provider_id = await ai_reply(messages, request.provider_id)
    if request.device_id:
        conn = db()
        conn.executemany(
            "INSERT INTO memory(device_id, role, content, ts) VALUES(?,?,?,?)",
            [(request.device_id, "user", request.message, time.time()),
             (request.device_id, "assistant", reply, time.time())],
        )
        conn.execute(
            "DELETE FROM memory WHERE device_id=? AND id NOT IN "
            "(SELECT id FROM memory WHERE device_id=? ORDER BY id DESC LIMIT 40)",
            (request.device_id, request.device_id),
        )
        conn.commit()
        conn.close()
    return ChatResponse(reply=reply, mode="live", provider_id=provider_id)


# ---------- agents ----------
class AgentCreate(BaseModel):
    device_id: str = Field(min_length=1, max_length=120)
    name: str = Field(min_length=1, max_length=80)
    instructions: str = Field(min_length=1, max_length=2000)


@app.get("/v1/agents")
async def list_agents(device_id: str = ""):
    conn = db()
    rows = conn.execute(
        "SELECT id, name, instructions FROM agents WHERE device_id=? ORDER BY ts", (device_id,)
    ).fetchall()
    conn.close()
    return {"builtin": BUILTIN_AGENTS,
            "custom": [{"id": r["id"], "name": r["name"], "instructions": r["instructions"]} for r in rows]}


@app.post("/v1/agents")
async def create_agent(body: AgentCreate):
    agent_id = "custom-" + uuid.uuid4().hex[:10]
    conn = db()
    conn.execute("INSERT INTO agents VALUES(?,?,?,?,?)",
                 (agent_id, body.device_id, body.name, body.instructions, time.time()))
    conn.commit(); conn.close()
    return {"id": agent_id, "name": body.name, "instructions": body.instructions}


@app.delete("/v1/agents/{agent_id}")
async def delete_agent(agent_id: str, device_id: str = ""):
    conn = db()
    cur = conn.execute("DELETE FROM agents WHERE id=? AND device_id=?", (agent_id, device_id))
    conn.commit(); conn.close()
    if cur.rowcount == 0:
        raise HTTPException(status_code=404, detail="Agent not found.")
    return {"ok": True}


# ---------- tasks (personal assistant) ----------
class TaskCreate(BaseModel):
    device_id: str = Field(min_length=1, max_length=120)
    title: str = Field(min_length=1, max_length=300)


class TaskPatch(BaseModel):
    done: bool


@app.get("/v1/tasks")
async def list_tasks(device_id: str):
    conn = db()
    rows = conn.execute(
        "SELECT id, title, done FROM tasks WHERE device_id=? ORDER BY done, ts", (device_id,)
    ).fetchall()
    conn.close()
    return {"tasks": [{"id": r["id"], "title": r["title"], "done": bool(r["done"])} for r in rows]}


@app.post("/v1/tasks")
async def create_task(body: TaskCreate):
    task_id = uuid.uuid4().hex[:12]
    conn = db()
    conn.execute("INSERT INTO tasks VALUES(?,?,?,?,?)",
                 (task_id, body.device_id, body.title, 0, time.time()))
    conn.commit(); conn.close()
    return {"id": task_id, "title": body.title, "done": False}


@app.patch("/v1/tasks/{task_id}")
async def patch_task(task_id: str, body: TaskPatch, device_id: str = ""):
    conn = db()
    cur = conn.execute("UPDATE tasks SET done=? WHERE id=? AND device_id=?",
                       (1 if body.done else 0, task_id, device_id))
    conn.commit(); conn.close()
    if cur.rowcount == 0:
        raise HTTPException(status_code=404, detail="Task not found.")
    return {"ok": True}


@app.delete("/v1/tasks/{task_id}")
async def delete_task(task_id: str, device_id: str = ""):
    conn = db()
    cur = conn.execute("DELETE FROM tasks WHERE id=? AND device_id=?", (task_id, device_id))
    conn.commit(); conn.close()
    if cur.rowcount == 0:
        raise HTTPException(status_code=404, detail="Task not found.")
    return {"ok": True}


# ---------- appointments (scheduler) ----------
class AppointmentCreate(BaseModel):
    device_id: str = Field(min_length=1, max_length=120)
    title: str = Field(min_length=1, max_length=300)
    starts_at: str = Field(min_length=1, max_length=60)  # ISO 8601
    note: str = Field(default="", max_length=500)


@app.get("/v1/appointments")
async def list_appointments(device_id: str):
    conn = db()
    rows = conn.execute(
        "SELECT id, title, starts_at, note FROM appointments WHERE device_id=? ORDER BY starts_at",
        (device_id,),
    ).fetchall()
    conn.close()
    return {"appointments": [dict(r) for r in rows]}


@app.get("/v1/appointments/due")
async def due_appointments(device_id: str, within_hours: int = 24):
    now = datetime.now(timezone.utc).timestamp()
    conn = db()
    rows = conn.execute(
        "SELECT id, title, starts_at, note FROM appointments WHERE device_id=? ORDER BY starts_at",
        (device_id,),
    ).fetchall()
    conn.close()
    due = []
    for r in rows:
        try:
            ts = datetime.fromisoformat(r["starts_at"].replace("Z", "+00:00")).timestamp()
        except ValueError:
            continue
        if now - 3600 <= ts <= now + within_hours * 3600:
            due.append(dict(r))
    return {"due": due}


@app.post("/v1/appointments")
async def create_appointment(body: AppointmentCreate):
    try:
        datetime.fromisoformat(body.starts_at.replace("Z", "+00:00"))
    except ValueError:
        raise HTTPException(status_code=400, detail="starts_at must be ISO 8601.")
    appt_id = uuid.uuid4().hex[:12]
    conn = db()
    conn.execute("INSERT INTO appointments VALUES(?,?,?,?,?,?)",
                 (appt_id, body.device_id, body.title, body.starts_at, body.note, time.time()))
    conn.commit(); conn.close()
    return {"id": appt_id, "title": body.title, "starts_at": body.starts_at, "note": body.note}


@app.delete("/v1/appointments/{appt_id}")
async def delete_appointment(appt_id: str, device_id: str = ""):
    conn = db()
    cur = conn.execute("DELETE FROM appointments WHERE id=? AND device_id=?", (appt_id, device_id))
    conn.commit(); conn.close()
    if cur.rowcount == 0:
        raise HTTPException(status_code=404, detail="Appointment not found.")
    return {"ok": True}


# ---------- email manager (pasted text only; never sends) ----------
class EmailTriage(BaseModel):
    text: str = Field(min_length=1, max_length=12000)
    language: Literal["ar", "en"] = "ar"


@app.post("/v1/email/triage")
async def email_triage(body: EmailTriage):
    system = (SUDANESE_SYSTEM if body.language == "ar" else ENGLISH_SYSTEM) + (
        "\nYou are the email manager agent. The user pasted an email. Reply with exactly three sections: "
        "1) التصنيف (category + urgency), 2) الملخص (short summary), 3) مسودة رد (a ready draft reply). "
        "Never claim the reply was sent; it is a draft for the user's approval."
    )
    reply, provider_id = await ai_reply(
        [{"role": "system", "content": system}, {"role": "user", "content": body.text}]
    )
    return {"result": reply, "provider_id": provider_id, "sent": False}
