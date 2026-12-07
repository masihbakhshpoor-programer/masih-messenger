"""Pydantic request/response schemas (API contract)."""
from datetime import datetime
from typing import Optional

from pydantic import BaseModel, Field


class RegisterRequest(BaseModel):
    username: str = Field(min_length=3, max_length=64, pattern=r"^[a-zA-Z0-9_.]+$")
    password: str = Field(min_length=8, max_length=128)
    display_name: str = Field(default="", max_length=128)
    # Admin-only endpoint: the admin may create an admin account
    # (Masih's account). Defaults to a regular user.
    is_admin: bool = False


class LoginRequest(BaseModel):
    username: str
    password: str


class RefreshRequest(BaseModel):
    refresh_token: str


class TokenResponse(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str = "bearer"


class UserOut(BaseModel):
    id: int
    username: str
    display_name: str
    # Server-side admin flag (User.is_admin, 0/1 in the DB). The client
    # gates screenshot/record protection on this — never on a hardcoded
    # username. Masih's account is created with is_admin=true.
    is_admin: bool = False
    created_at: Optional[datetime] = None

    model_config = {"from_attributes": True}


class ChatCreate(BaseModel):
    type: str = Field(pattern=r"^(private|group)$")
    title: Optional[str] = Field(default=None, max_length=128)
    # For a private chat: the other participant's username.
    member_username: Optional[str] = None
    # For a group: extra members besides the creator.
    member_usernames: list[str] = Field(default_factory=list)


class ChatOut(BaseModel):
    id: int
    type: str
    title: Optional[str] = None
    created_by_id: int
    created_at: Optional[datetime] = None
    member_usernames: list[str] = Field(default_factory=list)
    last_message: Optional[str] = None
    # Timestamp of the last message, for the chat-list clock (Telegram-style).
    last_message_at: Optional[datetime] = None

    model_config = {"from_attributes": True}


class MessageCreate(BaseModel):
    content: str = Field(default="", max_length=10000)
    # v0.3 media: 'video' added (was text|image|file). The client
    # sends content="" for caption-less images/videos and the
    # filename for files; only 'text' requires non-empty content.
    message_type: str = Field(default="text", pattern=r"^(text|image|video|file)$")
    media_url: Optional[str] = None
    # v0.5: original filename of the uploaded file (e.g.
    # "MasihMessenger-0.1.0-debug.apk"). Optional — when absent the
    # server derives it from media_url by stripping the uuid prefix.
    file_name: Optional[str] = Field(default=None, max_length=512)
    # Reply target (v2): id of a message in the SAME chat. The server
    # validates it (404 if missing / in another chat / not visible);
    # over WS an invalid id is ignored and the message is sent plain.
    reply_to_id: Optional[int] = None


class ReplyRef(BaseModel):
    """Quoted message (v2): the compact reply preview embedded in
    MessageOut. Content is truncated to 200 chars server-side."""

    id: int
    sender_username: str
    content: str
    message_type: str


class MessageOut(BaseModel):
    id: int
    chat_id: int
    sender_id: int
    sender_username: str = ""
    message_type: str
    content: str
    media_url: Optional[str] = None
    # v0.5: original filename of the attached file, or None for
    # text messages / media without a known name. The client saves
    # downloads under this name.
    file_name: Optional[str] = None
    created_at: Optional[datetime] = None
    # v2: quoted message, or None when this is not a reply (or the
    # target was deleted / is no longer visible).
    reply_to: Optional[ReplyRef] = None
    # v2: user ids (excluding the sender) that have read this message.
    read_by_user_ids: list[int] = Field(default_factory=list)

    model_config = {"from_attributes": True}
