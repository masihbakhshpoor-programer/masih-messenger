# Masih Messenger

A private, self-hosted, Telegram-like messenger. One codebase for the
client, one small server you run yourself — no phone number, no third
party in the middle.

- **Client:** Flutter — Android, iOS and Web from a single codebase,
  Persian RTL UI with a Telegram-like look.
- **Server:** FastAPI + SQLite (PostgreSQL-ready) with WebSocket
  realtime messaging. Runs anywhere Python runs.

Login is username + password only. There is no open registration: the
admin creates every account.

## Features

- One-to-one chats and groups
- Text, photos, videos and files of any size (the only limit is your
  server's disk space)
- Typing indicators, online presence and read receipts ("seen")
- Replies with quoted messages
- Screenshot / screen-record protection: regular users cannot capture
  the chat; only the admin can
- Local notifications when a message arrives (no Firebase / FCM)
- Admin-managed accounts from inside the app — username, password,
  display name, optional admin flag
- Privacy by design: a regular user only ever sees their own chat
  with the admin. Users cannot find, see or message each other.

## Honest limits

- Messages are **not end-to-end encrypted** (yet). They are stored on
  your own server — put the server behind HTTPS before letting anyone
  else use it.
- Screenshot blocking stops in-app capture and recording; it cannot
  stop someone photographing the screen with a second phone.

## Self-hosting

### Backend

```bash
cd server
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt

# REQUIRED: set strong secrets (never use the dev defaults)
export SECRET_KEY="$(openssl rand -hex 32)"
export ADMIN_KEY="$(openssl rand -hex 16)"

uvicorn app.main:app --host 0.0.0.0 --port 8081
```

Create the admin account (replace `ADMIN_KEY`, username and password):

```bash
curl -X POST http://YOUR_SERVER:8081/auth/register \
  -H "X-Admin-Key: $ADMIN_KEY" -H "Content-Type: application/json" \
  -d '{"username": "admin", "password": "choose-a-strong-password",
       "display_name": "Admin", "is_admin": true}'
```

Health check: `GET http://YOUR_SERVER:8081/health`.

Optional: `DATABASE_URL` (defaults to SQLite, e.g.
`postgresql://user:pass@localhost/masih_messenger` for PostgreSQL).
Uploads are stored in `server/uploads/`.

### Client

```bash
cd app
flutter pub get
flutter run            # or: flutter build apk --release
```

On the login screen, enter your server address
(e.g. `http://YOUR_SERVER:8081`). On Android, use the server's LAN or
public address, not `127.0.0.1` — that is the phone itself. Use HTTPS
in production.

> **Notes for building from this checkout**
>
> - The Gradle wrapper jar (`android/gradle/wrapper/gradle-wrapper.jar`)
>   is not included in this repo. Before building the Android app,
>   restore it for Gradle 8.7 (download it from gradle.org or run
>   `gradle wrapper --gradle-version 8.7` in `app/android/`).
> - Custom launcher icons are not included; the app builds with
>   Flutter's default icon until you add your own.

## Tech stack

| Part | Stack |
| --- | --- |
| Client | Flutter 3.24, Dart, WebSocket + REST |
| Server | FastAPI, SQLAlchemy, SQLite / PostgreSQL |
| Auth | Argon2id password hashing, JWT access + refresh tokens |
| Realtime | WebSocket (presence, typing, messages, read receipts) |

## Project status

v0.1.0 — work in progress. The current build covers login, 1-1 chats,
groups, media/files, presence, typing, replies and read receipts.

Roadmap: channels, voice/video calls, end-to-end encrypted secret
chats, bots.

## License

MIT — see [LICENSE](LICENSE).
