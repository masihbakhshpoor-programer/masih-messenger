"""Masih Messenger — FastAPI backend (v0.1 MVP).
Endpoints:
  GET  /health
  POST /auth/register   (admin-only: header X-Admin-Key, no open self-registration)
  POST /auth/login      (username + password, rate-limited)
  POST /auth/refresh    (refresh token -> new access token)
  GET  /auth/me         (current user)
  GET  /users/search?q= (find users to start a chat)
  POST /chats           (create private or group chat)
  GET  /chats           (my chats, with last message)
  GET  /chats/{id}/messages
  POST /chats/{id}/messages
  POST /chats/{id}/read     (v2: mark all others' messages as read)
  POST /chats/{id}/members   (add a member to a group)
  POST /upload          (image/file, NO size cap — disk-floor safety only, v0.4)
  GET  /uploads/{name}  (serve an uploaded file)
  WS   /ws?token=<access_token>  (realtime messages, typing, presence, read receipts)

Run locally:  uvicorn app.main:app --reload --host 127.0.0.1 --port 8000
Docs (dev only): http://127.0.0.1:8000/docs
"""
import os
import re
import shutil
import uuid
from pathlib import Path

import anyio
import jwt
from fastapi import (
    Depends,
    FastAPI,
    File,
    Header,
    HTTPException,
    Query,
    Request,
    UploadFile,
    WebSocket,
    WebSocketDisconnect,
)
from fastapi.responses import FileResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import desc, text
from sqlalchemy.orm import Session

from .database import Base, SessionLocal, engine, get_db
from .models import Chat, ChatMember, Message, MessageRead, User
from .schemas import (
    ChatCreate,
    ChatOut,
    LoginRequest,
    MessageCreate,
    MessageOut,
    RefreshRequest,
    RegisterRequest,
    ReplyRef,
    TokenResponse,
    UserOut,
)
from .security import (
    clear_failed_logins,
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    is_login_blocked,
    record_failed_login,
    verify_password,
)
from .ws_manager import manager

ADMIN_KEY = os.environ.get("ADMIN_KEY", "dev-admin-key-change-me")
UPLOAD_DIR = Path(__file__).resolve().parent.parent / "uploads"
UPLOAD_DIR.mkdir(exist_ok=True)
# v0.4 (2026-12-07): NO per-file upload cap — Masih's order. The only
# bound is the VPS disk itself (20 GB). Uploads stream in 1 MB chunks
# so a large file never sits whole in RAM on the 1 GB box. The only
# refusal is the disk-floor safety below: an upload is refused (507,
# Persian message) if it would push free disk below ~500 MB — checked
# up front from Content-Length when present, and again per chunk
# while writing (a lying Content-Length cannot bypass the floor).
# No new per-file cap was invented (no 100 MB, no 500 MB).
DISK_FREE_FLOOR_BYTES = 500 * 1024 * 1024
_UPLOAD_CHUNK_BYTES = 1024 * 1024
_DISK_FULL_MSG = "فضای خالی دیسک سرور کافی نیست؛ آپلود فایل ممکن نیست"
_SAFE_FILENAME = re.compile(r"[^A-Za-z0-9_.\-]+")

app = FastAPI(title="Masih Messenger", version="0.5.0")
_bearer = HTTPBearer(auto_error=False)

# Create tables on startup (SQLite dev / first Postgres run). Alembic
# migrations are a Phase-1 hardening item; see ARCHITECTURE.md.
Base.metadata.create_all(bind=engine)


def _run_v2_migration() -> None:
    """Additive v2 migration (2026-12-07): reply + read receipts.

    Runs on every startup, before serving, and is idempotent:
      * ``messages.reply_to_id`` — added only if the column is missing
        (PRAGMA table_info on SQLite, ADD COLUMN IF NOT EXISTS
        elsewhere), so a DB that already has messages keeps them.
      * ``message_reads`` table + unique index — CREATE IF NOT EXISTS
        (create_all above already creates it on a fresh DB).
    Nothing is dropped, renamed or wiped; the admin account and all
    existing rows survive. scripts/migrate_v2.py does the same thing
    for manual / offline use.
    """
    with engine.begin() as conn:
        if engine.dialect.name == "sqlite":
            cols = [r[1] for r in conn.execute(text("PRAGMA table_info(messages)"))]
            if "reply_to_id" not in cols:
                conn.execute(
                    text("ALTER TABLE messages ADD COLUMN reply_to_id INTEGER REFERENCES messages(id)")
                )
        else:
            conn.execute(
                text("ALTER TABLE messages ADD COLUMN IF NOT EXISTS reply_to_id INTEGER REFERENCES messages(id)")
            )
        conn.execute(
            text(
                """CREATE TABLE IF NOT EXISTS message_reads (
                       id INTEGER NOT NULL PRIMARY KEY,
                       message_id INTEGER NOT NULL REFERENCES messages(id),
                       user_id INTEGER NOT NULL REFERENCES users(id),
                       read_at DATETIME NOT NULL)"""
            )
        )
        conn.execute(
            text("CREATE UNIQUE INDEX IF NOT EXISTS uq_message_read ON message_reads (message_id, user_id)")
        )


_run_v2_migration()


def _run_v5_migration() -> None:
    """Additive v0.5 migration (2026-12-07): original filenames for
    file messages (APK send fix).

    Runs on every startup, before serving, and is idempotent:
    ``messages.file_name`` is added only if the column is missing
    (PRAGMA table_info on SQLite, ADD COLUMN IF NOT EXISTS
    elsewhere). Nothing is dropped, renamed or wiped; existing
    rows keep working — their file_name is derived from media_url
    at read time (see _file_name_for_message). scripts/migrate_v5.py
    does the same thing for manual / offline use.
    """
    with engine.begin() as conn:
        if engine.dialect.name == "sqlite":
            cols = [r[1] for r in conn.execute(text("PRAGMA table_info(messages)"))]
            if "file_name" not in cols:
                conn.execute(text("ALTER TABLE messages ADD COLUMN file_name VARCHAR(512)"))
        else:
            conn.execute(text("ALTER TABLE messages ADD COLUMN IF NOT EXISTS file_name VARCHAR(512)"))


_run_v5_migration()


@app.get("/health")
def health():
    return {"status": "ok", "service": "masih-messenger", "version": "0.5.0"}


def _current_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(_bearer),
    db: Session = Depends(get_db),
) -> User:
    if credentials is None:
        raise HTTPException(status_code=401, detail="Missing access token")
    try:
        payload = decode_token(credentials.credentials, expected_type="access")
    except jwt.InvalidTokenError:
        raise HTTPException(status_code=401, detail="Invalid or expired token")
    user = db.query(User).filter(User.id == int(payload["sub"])).first()
    if user is None:
        raise HTTPException(status_code=401, detail="User not found")
    return user


def _is_member(db: Session, chat_id: int, user_id: int) -> bool:
    return (
        db.query(ChatMember)
        .filter(ChatMember.chat_id == chat_id, ChatMember.user_id == user_id)
        .first()
        is not None
    )


def _member_user_ids(db: Session, chat_id: int) -> list[int]:
    return [
        row.user_id
        for row in db.query(ChatMember.user_id)
        .filter(ChatMember.chat_id == chat_id)
        .all()
    ]


def _chat_partner_ids(db: Session, user_id: int) -> set[int]:
    """Ids of users who share at least one chat with ``user_id``.

    Privacy boundary (2026-12-07, Masih's order — users must never
    know about each other): presence is only ever sent to these ids.
    For a regular user that is just the admin; for the admin it is
    every user he has a chat with. A stranger sharing no chat with
    you never learns you exist, came online, or went offline.
    """
    chat_ids = [
        r.chat_id
        for r in db.query(ChatMember.chat_id)
        .filter(ChatMember.user_id == user_id)
        .all()
    ]
    if not chat_ids:
        return set()
    return {
        r.user_id
        for r in db.query(ChatMember.user_id)
        .filter(ChatMember.chat_id.in_(chat_ids))
        .all()
    } - {user_id}


_UUID_PREFIX = re.compile(r"^[0-9a-f]{12}_")

# v0.5 (2026-12-07): explicit Content-Type by extension for served
# uploads. Starlette's guess already got .apk right, but the mapping
# is now a contract (the app relies on it) instead of a mimetypes
# accident; anything unlisted is application/octet-stream.
_CONTENT_TYPE_BY_EXT = {
    ".apk": "application/vnd.android.package-archive",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
    ".mp4": "video/mp4",
    ".pdf": "application/pdf",
    ".zip": "application/zip",
}


def _strip_uuid_prefix(stored_name: str) -> str:
    """Stored names are ``<12 hex>_original`` — strip the prefix so
    the receiver sees the original filename."""
    return _UUID_PREFIX.sub("", stored_name, count=1)


def _derive_file_name(media_url: str | None) -> str | None:
    """Original filename from a stored media_url (or None)."""
    if not media_url:
        return None
    return _strip_uuid_prefix(media_url.rsplit("/", 1)[-1])


def _file_name_for_message(msg: Message) -> str | None:
    """The filename a download of this message's file must carry:
    the stored file_name when present, else derived from media_url.
    Text messages (no media) have none."""
    if getattr(msg, "file_name", None):
        return msg.file_name
    return _derive_file_name(msg.media_url)


def _content_disposition(file_name: str) -> str:
    """``attachment`` with the original filename. Non-ASCII names get
    the RFC 5987 ``filename*=UTF-8''`` form as well, so a Persian
    filename survives the download instead of being mangled."""
    ascii_name = file_name.encode("ascii", "ignore").decode("ascii")
    ascii_name = ascii_name.replace("\\", "_").replace('"', "_") or "file"
    disp = f'attachment; filename="{ascii_name}"'
    if ascii_name != file_name:
        from urllib.parse import quote

        disp += f"; filename*=UTF-8''{quote(file_name)}"
    return disp


def _message_out(db: Session, msg: Message) -> MessageOut:
    sender = db.query(User).filter(User.id == msg.sender_id).first()
    # v2 reply preview: look up the quoted message. If it was deleted
    # (or is in another chat, which the write paths prevent) the reply
    # is simply absent — never an error, never a leak.
    reply = None
    if msg.reply_to_id:
        target = db.query(Message).filter(Message.id == msg.reply_to_id).first()
        if target is not None and target.chat_id == msg.chat_id:
            t_sender = db.query(User).filter(User.id == target.sender_id).first()
            reply = ReplyRef(
                id=target.id,
                sender_username=t_sender.username if t_sender else "",
                content=target.content[:200],
                message_type=target.message_type,
            )
    # v2 read receipts: ids of readers other than the sender.
    read_by = [
        r.user_id
        for r in db.query(MessageRead.user_id)
        .filter(MessageRead.message_id == msg.id, MessageRead.user_id != msg.sender_id)
        .all()
    ]
    return MessageOut(
        id=msg.id,
        chat_id=msg.chat_id,
        sender_id=msg.sender_id,
        sender_username=sender.username if sender else "",
        message_type=msg.message_type,
        content=msg.content,
        media_url=msg.media_url,
        file_name=_file_name_for_message(msg),
        created_at=msg.created_at,
        reply_to=reply,
        read_by_user_ids=read_by,
    )


async def _broadcast_message(db: Session, msg: Message) -> None:
    payload = {"type": "message", "message": _message_out(db, msg).model_dump(mode="json")}
    await manager.broadcast_to_users(_member_user_ids(db, msg.chat_id), payload)


# ---------------------------------------------------------------- auth
@app.post("/auth/register", response_model=UserOut, status_code=201)
def register(
    body: RegisterRequest,
    request: Request,
    x_admin_key: str | None = Header(default=None, alias="X-Admin-Key"),
    db: Session = Depends(get_db),
):
    """Admin-only account creation (same model as ConfigHunter v1.7:
    no open self-registration; Masih creates each account).

    Authorized by EITHER the ``X-Admin-Key`` header (curl / scripts)
    OR a valid access token belonging to an admin user — the second
    path is what the in-app admin screen uses, so the admin key is
    never stored in the app. In prod the key must be a long random
    secret, never the dev default.
    """
    authorized = x_admin_key is not None and x_admin_key == ADMIN_KEY
    if not authorized:
        auth = request.headers.get("Authorization", "")
        if auth.startswith("Bearer "):
            try:
                payload = decode_token(auth[7:], expected_type="access")
                caller = db.query(User).filter(User.id == int(payload["sub"])).first()
                authorized = caller is not None and caller.is_admin == 1
            except Exception:
                authorized = False
    if not authorized:
        raise HTTPException(status_code=403, detail="Admin key required")
    username = body.username.lower()
    if db.query(User).filter(User.username == username).first():
        raise HTTPException(status_code=400, detail="Username already taken")
    user = User(
        username=username,
        display_name=body.display_name or username,
        password_hash=hash_password(body.password),
        is_admin=1 if body.is_admin else 0,
    )
    db.add(user)
    db.commit()
    db.refresh(user)
    return user


@app.post("/auth/login", response_model=TokenResponse)
def login(body: LoginRequest, request: Request, db: Session = Depends(get_db)):
    ip = request.client.host if request.client else "unknown"
    if is_login_blocked(body.username, ip):
        raise HTTPException(status_code=429, detail="Too many failed logins, try again later")
    user = db.query(User).filter(User.username == body.username.lower()).first()
    if user is None or not verify_password(body.password, user.password_hash):
        record_failed_login(body.username, ip)
        raise HTTPException(status_code=401, detail="Invalid username or password")
    clear_failed_logins(body.username, ip)
    return TokenResponse(
        access_token=create_access_token(user.id, user.username),
        refresh_token=create_refresh_token(user.id, user.username),
    )


@app.post("/auth/refresh", response_model=TokenResponse)
def refresh(body: RefreshRequest, db: Session = Depends(get_db)):
    try:
        payload = decode_token(body.refresh_token, expected_type="refresh")
    except jwt.InvalidTokenError:
        raise HTTPException(status_code=401, detail="Invalid or expired refresh token")
    user = db.query(User).filter(User.id == int(payload["sub"])).first()
    if user is None:
        raise HTTPException(status_code=401, detail="User not found")
    return TokenResponse(
        access_token=create_access_token(user.id, user.username),
        refresh_token=create_refresh_token(user.id, user.username),
    )


@app.get("/auth/me", response_model=UserOut)
def me(user: User = Depends(_current_user)):
    return user


@app.get("/users/admins", response_model=list[UserOut])
def list_admins(user: User = Depends(_current_user), db: Session = Depends(get_db)):
    """Admin users only — the app's new-chat flow for regular users
    opens a chat with the admin through this, without ever knowing
    (or hardcoding) the admin's username."""
    return db.query(User).filter(User.is_admin == 1).all()


@app.get("/users/search", response_model=list[UserOut])
def search_users(
    q: str = Query(min_length=1, max_length=64),
    user: User = Depends(_current_user),
    db: Session = Depends(get_db),
):
    # Privacy rule (2026-12-07, Masih's order): each regular user sees
    # ONLY their own chat with Masih (the admin). Regular users must
    # not be able to find other users at all — search returns only
    # admin users for them, regardless of the query. Admins keep full
    # search (needed for user management).
    query = db.query(User).filter(User.username.ilike(f"%{q.lower()}%"))
    if not user.is_admin:
        query = query.filter(User.is_admin == 1)
    rows = query.limit(20).all()
    return [u for u in rows if u.id != user.id]


# ---------------------------------------------------------------- chats
@app.post("/chats", response_model=ChatOut, status_code=201)
def create_chat(body: ChatCreate, user: User = Depends(_current_user), db: Session = Depends(get_db)):
    if body.type == "private":
        if not body.member_username:
            raise HTTPException(status_code=400, detail="member_username is required for a private chat")
        other = db.query(User).filter(User.username == body.member_username.lower()).first()
        if other is None:
            raise HTTPException(status_code=404, detail="User not found")
        if other.id == user.id:
            raise HTTPException(status_code=400, detail="Cannot start a private chat with yourself")
        # Privacy (2026-12-07): a regular user may only start a
        # private chat with an admin — never with another regular
        # user. The response is 404 whether the target exists or
        # not, so a regular user's username cannot be probed (a
        # 403-for-existing / 404-for-missing split would be an
        # oracle). Admins keep the old behaviour (404 only when
        # the target really does not exist).
        if not user.is_admin and other.is_admin != 1:
            raise HTTPException(status_code=404, detail="User not found")
        # Reuse an existing 1-1 chat if there is one.
        for member_row in db.query(ChatMember).filter(ChatMember.user_id == user.id).all():
            chat = db.query(Chat).filter(Chat.id == member_row.chat_id, Chat.type == "private").first()
            if chat and _is_member(db, chat.id, other.id):
                return _chat_out(db, chat)
        chat = Chat(type="private", title=None, created_by_id=user.id)
        db.add(chat)
        db.flush()
        db.add_all([
            ChatMember(chat_id=chat.id, user_id=user.id, role="owner"),
            ChatMember(chat_id=chat.id, user_id=other.id, role="member"),
        ])
    else:
        # Privacy rule (2026-12-07): regular users may not create
        # groups — only the admin can.
        if not user.is_admin:
            raise HTTPException(status_code=403, detail="Only the admin can create groups")
        if not body.title:
            raise HTTPException(status_code=400, detail="title is required for a group")
        chat = Chat(type="group", title=body.title, created_by_id=user.id)
        db.add(chat)
        db.flush()
        db.add(ChatMember(chat_id=chat.id, user_id=user.id, role="owner"))
        for name in body.member_usernames:
            member = db.query(User).filter(User.username == name.lower()).first()
            if member is not None and member.id != user.id:
                db.add(ChatMember(chat_id=chat.id, user_id=member.id, role="member"))
    db.commit()
    db.refresh(chat)
    return _chat_out(db, chat)


def _chat_out(db: Session, chat: Chat) -> ChatOut:
    members = db.query(User).join(ChatMember, ChatMember.user_id == User.id).filter(
        ChatMember.chat_id == chat.id
    ).all()
    last = (
        db.query(Message)
        .filter(Message.chat_id == chat.id)
        .order_by(desc(Message.id))
        .first()
    )
    # v0.3 media: a caption-less image/video/file would leave the
    # chat list with a blank subtitle (content is ""), so show a
    # short label instead — the app shows the same labels for live
    # WS messages (ChatMessage.previewText).
    last_message = last.content if last else None
    if last is not None and not (last.content or "").strip() and last.message_type != "text":
        last_message = {"image": "📷 عکس", "video": "🎥 ویدیو", "file": "📎 فایل"}.get(last.message_type)
    return ChatOut(
        id=chat.id,
        type=chat.type,
        title=chat.title,
        created_by_id=chat.created_by_id,
        created_at=chat.created_at,
        member_usernames=[u.username for u in members],
        last_message=last_message,
        last_message_at=last.created_at if last else None,
    )


@app.get("/chats", response_model=list[ChatOut])
def list_chats(user: User = Depends(_current_user), db: Session = Depends(get_db)):
    chat_ids = [r.chat_id for r in db.query(ChatMember.chat_id).filter(ChatMember.user_id == user.id).all()]
    chats = db.query(Chat).filter(Chat.id.in_(chat_ids)).order_by(desc(Chat.id)).all() if chat_ids else []
    return [_chat_out(db, c) for c in chats]


@app.get("/chats/{chat_id}/messages", response_model=list[MessageOut])
def list_messages(
    chat_id: int,
    limit: int = Query(default=50, ge=1, le=200),
    before_id: int | None = None,
    user: User = Depends(_current_user),
    db: Session = Depends(get_db),
):
    if not _is_member(db, chat_id, user.id):
        raise HTTPException(status_code=403, detail="Not a member of this chat")
    q = db.query(Message).filter(Message.chat_id == chat_id)
    if before_id is not None:
        q = q.filter(Message.id < before_id)
    rows = q.order_by(desc(Message.id)).limit(limit).all()
    return [_message_out(db, m) for m in reversed(rows)]


@app.post("/chats/{chat_id}/messages", response_model=MessageOut, status_code=201)
async def send_message(
    chat_id: int,
    body: MessageCreate,
    user: User = Depends(_current_user),
    db: Session = Depends(get_db),
):
    if not _is_member(db, chat_id, user.id):
        raise HTTPException(status_code=403, detail="Not a member of this chat")
    if body.message_type == "text" and not body.content.strip():
        raise HTTPException(status_code=400, detail="Empty message")
    # v2 reply validation: the target must exist AND be in this chat.
    # Both failures are the same 404 as a missing message, so a
    # caller cannot probe other chats' message ids (no oracle).
    reply_to_id = None
    if body.reply_to_id is not None:
        target = db.query(Message).filter(Message.id == body.reply_to_id).first()
        if target is None or target.chat_id != chat_id:
            raise HTTPException(status_code=404, detail="Message not found")
        reply_to_id = body.reply_to_id
    msg = Message(
        chat_id=chat_id,
        sender_id=user.id,
        message_type=body.message_type,
        content=body.content,
        media_url=body.media_url,
        # v0.5: keep the original filename; when the client did not
        # send one, derive it from the stored media_url (uuid prefix
        # stripped) so the receiver still gets the real name.
        file_name=body.file_name or _derive_file_name(body.media_url),
        reply_to_id=reply_to_id,
    )
    db.add(msg)
    db.commit()
    db.refresh(msg)
    await _broadcast_message(db, msg)
    return _message_out(db, msg)


@app.post("/chats/{chat_id}/read")
async def mark_read(
    chat_id: int,
    user: User = Depends(_current_user),
    db: Session = Depends(get_db),
):
    """v2 read receipts: mark every message in this chat that was NOT
    sent by the caller as read by the caller, and broadcast a
    {"type": "read", ...} event to the chat's members only.

    Non-member (or nonexistent chat) -> uniform 403, as the other
    message routes do. Idempotent: re-marking inserts nothing new
    (ON CONFLICT DO NOTHING on the (message_id, user_id) unique
    constraint). up_to_message_id is the highest message id just
    marked, or null when there was nothing to mark.
    """
    if not _is_member(db, chat_id, user.id):
        raise HTTPException(status_code=403, detail="Not a member of this chat")
    ids = [
        r[0]
        for r in db.query(Message.id)
        .filter(Message.chat_id == chat_id, Message.sender_id != user.id)
        .order_by(Message.id)
        .all()
    ]
    up_to = ids[-1] if ids else None
    if ids:
        # Insert-or-ignore on the (message_id, user_id) unique
        # constraint — dialect-specific insert (generic insert()
        # has no on_conflict_do_nothing).
        if engine.dialect.name == "sqlite":
            from sqlalchemy.dialects.sqlite import insert as dialect_insert
        else:
            from sqlalchemy.dialects.postgresql import insert as dialect_insert
        db.execute(
            dialect_insert(MessageRead)
            .values([{"message_id": mid, "user_id": user.id} for mid in ids])
            .on_conflict_do_nothing()
        )
        db.commit()
    await manager.broadcast_to_users(
        _member_user_ids(db, chat_id),
        {"type": "read", "chat_id": chat_id, "user_id": user.id, "up_to_message_id": up_to},
    )
    return {"chat_id": chat_id, "up_to_message_id": up_to}


@app.post("/chats/{chat_id}/members", status_code=201)
def add_member(
    chat_id: int,
    body: dict,
    user: User = Depends(_current_user),
    db: Session = Depends(get_db),
):
    chat = db.query(Chat).filter(Chat.id == chat_id).first()
    # No existence oracle: a caller who is not a member (including
    # when the chat does not exist at all) gets the same 404, so
    # sequential chat ids cannot be probed for existence.
    if chat is None or not _is_member(db, chat_id, user.id):
        raise HTTPException(status_code=404, detail="Chat not found")
    if chat.type != "group":
        raise HTTPException(status_code=400, detail="Members can only be added to groups")
    # Privacy rule (2026-12-07): regular users may not add members —
    # only the admin can.
    if not user.is_admin:
        raise HTTPException(status_code=403, detail="Only the admin can add members")
    new_user = db.query(User).filter(User.username == str(body.get("username", "")).lower()).first()
    if new_user is None:
        raise HTTPException(status_code=404, detail="User not found")
    if _is_member(db, chat_id, new_user.id):
        return {"detail": "Already a member"}
    db.add(ChatMember(chat_id=chat_id, user_id=new_user.id, role="member"))
    db.commit()
    return {"detail": "Added", "username": new_user.username}


# ---------------------------------------------------------------- media
@app.post("/upload")
async def upload(request: Request, file: UploadFile = File(...), user: User = Depends(_current_user)):
    # v0.4: no size cap. Stream to disk in 1 MB chunks (never hold the
    # whole file in RAM). Disk-floor safety: refuse only if free disk
    # would drop below ~500 MB. Content-Length is the whole multipart
    # body, an upper bound on the file size — good enough for the
    # up-front check; the per-chunk check below is the real guard.
    raw_len = request.headers.get("content-length")
    if raw_len is not None:
        try:
            total = int(raw_len)
        except ValueError:
            total = None
        if total is not None and shutil.disk_usage(UPLOAD_DIR).free - total < DISK_FREE_FLOOR_BYTES:
            raise HTTPException(status_code=507, detail=_DISK_FULL_MSG)
    safe = _SAFE_FILENAME.sub("_", file.filename or "file")
    name = f"{uuid.uuid4().hex[:12]}_{safe}"
    path = UPLOAD_DIR / name
    written = 0
    try:
        with open(path, "wb") as f:
            while True:
                chunk = await file.read(_UPLOAD_CHUNK_BYTES)
                if not chunk:
                    break
                if shutil.disk_usage(UPLOAD_DIR).free - len(chunk) < DISK_FREE_FLOOR_BYTES:
                    raise HTTPException(status_code=507, detail=_DISK_FULL_MSG)
                f.write(chunk)
                written += len(chunk)
    except Exception:
        # A refused / interrupted upload must not leave a partial file.
        try:
            path.unlink(missing_ok=True)
        except OSError:
            pass
        raise
    return {"media_url": f"/uploads/{name}", "filename": name,
            "original_filename": safe, "size": written}


@app.get("/uploads/{name}")
def serve_upload(name: str, user: User = Depends(_current_user), db: Session = Depends(get_db)):
    path = UPLOAD_DIR / _SAFE_FILENAME.sub("_", name)
    if not path.is_file():
        raise HTTPException(status_code=404, detail="File not found")
    # Privacy: an upload is only fetchable by members of a chat that
    # has a message referencing it (or by the admin). A bare
    # /uploads/<name> URL must not let any authenticated user pull
    # another chat's media — the 404 is identical to "no such file"
    # so existence cannot be probed either.
    if not user.is_admin:
        media_url = f"/uploads/{_SAFE_FILENAME.sub('_', name)}"
        chat_ids = [
            r.chat_id
            for r in db.query(Message.chat_id)
            .filter(Message.media_url == media_url)
            .distinct()
            .all()
        ]
        allowed = bool(chat_ids) and (
            db.query(ChatMember)
            .filter(ChatMember.chat_id.in_(chat_ids), ChatMember.user_id == user.id)
            .first()
            is not None
        )
        if not allowed:
            raise HTTPException(status_code=404, detail="File not found")
    # v0.5: the download must carry the ORIGINAL filename (e.g.
    # MasihMessenger-0.1.0-debug.apk) so the receiver can install /
    # open it — previously there was no Content-Disposition at all
    # and the file saved under the uuid-prefixed stored name. The
    # name comes from the referencing message's file_name when
    # known, else the stored name minus the uuid prefix, else the
    # stored name itself. Content-Type is explicit by extension.
    media_url = f"/uploads/{_SAFE_FILENAME.sub('_', name)}"
    ref = (
        db.query(Message)
        .filter(Message.media_url == media_url)
        .order_by(Message.id)
        .first()
    )
    file_name = None
    if ref is not None:
        file_name = _file_name_for_message(ref)
    if not file_name:
        file_name = _strip_uuid_prefix(_SAFE_FILENAME.sub("_", name))
    ext = Path(file_name).suffix.lower()
    media_type = _CONTENT_TYPE_BY_EXT.get(ext, "application/octet-stream")
    return FileResponse(
        path,
        media_type=media_type,
        headers={"Content-Disposition": _content_disposition(file_name)},
    )


# ---------------------------------------------------------------- websocket
@app.websocket("/ws")
async def websocket_endpoint(ws: WebSocket, token: str = Query(...)):
    try:
        payload = decode_token(token, expected_type="access")
        user_id = int(payload["sub"])
    except Exception:
        await ws.close(code=1008)
        return
    await manager.connect(user_id, ws)
    db = SessionLocal()
    try:
        # PRIVACY LEAK FIX (2026-12-07): presence used to be broadcast
        # GLOBALLY to every online user, so anyone online learned
        # every other user's id and online/offline transitions. Now
        # it goes ONLY to users who share at least one chat with
        # this user. A newly connected user receives NO presence
        # dump about others — they learn a partner is online only
        # when that partner (re)connects afterwards.
        await manager.broadcast_to_users(
            sorted(_chat_partner_ids(db, user_id)),
            {"type": "presence", "user_id": user_id, "online": True},
        )
        while True:
            data = await ws.receive_json()
            kind = data.get("type")
            if kind == "ping":
                await ws.send_json({"type": "pong"})
            elif kind == "typing":
                chat_id = int(data.get("chat_id", 0))
                # A non-member must not be able to inject a typing
                # event (and thereby their user id) into a chat.
                if not _is_member(db, chat_id, user_id):
                    continue
                await manager.broadcast_to_users(
                    [u for u in _member_user_ids(db, chat_id) if u != user_id],
                    {"type": "typing", "chat_id": chat_id, "user_id": user_id},
                )
            elif kind == "message":
                chat_id = int(data.get("chat_id", 0))
                content = str(data.get("content", ""))
                # v0.3 media over WS: same types as REST (schemas.py).
                # A media message without its media_url is dropped,
                # not stored as a broken bubble; text still needs
                # non-empty content (an empty caption is fine for
                # media). Unknown types fall back to text; a media_url
                # outside /uploads/ is never trusted from the client.
                raw_type = str(data.get("message_type", "text"))
                message_type = raw_type if raw_type in ("text", "image", "video", "file") else "text"
                media_url = data.get("media_url")
                media_url = media_url if isinstance(media_url, str) and media_url.startswith("/uploads/") else None
                if not _is_member(db, chat_id, user_id):
                    continue
                if message_type == "text" and not content.strip():
                    continue
                if message_type != "text" and not media_url:
                    continue
                # v2 reply over WS: same validation as REST, but an
                # invalid reply_to_id must NOT drop the message or
                # crash — the message is sent plain instead.
                reply_to_id = None
                raw_reply = data.get("reply_to_id")
                if raw_reply is not None:
                    try:
                        rid = int(raw_reply)
                    except (TypeError, ValueError):
                        rid = None
                    if rid is not None:
                        target = db.query(Message).filter(Message.id == rid).first()
                        if target is not None and target.chat_id == chat_id:
                            reply_to_id = rid
                msg = Message(chat_id=chat_id, sender_id=user_id, message_type=message_type,
                              content=content, media_url=media_url,
                              # v0.5: original filename, same rule as
                              # REST — client-supplied, else derived
                              # from the stored media_url.
                              file_name=(data.get("file_name") if isinstance(data.get("file_name"), str) else None)
                              or _derive_file_name(media_url),
                              reply_to_id=reply_to_id)
                db.add(msg)
                db.commit()
                db.refresh(msg)
                await _broadcast_message(db, msg)
    except WebSocketDisconnect:
        pass
    finally:
        # Recompute partners before closing the session, and only
        # announce offline if this was the user's last live socket
        # (they may be connected from Android + Web at once).
        try:
            partners = _chat_partner_ids(db, user_id)
        except Exception:
            partners = set()
        manager.disconnect(user_id, ws)
        db.close()
        if not manager.is_online(user_id):
            # Shielded: the offline announcement is cleanup that
            # must complete even if this task is being cancelled
            # (e.g. the connection is torn down mid-disconnect) —
            # otherwise partners would never learn the user left.
            with anyio.CancelScope(shield=True):
                await manager.broadcast_to_users(
                    sorted(partners),
                    {"type": "presence", "user_id": user_id, "online": False},
                )
