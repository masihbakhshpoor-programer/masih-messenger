"""Auth primitives: Argon2id hashing, JWT, login rate limiting.

Security notes (see ARCHITECTURE.md):
- Passwords are hashed with Argon2id (argon2-cffi defaults, which are
  the OWASP-recommended parameters for Argon2id). Plaintext passwords
  are never stored or logged.
- JWTs are signed with SECRET_KEY (HS256). Access tokens are short
  lived (30 min default); refresh tokens last 7 days and carry
  ``type: "refresh"`` so they cannot be used as access tokens.
- Login is rate-limited in memory: 5 failed attempts per
  username+IP in 5 minutes -> 429. This is a v0.1 guard; in prod it
  should move to Redis so it survives restarts / multiple workers.
"""
import os
import time
from collections import defaultdict, deque
from datetime import datetime, timedelta, timezone

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import VerifyMismatchError

SECRET_KEY = os.environ.get("SECRET_KEY", "dev-only-change-me-before-any-real-use")
ALGORITHM = "HS256"
ACCESS_TOKEN_MINUTES = int(os.environ.get("ACCESS_TOKEN_MINUTES", "30"))
REFRESH_TOKEN_DAYS = int(os.environ.get("REFRESH_TOKEN_DAYS", "7"))

_ph = PasswordHasher()  # Argon2id with OWASP defaults


def hash_password(password: str) -> str:
    return _ph.hash(password)


def verify_password(password: str, password_hash: str) -> bool:
    try:
        return _ph.verify(password_hash, password)
    except VerifyMismatchError:
        return False
    except Exception:
        return False


def _make_token(user_id: int, username: str, token_type: str, expires: timedelta) -> str:
    now = datetime.now(timezone.utc)
    payload = {
        "sub": str(user_id),
        "username": username,
        "type": token_type,
        "iat": now,
        "exp": now + expires,
    }
    return jwt.encode(payload, SECRET_KEY, algorithm=ALGORITHM)


def create_access_token(user_id: int, username: str) -> str:
    return _make_token(user_id, username, "access", timedelta(minutes=ACCESS_TOKEN_MINUTES))


def create_refresh_token(user_id: int, username: str) -> str:
    return _make_token(user_id, username, "refresh", timedelta(days=REFRESH_TOKEN_DAYS))


def decode_token(token: str, expected_type: str = "access") -> dict:
    payload = jwt.decode(token, SECRET_KEY, algorithms=[ALGORITHM])
    if payload.get("type") != expected_type:
        raise jwt.InvalidTokenError(f"expected {expected_type} token")
    return payload


# --- login rate limiting (in-memory, v0.1) ---
_MAX_FAILS = 5
_WINDOW_SECONDS = 300
_failed: dict[str, deque] = defaultdict(deque)


def _key(username: str, ip: str) -> str:
    return f"{ip}:{username.lower()}"


def record_failed_login(username: str, ip: str) -> None:
    now = time.time()
    q = _failed[_key(username, ip)]
    q.append(now)
    while q and now - q[0] > _WINDOW_SECONDS:
        q.popleft()


def is_login_blocked(username: str, ip: str) -> bool:
    now = time.time()
    q = _failed[_key(username, ip)]
    while q and now - q[0] > _WINDOW_SECONDS:
        q.popleft()
    return len(q) >= _MAX_FAILS


def clear_failed_logins(username: str, ip: str) -> None:
    _failed.pop(_key(username, ip), None)
