"""WebSocket connection registry + broadcast helpers.

One entry per user id -> set of live sockets (a user may be connected
from Android, iOS and Web at the same time). Broadcasting is done by
looking up the chat's member ids and pushing to each member's sockets.
Presence (online/offline) is derived from this registry and broadcast
as {"type": "presence", "user_id": ..., "online": bool}.
"""
import json

from fastapi import WebSocket


class ConnectionManager:
    def __init__(self) -> None:
        self._by_user: dict[int, set[WebSocket]] = {}

    async def connect(self, user_id: int, ws: WebSocket) -> None:
        await ws.accept()
        self._by_user.setdefault(user_id, set()).add(ws)

    def disconnect(self, user_id: int, ws: WebSocket) -> None:
        sockets = self._by_user.get(user_id)
        if sockets:
            sockets.discard(ws)
            if not sockets:
                del self._by_user[user_id]

    def is_online(self, user_id: int) -> bool:
        return user_id in self._by_user

    async def send_to_user(self, user_id: int, payload: dict) -> None:
        text = json.dumps(payload, default=str)
        for ws in list(self._by_user.get(user_id, set())):
            try:
                await ws.send_text(text)
            except Exception:
                pass

    async def broadcast_to_users(self, user_ids: list[int], payload: dict) -> None:
        for uid in user_ids:
            await self.send_to_user(uid, payload)


manager = ConnectionManager()
