import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/models.dart';
import 'api_service.dart';
import 'session.dart';

/// Realtime channel to the backend (`/ws?token=...`).
/// Emits decoded JSON events: `message`, `typing`, `presence`,
/// `read`, `pong`, `auth_expired`.
/// Sending falls back to REST in the chat screen when the socket is
/// down, so a dropped connection never loses a message.
///
/// Realtime fixes (v0.2, issue 6 — messages arrived with delay):
/// - Heartbeat: a `{"type":"ping"}` every 20 s; the server replies
///   `pong`. No pong for > 35 s means the socket died silently
///   (NAT/firewall) — the client forces a reconnect instead of
///   waiting for the next send to notice.
/// - Auth-aware reconnect: access tokens live 30 min. BEFORE every
///   (re)connect attempt the client refreshes the token when it is
///   expired or about to expire, so a reconnect never presents a
///   dead token (the server closes those with 1008, and retrying
///   with the same token would fail forever). If the refresh token
///   is dead too, reconnecting stops and an `auth_expired` event is
///   emitted — no infinite loop on a dead token.
/// - Backoff: 1 s, then 3 s, then 5 s, capped at 10 s (not a flat
///   3 s), reset on a successful connect.
/// - Catch-up: [connected] fires on every successful (re)connect;
///   HomeShell reloads the chat list and ChatScreen refetches the
///   open chat, so messages sent while the socket was down appear
///   without leaving and reopening the chat.
class WsService {
  final Session session;
  final ApiService? api;
  WebSocketChannel? _channel;
  final _events = StreamController<Map<String, dynamic>>.broadcast();
  final _connected = StreamController<void>.broadcast();
  bool _closed = false;
  bool _connecting = false;

  /// True when the refresh token is dead too — reconnecting would
  /// never succeed, so it is stopped (see `connect`).
  bool _authDead = false;

  int _reconnectAttempts = 0;
  Timer? _heartbeatTimer;
  DateTime _lastPingAt = DateTime.now();
  DateTime _lastPongAt = DateTime.now();

  WsService(this.session, {this.api});

  Stream<Map<String, dynamic>> get events => _events.stream;

  /// Fires on every successful (re)connect (socket handshake done).
  /// Listeners refetch what they show (catch-up).
  Stream<void> get connected => _connected.stream;

  bool get isConnected => _channel != null && !_closed;

  /// True when the last successful connect's credentials are dead
  /// (both tokens expired). The user must log in again.
  bool get authDead => _authDead;

  Future<void> connect() async {
    if (_closed || _connecting || _channel != null || _authDead) return;
    _connecting = true;
    try {
      // Refresh BEFORE connecting when the token is expired or
      // about to expire — never present a dead token to the server.
      if (session.accessTokenExpiringSoon()) {
        final refreshed = await api?.refreshTokens() ?? false;
        if (!refreshed && session.accessTokenExpiringSoon()) {
          // Refresh token dead too: stop retrying, tell the UI.
          _authDead = true;
          _events.add({'type': 'auth_expired'});
          return;
        }
      }
      _authDead = false;
      final wsBase = session.baseUrl.replaceFirst(RegExp(r'^http'), 'ws');
      final uri = Uri.parse('$wsBase/ws?token=${session.accessToken}');
      _channel = WebSocketChannel.connect(uri);
      _lastPingAt = DateTime.now();
      _lastPongAt = DateTime.now();
      _channel!.ready.then((_) {
        if (_channel == null || _closed) return;
        _reconnectAttempts = 0;
        _connected.add(null);
        _startHeartbeat();
      }, onError: (_) {
        _channel = null;
        _stopHeartbeat();
        if (!_closed) _scheduleReconnect();
      });
      _channel!.stream.listen(
        (raw) {
          try {
            final data = jsonDecode(raw as String) as Map<String, dynamic>;
            if (data['type'] == 'pong') {
              _lastPongAt = DateTime.now();
            }
            _events.add(data);
          } catch (_) {}
        },
        onDone: () {
          _channel = null;
          _stopHeartbeat();
          if (!_closed) _scheduleReconnect();
        },
        onError: (_) {
          _channel = null;
          _stopHeartbeat();
          if (!_closed) _scheduleReconnect();
        },
      );
    } finally {
      _connecting = false;
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    // Checked every 5 s: ping every 20 s, force a reconnect when no
    // pong arrived for > 35 s (ping interval + 10 s grace + slack).
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      final ch = _channel;
      if (ch == null || _closed) return;
      final now = DateTime.now();
      if (now.difference(_lastPongAt).inSeconds > 35) {
        _forceReconnect();
        return;
      }
      if (now.difference(_lastPingAt).inSeconds >= 20) {
        _lastPingAt = now;
        try {
          ch.sink.add(jsonEncode({'type': 'ping'}));
        } catch (_) {}
      }
    });
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  /// The socket looks open but is dead (no pong): drop it and
  /// reconnect with backoff.
  void _forceReconnect() {
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    _stopHeartbeat();
    if (!_closed) _scheduleReconnect();
  }

  /// Backoff 1 s → 3 s → 5 s → 10 s (capped), reset on connect.
  void _scheduleReconnect() {
    if (_closed || _authDead) return;
    _reconnectAttempts++;
    final delaySeconds = _reconnectAttempts <= 1
        ? 1
        : _reconnectAttempts == 2
            ? 3
            : _reconnectAttempts == 3
                ? 5
                : 10;
    Future.delayed(Duration(seconds: delaySeconds), () {
      if (!_closed && !_authDead && _channel == null) connect();
    });
  }

  void sendMessage(int chatId, String content,
      {int? replyToId, String messageType = 'text', String? mediaUrl, String? fileName}) {
    _channel?.sink.add(jsonEncode({
      'type': 'message',
      'chat_id': chatId,
      'content': content,
      'message_type': messageType,
      if (mediaUrl != null) 'media_url': mediaUrl,
      if (fileName != null) 'file_name': fileName,
      if (replyToId != null) 'reply_to_id': replyToId,
    }));
  }

  void sendTyping(int chatId) {
    _channel?.sink.add(jsonEncode({'type': 'typing', 'chat_id': chatId}));
  }

  void dispose() {
    // Close only the socket, NOT the event streams: the same
    // WsService instance is reused after a logout + login, and a
    // closed StreamController can never emit again.
    _closed = true;
    _stopHeartbeat();
    _channel?.sink.close();
    _channel = null;
  }
}

/// Helper: pull a [ChatMessage] out of a `{"type":"message",...}` event.
ChatMessage? messageFromEvent(Map<String, dynamic> event) {
  if (event['type'] != 'message') return null;
  final raw = event['message'];
  if (raw is! Map<String, dynamic>) return null;
  return ChatMessage.fromJson(raw);
}
