# HSM CUE AI

Personal AI assistant for Android and Web.

## Project status

Initial scaffold phase. This repository is independent from Cue and other HSM projects.

## Goals

- Arabic and English interface
- Personal assistant chat and voice interface
- Gmail integration with explicit user authorization
- Tasks, reminders, and calendar-ready architecture
- Android call intents and call history where platform permissions allow
- Automation with approval gates for external actions
- Privacy-first memory and settings

## Planned architecture

- `mobile/`: Flutter application for Android and Web
- `backend/`: Python FastAPI service
- `docs/`: setup, security, and integration guides

## Important limitations

- Gmail access requires the user to configure Google OAuth credentials and grant consent.
- Android call handling is limited by Android roles, permissions, device policies, and carrier behavior. The app will not silently record or answer calls.
- A zero-cost deployment is best-effort: free tiers have quotas and may change.
- No secrets, API keys, OAuth client secrets, or service-account files belong in Git.

## Local setup

See `docs/SETUP.md` as it is added. Do not deploy production services until security review and explicit approval.
