import json
import os
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient

from app.main import app


class FakeProviderResponse:
    def raise_for_status(self):
        return None

    def json(self):
        return {"choices": [{"message": {"content": "مرحباً من المزود التجريبي"}}]}


class FakeAsyncClient:
    def __init__(self, *args, **kwargs):
        self.request = None

    async def __aenter__(self):
        return self

    async def __aexit__(self, *args):
        return False

    async def post(self, url, headers, json):
        self.request = {"url": url, "headers": headers, "payload": json}
        return FakeProviderResponse()


class ApiTests(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(app)
        self.provider_config = {
            "demo": {
                "label": "مزود تجريبي",
                "base_url": "https://api.example.test/v1",
                "api_key": "TEST_SECRET_DO_NOT_EXPOSE",
                "model": "demo-model",
            }
        }

    def test_health_does_not_expose_secrets(self):
        with patch.dict(os.environ, {"HSM_AI_PROVIDERS": json.dumps(self.provider_config)}, clear=False):
            response = self.client.get("/health")
        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.json()["ai_configured"])
        self.assertNotIn("TEST_SECRET_DO_NOT_EXPOSE", response.text)

    def test_provider_list_hides_credentials_and_base_url(self):
        with patch.dict(os.environ, {"HSM_AI_PROVIDERS": json.dumps(self.provider_config)}, clear=False):
            response = self.client.get("/v1/providers")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["providers"][0]["id"], "demo")
        self.assertNotIn("api_key", response.text)
        self.assertNotIn("base_url", response.text)
        self.assertNotIn("TEST_SECRET_DO_NOT_EXPOSE", response.text)

    def test_chat_returns_mocked_provider_reply(self):
        with patch.dict(os.environ, {"HSM_AI_PROVIDERS": json.dumps(self.provider_config)}, clear=False):
            with patch("app.main.httpx.AsyncClient", FakeAsyncClient):
                response = self.client.post(
                    "/v1/chat",
                    json={"message": "السلام عليكم", "language": "ar", "provider_id": "demo"},
                )
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["reply"], "مرحباً من المزود التجريبي")
        self.assertEqual(response.json()["mode"], "live")
        self.assertEqual(response.json()["provider_id"], "demo")

    def test_chat_rejects_unknown_provider(self):
        with patch.dict(os.environ, {"HSM_AI_PROVIDERS": json.dumps(self.provider_config)}, clear=False):
            response = self.client.post(
                "/v1/chat",
                json={"message": "hello", "provider_id": "not-configured"},
            )
        self.assertEqual(response.status_code, 400)

    def test_chat_returns_503_when_no_provider_is_configured(self):
        with patch.dict(os.environ, {"HSM_AI_PROVIDERS": "{}"}, clear=False):
            with patch("app.main.PROVIDER_URL", ""), patch("app.main.PROVIDER_KEY", ""), patch("app.main.PROVIDER_MODEL", ""):
                response = self.client.post("/v1/chat", json={"message": "hello"})
        self.assertEqual(response.status_code, 503)

    def test_agents_tasks_appointments_flow(self):
        import app.main as m
        with patch.object(m, "DB_PATH", "/tmp/hsm_cue_test.db"):
            import os
            if os.path.exists("/tmp/hsm_cue_test.db"): os.remove("/tmp/hsm_cue_test.db")
            r=self.client.get("/v1/agents", params={"device_id":"dev1"})
            self.assertEqual(len(r.json()["builtin"]),3)
            r=self.client.post("/v1/agents", json={"device_id":"dev1","name":"وكيل المبيعات","instructions":"رد بالسوداني"})
            self.assertEqual(r.status_code,200)
            r=self.client.post("/v1/tasks", json={"device_id":"dev1","title":"اتصل بالزبون"})
            tid=r.json()["id"]
            r=self.client.patch(f"/v1/tasks/{tid}", params={"device_id":"dev1"}, json={"done":True})
            self.assertTrue(r.json()["ok"])
            r=self.client.post("/v1/appointments", json={"device_id":"dev1","title":"اجتماع","starts_at":"2026-12-30T10:00:00+02:00"})
            self.assertEqual(r.status_code,200)
            r=self.client.get("/v1/appointments", params={"device_id":"dev1"})
            self.assertEqual(len(r.json()["appointments"]),1)

    def test_clean_reply_sudanese(self):
        from app.main import clean_reply
        self.assertEqual(clean_reply("عايز إيه كده​"), "داير شنو كدا")

    def test_memory_goals_feed_ideas_flow(self):
        import app.main as m, os
        with patch.object(m, "DB_PATH", "/tmp/hsm_cue_test2.db"):
            if os.path.exists("/tmp/hsm_cue_test2.db"): os.remove("/tmp/hsm_cue_test2.db")
            r=self.client.post("/v1/chat", json={"message":"تذكر أن مشروعي اسمه HSM","device_id":"dev2"})
            self.assertEqual(r.json()["mode"],"memory")
            r=self.client.get("/v1/memory", params={"device_id":"dev2"})
            self.assertEqual(len(r.json()["facts"]),1)
            r=self.client.post("/v1/goals", json={"device_id":"dev2","title":"أول عميل","category":"عمل"})
            gid=r.json()["id"]
            r=self.client.post(f"/v1/goals/{gid}/entries", json={"device_id":"dev2","note":"نشرت الإعلان","progress":40})
            self.assertEqual(r.json()["progress"],40)
            self.assertEqual(len(r.json()["entries"]),1)
            r=self.client.get("/v1/feed", params={"device_id":"dev2"})
            self.assertTrue(any(c["icon"]=="goals" for c in r.json()["cards"]))
            with patch.dict(os.environ, {"HSM_AI_PROVIDERS":"{}"}, clear=False):
                with patch("app.main.PROVIDER_URL",""), patch("app.main.PROVIDER_KEY",""), patch("app.main.PROVIDER_MODEL",""):
                    r=self.client.get("/v1/ideas", params={"device_id":"dev2"})
            self.assertEqual(r.json()["source"],"local")
            self.assertEqual(len(r.json()["ideas"]),6)
            r=self.client.delete("/v1/data", params={"device_id":"dev2"})
            self.assertTrue(r.json()["ok"])
            r=self.client.get("/v1/goals", params={"device_id":"dev2"})
            self.assertEqual(r.json()["goals"],[])


if __name__ == "__main__":
    unittest.main()
