# HSM CUE AI — Setup

## Current milestone
The repository has a project README and an initial Flutter UI plus a minimal FastAPI health/chat API.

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
flutter run -d chrome
```

For Android, connect an Android device with USB debugging enabled, then run:

```bash
flutter devices
flutter run
```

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
- OAuth tokens must not be placed in source code or committed to Git.
- Ask the user before sending, deleting, forwarding, or modifying email.
- Do not silently record calls or bypass Android call permissions.
- Require confirmation before external side effects.
- Keep provider API keys on the backend, never in Flutter client code.
