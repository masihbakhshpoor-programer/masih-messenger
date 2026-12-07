"""SQLAlchemy models: User, Chat, ChatMember, Message.

Data model (see ARCHITECTURE.md):
- User: username + Argon2id password hash. No phone number, ever.
- Chat: type 'private' or 'group'. 'channel' is Phase 2 (same table,
  add a type value then; no migration pain for the MVP).
- ChatMember: membership + role (member/admin/owner).
- Message: text / image / file. Media is stored as a file on disk in
  v0.1 (server/uploads/) and referenced by URL; the message row only
  stores the URL. E2EE secret chats are Phase 2 and are NOT in this
  model yet — v0.1 messages are encrypted in transit (TLS in prod)
  and at rest only by disk/OS protections, and that limitation is
  stated honestly in ARCHITECTURE.md.
"""
from datetime import datetime, timezone

from sqlalchemy import (
    Column,
    DateTime,
    ForeignKey,
    Integer,
    String,
    Text,
    UniqueConstraint,
)

from .database import Base


def _utcnow():
    return datetime.now(timezone.utc)


class User(Base):
    __tablename__ = "users"

    id = Column(Integer, primary_key=True, index=True)
    username = Column(String(64), unique=True, index=True, nullable=False)
    display_name = Column(String(128), nullable=False, default="")
    # Argon2id hash string (includes salt + parameters). Never a plaintext password.
    password_hash = Column(String(256), nullable=False)
    is_admin = Column(Integer, nullable=False, default=0)  # 0/1, kept int for SQLite compat
    created_at = Column(DateTime(timezone=True), nullable=False, default=_utcnow)
    last_seen_at = Column(DateTime(timezone=True), nullable=True)


class Chat(Base):
    __tablename__ = "chats"

    id = Column(Integer, primary_key=True, index=True)
    # 'private' | 'group'  (Phase 2 adds 'channel')
    type = Column(String(16), nullable=False, default="private")
    title = Column(String(128), nullable=True)
    created_by_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    created_at = Column(DateTime(timezone=True), nullable=False, default=_utcnow)


class ChatMember(Base):
    __tablename__ = "chat_members"
    __table_args__ = (UniqueConstraint("chat_id", "user_id", name="uq_chat_member"),)

    id = Column(Integer, primary_key=True, index=True)
    chat_id = Column(Integer, ForeignKey("chats.id"), nullable=False, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    role = Column(String(16), nullable=False, default="member")  # member | admin | owner
    joined_at = Column(DateTime(timezone=True), nullable=False, default=_utcnow)


class Message(Base):
    __tablename__ = "messages"

    id = Column(Integer, primary_key=True, index=True)
    chat_id = Column(Integer, ForeignKey("chats.id"), nullable=False, index=True)
    sender_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    # 'text' | 'image' | 'file'
    message_type = Column(String(16), nullable=False, default="text")
    content = Column(Text, nullable=False, default="")
    # For image/file messages: /uploads/<filename>
    media_url = Column(String(512), nullable=True)
    # Original filename of the uploaded file (v0.5): the name the
    # sender's file had (e.g. "MasihMessenger-0.1.0-debug.apk"), so
    # the receiver's download keeps it instead of the uuid-prefixed
    # stored name. Nullable; older rows derive it from media_url.
    file_name = Column(String(512), nullable=True)
    created_at = Column(DateTime(timezone=True), nullable=False, default=_utcnow)
    edited_at = Column(DateTime(timezone=True), nullable=True)
    # Reply-to: the message this one quotes (nullable; a reply to a
    # deleted message leaves a dangling id — _message_out treats a
    # missing target as reply_to=None). Added 2026-12-07 (v2).
    reply_to_id = Column(Integer, ForeignKey("messages.id"), nullable=True)


class MessageRead(Base):
    """Read receipt: one row per (message, reader).

    Inserted by POST /chats/{id}/read for every message in the chat
    not sent by the caller. The UniqueConstraint makes the endpoint
    idempotent (insert-or-ignore). Added 2026-12-07 (v2).
    """

    __tablename__ = "message_reads"
    __table_args__ = (
        UniqueConstraint("message_id", "user_id", name="uq_message_read"),
    )

    id = Column(Integer, primary_key=True, index=True)
    message_id = Column(Integer, ForeignKey("messages.id"), nullable=False, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    read_at = Column(DateTime(timezone=True), nullable=False, default=_utcnow)
