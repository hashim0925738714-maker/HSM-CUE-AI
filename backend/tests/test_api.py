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


if __name__ == "__main__":
    unittest.main()
