# HSM CUE AI — Setup

## Current milestone
The Flutter client can send chat messages to the FastAPI backend. The backend supports an OpenAI-compatible Chat Completions endpoint configured entirely through server environment variables. No provider key belongs in Flutter or Git.

## Requirements
- Flutter SDK (stable)
- Dart SDK included with Flutter
- Python 3.11+
- Git

## Run the Flutter app
From the repository root:

```bash
cd mobile
flutter pub get
flutter run -d chrome --dart-define=HSM_API_BASE_URL=http://127.0.0.1:8000
```

For a physical Android phone, use the backend computer's reachable LAN address during local testing, or an HTTPS backend URL. Do not use 127.0.0.1 on the phone unless the backend is running on the phone itself.

## Run the backend
From the repository root:

```bash
python -m venv .venv
# Windows: .venv\\Scripts\\activate
# Linux/macOS: source .venv/bin/activate
pip install -r backend/requirements.txt
uvicorn app.main:app --app-dir backend --reload
```

Health check: http://127.0.0.1:8000/health

## Configure an AI provider
The backend expects an OpenAI-compatible Chat Completions API. Set these environment variables on the backend host only:

- `HSM_AI_BASE_URL`: HTTPS API base URL, without the trailing slash (the backend appends `/chat/completions`).
- `HSM_AI_API_KEY`: secret provider key.
- `HSM_AI_MODEL`: model identifier accepted by that provider.
- `HSM_CORS_ORIGINS`: comma-separated exact web origins allowed to call the API. Keep empty for same-origin/mobile-only deployments; add the exact deployed web origin when needed.

Example for a local shell (use your provider's actual values; never commit them):

```bash
export HSM_AI_BASE_URL="https://provider.example/v1"
export HSM_AI_API_KEY="YOUR_SECRET_KEY"
export HSM_AI_MODEL="YOUR_MODEL_ID"
export HSM_CORS_ORIGINS="https://your-web-app.example"
```

For multiple OpenAI-compatible providers, you can instead set `HSM_AI_PROVIDERS` to a JSON object on the backend host. Each entry has a server-only base URL, API key, model, and optional display label:

```bash
export HSM_AI_PROVIDERS='{"provider_a":{"label":"Provider A","base_url":"https://api.provider-a.example/v1","api_key":"SECRET_A","model":"model-a"},"provider_b":{"label":"Provider B","base_url":"https://api.provider-b.example/v1","api_key":"SECRET_B","model":"model-b"}}'
```

Use actual HTTPS endpoints and secrets from providers you have accounts with. Never commit this value to Git or put it in the mobile app. When this setting contains valid entries, it takes precedence over the single-provider variables above.

- `GET /v1/providers` returns only configured provider IDs, display labels, and model names; it never returns API keys or base URLs.
- `POST /v1/chat` accepts an optional `provider_id` to select one configured provider. If omitted, the backend selects the first configured provider.
- This supports OpenAI-compatible APIs only. Services without a compatible API still open from the app's external AI directory and are not magically integrated.

If the provider is not configured, `POST /v1/chat` returns HTTP 503 rather than pretending to generate an AI answer. The health endpoint reports only whether the required settings exist; it never returns their values.

## Android / Web client
Pass the backend URL at build/run time, not as a secret:

```bash
flutter run --dart-define=HSM_API_BASE_URL=https://your-backend.example
flutter build apk --dart-define=HSM_API_BASE_URL=https://your-backend.example
flutter build web --dart-define=HSM_API_BASE_URL=https://your-backend.example
```

## Deploy the backend on Render (prepared, not deployed)

The repository includes a root-level `render.yaml` Blueprint for the FastAPI backend:

- Service: `hsm-cue-ai-api`
- Runtime: Python, with `backend` as the root directory
- Build: `pip install -r requirements.txt`
- Start: `uvicorn app.main:app --host 0.0.0.0 --port $PORT`
- Health check: `/health`
- Compute: Free plan, Frankfurt region
- Automatic deploys: disabled until explicitly enabled

To deploy manually:
1. Open the Render Blueprint flow: https://dashboard.render.com/blueprint/new?repo=https://github.com/hashim0925738714-maker/HSM-CUE-AI
2. Review the proposed service and any charges before applying. The Blueprint does not create a database.
3. Apply the Blueprint only when ready. This creates and deploys the backend service.
4. After the service is live, test `https://YOUR-SERVICE.onrender.com/health` and `/v1/providers`.
5. Add an exact web-app origin to `HSM_CORS_ORIGINS` only when the web frontend has a known public URL.
6. Add `HSM_AI_PROVIDERS` in the Render service Environment settings only after choosing an OpenAI-compatible provider. Keep the JSON and API keys out of GitHub and the mobile app.

The Blueprint file is deployment configuration only; it does not create a Render service or deploy anything by itself. No Render resources have been created by this repository change.

After Render provides the backend URL, rebuild the mobile client with:
```bash
cd mobile
flutter build apk --dart-define=HSM_API_BASE_URL=https://YOUR-SERVICE.onrender.com
flutter build web --dart-define=HSM_API_BASE_URL=https://YOUR-SERVICE.onrender.com
```

## Firebase connection (later step)
Create or select a Firebase project, then run:

```bash
dart pub global activate flutterfire_cli
cd mobile
flutter pub add firebase_core firebase_auth cloud_firestore
flutterfire configure
```

Select Android and Web when prompted. The generated `lib/firebase_options.dart` is project-specific. Do not invent or commit private service-account credentials.

Official guide: https://firebase.google.com/docs/flutter/setup

## Security rules for integrations
- OAuth tokens and provider API keys must not be placed in source code or committed to Git.
- Ask the user before sending, deleting, forwarding, or modifying email.
- Do not silently record calls or bypass Android call permissions.
- Require confirmation before external side effects.
- The chat API does not itself execute Phone, Wallet, Computer, Mail, or agent actions.
