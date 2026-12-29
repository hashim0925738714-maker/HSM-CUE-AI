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

APP_VERSION = "0.5.0"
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
        CREATE TABLE IF NOT EXISTS facts(
          id TEXT PRIMARY KEY, device_id TEXT, text TEXT, ts REAL);
        CREATE TABLE IF NOT EXISTS goals(
          id TEXT PRIMARY KEY, device_id TEXT, title TEXT, category TEXT,
          target TEXT, progress INTEGER DEFAULT 0, done INTEGER DEFAULT 0, ts REAL);
        CREATE TABLE IF NOT EXISTS goal_entries(
          id TEXT PRIMARY KEY, goal_id TEXT, device_id TEXT, note TEXT,
          progress INTEGER, ts REAL);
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
        "features": ["chat", "agents", "tasks", "appointments", "memory", "goals", "feed", "ideas", "email-triage"],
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


REMEMBER_PREFIXES = ("تذكر أن", "تذكر ان", "احفظ أن", "احفظ ان", "اتذكر أن", "remember that", "remember:")


@app.post("/v1/chat", response_model=ChatResponse)
async def chat(request: ChatRequest):
    # «تذكر أن ...» saves a memory fact without spending AI quota.
    lowered = request.message.strip().lower()
    for prefix in REMEMBER_PREFIXES:
        if lowered.startswith(prefix) and request.device_id:
            fact = request.message.strip()[len(prefix):].strip(" :،")
            if fact:
                conn = db()
                conn.execute("INSERT INTO facts VALUES(?,?,?,?)",
                             (uuid.uuid4().hex[:12], request.device_id, fact[:500], time.time()))
                conn.commit(); conn.close()
                reply = f"حاضر يا زول، حفظتها في ذاكرتي ✅: {fact}" if request.language == "ar" else f"Saved to memory ✅: {fact}"
                return ChatResponse(reply=reply, mode="memory", provider_id="local")
    system = SUDANESE_SYSTEM if request.language == "ar" else ENGLISH_SYSTEM
    if request.device_id:
        conn = db()
        fact_rows = conn.execute(
            "SELECT text FROM facts WHERE device_id=? ORDER BY ts DESC LIMIT 20",
            (request.device_id,)).fetchall()
        goal_rows = conn.execute(
            "SELECT title, progress FROM goals WHERE device_id=? AND done=0 ORDER BY ts LIMIT 10",
            (request.device_id,)).fetchall()
        conn.close()
        if fact_rows:
            system += "\nSaved facts about the user (use naturally, never recite the list): " + "; ".join(r["text"] for r in fact_rows)
        if goal_rows:
            system += "\nUser active goals: " + "; ".join(f'{r["title"]} ({r["progress"]}%)' for r in goal_rows)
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


# ---------- memory facts ----------
class FactCreate(BaseModel):
    device_id: str = Field(min_length=1, max_length=120)
    text: str = Field(min_length=1, max_length=500)


@app.get("/v1/memory")
async def list_facts(device_id: str):
    conn = db()
    rows = conn.execute("SELECT id, text, ts FROM facts WHERE device_id=? ORDER BY ts DESC", (device_id,)).fetchall()
    conn.close()
    return {"facts": [dict(r) for r in rows]}


@app.post("/v1/memory")
async def create_fact(body: FactCreate):
    fact_id = uuid.uuid4().hex[:12]
    conn = db()
    conn.execute("INSERT INTO facts VALUES(?,?,?,?)", (fact_id, body.device_id, body.text, time.time()))
    conn.commit(); conn.close()
    return {"id": fact_id, "text": body.text}


@app.delete("/v1/memory/{fact_id}")
async def delete_fact(fact_id: str, device_id: str = ""):
    conn = db()
    cur = conn.execute("DELETE FROM facts WHERE id=? AND device_id=?", (fact_id, device_id))
    conn.commit(); conn.close()
    if cur.rowcount == 0:
        raise HTTPException(status_code=404, detail="Fact not found.")
    return {"ok": True}


# ---------- goals ----------
class GoalCreate(BaseModel):
    device_id: str = Field(min_length=1, max_length=120)
    title: str = Field(min_length=1, max_length=200)
    category: str = Field(default="عام", max_length=40)
    target: str = Field(default="", max_length=200)


class GoalPatch(BaseModel):
    progress: int | None = Field(default=None, ge=0, le=100)
    done: bool | None = None
    title: str | None = Field(default=None, max_length=200)


class GoalEntryCreate(BaseModel):
    device_id: str = Field(min_length=1, max_length=120)
    note: str = Field(min_length=1, max_length=500)
    progress: int | None = Field(default=None, ge=0, le=100)


def _goal_dict(conn, row) -> dict:
    entries = conn.execute(
        "SELECT id, note, progress, ts FROM goal_entries WHERE goal_id=? ORDER BY ts DESC LIMIT 20",
        (row["id"],)).fetchall()
    return {**dict(row), "done": bool(row["done"]), "entries": [dict(e) for e in entries]}


@app.get("/v1/goals")
async def list_goals(device_id: str):
    conn = db()
    rows = conn.execute("SELECT * FROM goals WHERE device_id=? ORDER BY done, ts DESC", (device_id,)).fetchall()
    goals = [_goal_dict(conn, r) for r in rows]
    conn.close()
    return {"goals": goals}


@app.post("/v1/goals")
async def create_goal(body: GoalCreate):
    goal_id = uuid.uuid4().hex[:12]
    conn = db()
    conn.execute("INSERT INTO goals VALUES(?,?,?,?,?,?,?,?)",
                 (goal_id, body.device_id, body.title, body.category, body.target, 0, 0, time.time()))
    conn.commit()
    row = conn.execute("SELECT * FROM goals WHERE id=?", (goal_id,)).fetchone()
    goal = _goal_dict(conn, row)
    conn.close()
    return goal


@app.patch("/v1/goals/{goal_id}")
async def patch_goal(goal_id: str, body: GoalPatch, device_id: str = ""):
    conn = db()
    row = conn.execute("SELECT * FROM goals WHERE id=? AND device_id=?", (goal_id, device_id)).fetchone()
    if not row:
        conn.close()
        raise HTTPException(status_code=404, detail="Goal not found.")
    progress = body.progress if body.progress is not None else row["progress"]
    done = body.done if body.done is not None else bool(row["done"])
    if progress >= 100:
        done = True
    conn.execute("UPDATE goals SET progress=?, done=?, title=? WHERE id=?",
                 (progress, 1 if done else 0, body.title or row["title"], goal_id))
    conn.commit()
    row = conn.execute("SELECT * FROM goals WHERE id=?", (goal_id,)).fetchone()
    goal = _goal_dict(conn, row)
    conn.close()
    return goal


@app.post("/v1/goals/{goal_id}/entries")
async def add_goal_entry(goal_id: str, body: GoalEntryCreate):
    conn = db()
    row = conn.execute("SELECT * FROM goals WHERE id=? AND device_id=?", (goal_id, body.device_id)).fetchone()
    if not row:
        conn.close()
        raise HTTPException(status_code=404, detail="Goal not found.")
    progress = body.progress if body.progress is not None else row["progress"]
    conn.execute("INSERT INTO goal_entries VALUES(?,?,?,?,?,?)",
                 (uuid.uuid4().hex[:12], goal_id, body.device_id, body.note, progress, time.time()))
    conn.execute("UPDATE goals SET progress=?, done=? WHERE id=?",
                 (progress, 1 if progress >= 100 else row["done"], goal_id))
    conn.commit()
    row = conn.execute("SELECT * FROM goals WHERE id=?", (goal_id,)).fetchone()
    goal = _goal_dict(conn, row)
    conn.close()
    return goal


@app.delete("/v1/goals/{goal_id}")
async def delete_goal(goal_id: str, device_id: str = ""):
    conn = db()
    cur = conn.execute("DELETE FROM goals WHERE id=? AND device_id=?", (goal_id, device_id))
    conn.execute("DELETE FROM goal_entries WHERE goal_id=? AND device_id=?", (goal_id, device_id))
    conn.commit(); conn.close()
    if cur.rowcount == 0:
        raise HTTPException(status_code=404, detail="Goal not found.")
    return {"ok": True}


# ---------- daily feed / brief (built from real user data, no AI quota) ----------
SUDANESE_TIPS = [
    "نصيحة الليلة: رتّب مهامك من الأهم، وابدأ بواحدة صغيرة عشان تتحرك.",
    "نصيحة الليلة: راجع مواعيد باكر من هسة، وجهّز حاجاتك بدري.",
    "نصيحة الليلة: أي زبون منتظر رد، الرد السريع بيبني الثقة والمبيعات.",
    "نصيحة الليلة: خصّص نص ساعة لهدفك الأكبر، الاستمرارية أهم من الحماس.",
    "نصيحة الليلة: اكتب مصاريف اليوم، القروش البتتتبع ما بتضيع.",
    "نصيحة الليلة: اشرب جبنتك على مهل، وخطط لباكر قبل ما تنوم.",
    "نصيحة الليلة: خطوة واحدة صاح كل يوم بتصل بيك بعيد، بالحيل.",
]


@app.get("/v1/feed")
async def daily_feed(device_id: str):
    now = datetime.now(timezone.utc)
    conn = db()
    tasks = conn.execute("SELECT title, done FROM tasks WHERE device_id=? ORDER BY done, ts", (device_id,)).fetchall()
    appts = conn.execute("SELECT title, starts_at FROM appointments WHERE device_id=? ORDER BY starts_at", (device_id,)).fetchall()
    goals = conn.execute("SELECT title, progress FROM goals WHERE device_id=? AND done=0 ORDER BY ts", (device_id,)).fetchall()
    facts_count = conn.execute("SELECT COUNT(*) c FROM facts WHERE device_id=?", (device_id,)).fetchone()["c"]
    conn.close()
    open_tasks = [t["title"] for t in tasks if not t["done"]]
    done_tasks = [t["title"] for t in tasks if t["done"]]
    upcoming = []
    for a in appts:
        try:
            ts = datetime.fromisoformat(a["starts_at"].replace("Z", "+00:00")).timestamp()
        except ValueError:
            continue
        if ts >= now.timestamp() - 3600:
            upcoming.append({"title": a["title"], "starts_at": a["starts_at"]})
    cards = []
    if upcoming:
        cards.append({"icon": "calendar", "title": "مواعيدك الجاية",
                      "body": "\n".join(f'• {u["title"]} — {u["starts_at"][:16].replace("T", " ")}' for u in upcoming[:5])})
    if open_tasks:
        cards.append({"icon": "tasks", "title": f"مهام مفتوحة ({len(open_tasks)})",
                      "body": "\n".join(f"• {t}" for t in open_tasks[:5])})
    if done_tasks:
        cards.append({"icon": "done", "title": "أنجزت ✅", "body": "\n".join(f"• {t}" for t in done_tasks[:5])})
    if goals:
        cards.append({"icon": "goals", "title": "أهدافك",
                      "body": "\n".join(f'• {g["title"]} — {g["progress"]}%' for g in goals[:5])})
    cards.append({"icon": "tip", "title": "نصيحة سودانية", "body": SUDANESE_TIPS[now.timetuple().tm_yday % len(SUDANESE_TIPS)]})
    if not (upcoming or open_tasks or goals):
        cards.insert(0, {"icon": "start", "title": "ابدأ يومك",
                         "body": "ضيف مهمة أو هدف أو موعد، والموجز بيتبني من حاجاتك الحقيقية كل يوم."})
    return {"date": now.date().isoformat(), "cards": cards,
            "counts": {"open_tasks": len(open_tasks), "upcoming": len(upcoming),
                       "goals": len(goals), "facts": facts_count}}


# ---------- ideas (AI when available, honest local fallback) ----------
FALLBACK_IDEAS = [
    {"title": "نظّم يومك", "prompt": "أها، نظّم لي يومي الليلة حسب مهامي ومواعيدي"},
    {"title": "إعلان بيع", "prompt": "اكتب لي إعلان بيع جذاب بالسوداني لمنتجي"},
    {"title": "خطة هدف", "prompt": "ساعدني أعمل خطة عملية لهدفي خطوة خطوة"},
    {"title": "رد على زبون", "prompt": "اكتب لي رد مهذب على زبون زعلان بالسوداني"},
    {"title": "قصة سودانية", "prompt": "احكي لي قصة سودانية قصيرة من القضارف"},
    {"title": "ميزانية", "prompt": "ساعدني أنظم ميزانيتي الشهرية بالجنيه"},
]


@app.get("/v1/ideas")
async def ideas(device_id: str = "", language: Literal["ar", "en"] = "ar"):
    context_bits = []
    if device_id:
        conn = db()
        goals = conn.execute("SELECT title FROM goals WHERE device_id=? AND done=0 LIMIT 5", (device_id,)).fetchall()
        facts = conn.execute("SELECT text FROM facts WHERE device_id=? ORDER BY ts DESC LIMIT 5", (device_id,)).fetchall()
        conn.close()
        context_bits = [g["title"] for g in goals] + [f["text"] for f in facts]
    try:
        system = (SUDANESE_SYSTEM if language == "ar" else ENGLISH_SYSTEM) + (
            "\nSuggest exactly 6 short, useful things the user can ask you today, tailored to their context. "
            "Reply with ONLY a JSON array of objects {\"title\": short title, \"prompt\": full message to send}. No other text.")
        user = "Context: " + ("; ".join(context_bits) if context_bits else "a Sudanese developer/creator")
        reply, provider_id = await ai_reply(
            [{"role": "system", "content": system}, {"role": "user", "content": user}])
        match = re.search(r"\[.*\]", reply, re.S)
        parsed = json.loads(match.group(0)) if match else []
        clean = [{"title": str(i["title"])[:60], "prompt": str(i["prompt"])[:300]}
                 for i in parsed if isinstance(i, dict) and i.get("title") and i.get("prompt")][:6]
        if clean:
            return {"ideas": clean, "source": provider_id}
    except Exception:
        pass
    return {"ideas": FALLBACK_IDEAS, "source": "local"}


# ---------- delete all device data ----------
@app.delete("/v1/data")
async def delete_all_data(device_id: str):
    if not device_id:
        raise HTTPException(status_code=400, detail="device_id required.")
    conn = db()
    deleted = {}
    for table in ("memory", "tasks", "appointments", "agents", "facts", "goals", "goal_entries"):
        cur = conn.execute(f"DELETE FROM {table} WHERE device_id=?", (device_id,))
        deleted[table] = cur.rowcount
    conn.commit(); conn.close()
    return {"ok": True, "deleted": deleted}
