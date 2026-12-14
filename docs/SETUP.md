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

If the provider is not configured, `POST /v1/chat` returns HTTP 503 rather than pretending to generate an AI answer. The health endpoint reports only whether the required settings exist; it never returns their values.

## Android / Web client
Pass the backend URL at build/run time, not as a secret:

```bash
flutter run --dart-define=HSM_API_BASE_URL=https://your-backend.example
flutter build apk --dart-define=HSM_API_BASE_URL=https://your-backend.example
flutter build web --dart-define=HSM_API_BASE_URL=https://your-backend.example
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
