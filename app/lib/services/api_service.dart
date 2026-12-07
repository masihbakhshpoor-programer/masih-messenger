import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/models.dart';
import 'session.dart';

/// Thin REST client for the FastAPI backend. One method per endpoint;
/// throws [ApiException] with the server's message on any non-2xx.
/// On a 401 it tries the refresh token once, then rethrows.
class ApiException implements Exception {
  final String message;
  const ApiException(this.message);
  @override
  String toString() => message;
}

/// Result of POST /upload (v0.5): the stored `media_url` plus the
/// ORIGINAL filename the server recorded (`original_filename`,
/// falling back to `filename`, then to the stored basename). The
/// original name is what the message carries as `file_name` and
/// what the download is saved under — an APK keeps its real name
/// (e.g. `MasihMessenger.apk`) so it can be installed.
class UploadResult {
  final String mediaUrl;
  final String originalFilename;
  const UploadResult({required this.mediaUrl, required this.originalFilename});
}

class ApiService {
  final Session session;
  ApiService(this.session);

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (session.accessToken.isNotEmpty)
          'Authorization': 'Bearer ${session.accessToken}',
      };

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('${session.baseUrl}$path').replace(queryParameters: query);

  /// Decode a JSON-object response, or throw [ApiException] on error.
  /// (List endpoints parse their own body — see listChats/listMessages.)
  Future<Map<String, dynamic>> _decode(http.Response res) async {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      String detail = 'خطا: ${res.statusCode}';
      try {
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        detail = (body['detail'] ?? detail).toString();
      } catch (_) {}
      throw ApiException(detail);
    }
    if (res.body.isEmpty) return {};
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  /// Public wrapper for the refresh flow: exchange the refresh
  /// token for a fresh pair. Used by the WebSocket service before
  /// each (re)connect, so a reconnect never presents an expired
  /// access token (the server closes those with 1008).
  Future<bool> refreshTokens() => _tryRefresh();

  Future<bool> _tryRefresh() async {
    try {
      final res = await http.post(
        _uri('/auth/refresh'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'refresh_token': session.refreshToken}),
      );
      if (res.statusCode != 200) return false;
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      await session.saveTokens(
        body['access_token'] as String,
        body['refresh_token'] as String,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<http.Response> _request(
    Future<http.Response> Function(Map<String, String> headers) call,
  ) async {
    var res = await call(_headers);
    if (res.statusCode == 401 && session.refreshToken.isNotEmpty) {
      if (await _tryRefresh()) res = await call(_headers);
    }
    return res;
  }

  Future<void> login(String username, String password) async {
    final res = await http.post(
      _uri('/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'username': username, 'password': password}),
    );
    final body = await _decode(res);
    await session.saveTokens(
      body['access_token'] as String,
      body['refresh_token'] as String,
    );
    session.username = username;
  }

  Future<AppUser> me() async {
    final res = await _request((h) => http.get(_uri('/auth/me'), headers: h));
    return AppUser.fromJson(await _decode(res));
  }

  Future<List<Chat>> listChats() async {
    final res = await _request((h) => http.get(_uri('/chats'), headers: h));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List<dynamic>;
      return list.map((e) => Chat.fromJson(e as Map<String, dynamic>)).toList();
    }
    await _decode(res); // throws with the server message
    return [];
  }

  Future<List<ChatMessage>> listMessages(int chatId, {int limit = 50}) async {
    final res = await _request(
      (h) => http.get(_uri('/chats/$chatId/messages', {'limit': '$limit'}), headers: h),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List<dynamic>;
      return list.map((e) => ChatMessage.fromJson(e as Map<String, dynamic>)).toList();
    }
    await _decode(res); // throws with the server message
    return [];
  }

  Future<ChatMessage> sendMessage(int chatId, String content,
      {int? replyToId, String messageType = 'text', String? mediaUrl, String? fileName}) async {
    final res = await _request(
      (h) => http.post(
        _uri('/chats/$chatId/messages'),
        headers: h,
        body: jsonEncode({
          'content': content,
          'message_type': messageType,
          if (mediaUrl != null) 'media_url': mediaUrl,
          if (fileName != null) 'file_name': fileName,
          if (replyToId != null) 'reply_to_id': replyToId,
        }),
      ),
    );
    return ChatMessage.fromJson(await _decode(res));
  }

  /// No client-side upload size limit: uploads stream as multipart
  /// and the server is the only gate — it refuses with a Persian
  /// error only when the VPS disk would drop below its free-space
  /// floor (~500 MB). That server error is surfaced to the user
  /// as-is via [_decode]. (The old 20 MB client check was removed
  /// 2026-12-07 at the user's request: no cap.)
  ///
  /// Auth-only headers (no JSON Content-Type — a multipart request
  /// sets its own Content-Type with the boundary).
  Map<String, String> get _authHeaders => {
        if (session.accessToken.isNotEmpty)
          'Authorization': 'Bearer ${session.accessToken}',
      };

  /// Upload a file (POST /upload, multipart, streaming) and return
  /// its `media_url` (e.g. `/uploads/<uuid>_<name>`) plus the
  /// original filename, to attach to a message. There is NO
  /// client-side size limit — the server is the only gate and its
  /// error (e.g. disk-full) is surfaced as-is. A 401 retries once
  /// after a token refresh, like [_request] does for JSON calls.
  Future<UploadResult> uploadFile(File file) async {
    Future<http.Response> send(Map<String, String> headers) async {
      final req = http.MultipartRequest('POST', _uri('/upload'));
      req.headers.addAll(headers);
      req.files.add(await http.MultipartFile.fromPath('file', file.path));
      return http.Response.fromStream(await req.send());
    }

    var res = await send(_authHeaders);
    if (res.statusCode == 401 && session.refreshToken.isNotEmpty) {
      if (await _tryRefresh()) res = await send(_authHeaders);
    }
    final body = await _decode(res);
    final mediaUrl = body['media_url'] as String;
    // Prefer the server's original name; older servers only echo
    // `filename`, and as a last resort strip the uuid prefix off
    // the stored name — never send an empty name downstream.
    final original = (body['original_filename'] as String?) ??
        (body['filename'] as String?) ??
        mediaUrl.split('/').last;
    return UploadResult(mediaUrl: mediaUrl, originalFilename: original);
  }

  /// v0.2 read receipts: mark every message in this chat that was
  /// NOT sent by the caller as read. Returns `up_to_message_id`
  /// (highest message id just marked, or null when nothing to mark).
  /// Idempotent — safe to call on every chat open.
  Future<int?> markRead(int chatId) async {
    final res = await _request(
      (h) => http.post(_uri('/chats/$chatId/read'), headers: h),
    );
    final body = await _decode(res);
    final upTo = body['up_to_message_id'];
    return upTo is int ? upTo : null;
  }

  Future<Chat> createPrivateChat(String username) async {
    final res = await _request(
      (h) => http.post(
        _uri('/chats'),
        headers: h,
        body: jsonEncode({'type': 'private', 'member_username': username}),
      ),
    );
    return Chat.fromJson(await _decode(res));
  }

  Future<Chat> createGroup(String title, List<String> members) async {
    final res = await _request(
      (h) => http.post(
        _uri('/chats'),
        headers: h,
        body: jsonEncode({'type': 'group', 'title': title, 'member_usernames': members}),
      ),
    );
    return Chat.fromJson(await _decode(res));
  }

  Future<List<AppUser>> searchUsers(String query) async {
    final res = await _request(
      (h) => http.get(_uri('/users/search', {'q': query}), headers: h),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List<dynamic>;
      return list.map((e) => AppUser.fromJson(e as Map<String, dynamic>)).toList();
    }
    await _decode(res);
    return [];
  }

  /// Admin users only — the new-chat flow for regular users opens a
  /// chat with the admin through this (no hardcoded username).
  Future<List<AppUser>> listAdmins() async {
    final res = await _request((h) => http.get(_uri('/users/admins'), headers: h));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List<dynamic>;
      return list.map((e) => AppUser.fromJson(e as Map<String, dynamic>)).toList();
    }
    await _decode(res);
    return [];
  }

  /// Create a user account. Server-side this is authorized by the
  /// logged-in admin's JWT — the admin key is never stored in the app.
  /// Only callable by an admin; the server returns 403 otherwise.
  Future<AppUser> registerUser({
    required String username,
    required String password,
    String displayName = '',
    bool isAdmin = false,
  }) async {
    final res = await _request(
      (h) => http.post(
        _uri('/auth/register'),
        headers: h,
        body: jsonEncode({
          'username': username,
          'password': password,
          'display_name': displayName.isEmpty ? username : displayName,
          'is_admin': isAdmin,
        }),
      ),
    );
    return AppUser.fromJson(await _decode(res));
  }
}
