import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Persisted login session: server address + JWT pair + own username.
/// Tokens live in SharedPreferences in v0.1; moving them to
/// flutter_secure_storage is a Phase-1 hardening item (see
/// ARCHITECTURE.md) — on Android that means EncryptedSharedPreferences,
/// on iOS the Keychain, on Web it stays a best-effort store.
class Session {
  static const _kBaseUrl = 'base_url';
  static const _kAccess = 'access_token';
  static const _kRefresh = 'refresh_token';
  static const _kUsername = 'username';
  static const _kUserId = 'user_id';
  static const _kIsAdmin = 'is_admin';

  String baseUrl = '';
  String accessToken = '';
  String refreshToken = '';
  String username = '';

  /// Own user id from `/auth/me` (needed to tell our own reads apart
  /// from the other side's; null for sessions saved before v0.2).
  int? userId;

  /// Server-side admin flag from `/auth/me` (Masih's account).
  /// Only the admin may screenshot/record the chat page.
  bool isAdmin = false;

  bool get isLoggedIn => accessToken.isNotEmpty && baseUrl.isNotEmpty;

  /// Expiry (`exp` claim) of the access token, decoded from the JWT
  /// payload locally — no signature check, expiry only. Null when
  /// the token is missing or unparseable.
  DateTime? get accessTokenExpiry {
    try {
      final parts = accessToken.split('.');
      if (parts.length != 3) return null;
      var payload = parts[1].replaceAll('-', '+').replaceAll('_', '/');
      while (payload.length % 4 != 0) {
        payload += '=';
      }
      final json = jsonDecode(utf8.decode(base64.decode(payload)))
          as Map<String, dynamic>;
      final exp = json['exp'];
      if (exp is! int) return null;
      return DateTime.fromMillisecondsSinceEpoch(exp * 1000);
    } catch (_) {
      return null;
    }
  }

  /// True when the access token is expired or expires within
  /// [margin] (default 2 min — refresh BEFORE it dies, so a
  /// reconnect never presents a dead token to the server). An
  /// unparseable token counts as expiring, so the caller refreshes
  /// instead of gambling on it.
  bool accessTokenExpiringSoon({Duration margin = const Duration(minutes: 2)}) {
    final exp = accessTokenExpiry;
    if (exp == null) return true;
    return DateTime.now().add(margin).isAfter(exp);
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    baseUrl = prefs.getString(_kBaseUrl) ?? '';
    accessToken = prefs.getString(_kAccess) ?? '';
    refreshToken = prefs.getString(_kRefresh) ?? '';
    username = prefs.getString(_kUsername) ?? '';
    userId = prefs.getInt(_kUserId);
    isAdmin = prefs.getBool(_kIsAdmin) ?? false;
  }

  Future<void> saveLogin({
    required String baseUrl,
    required String accessToken,
    required String refreshToken,
    required String username,
    int? userId,
    bool isAdmin = false,
  }) async {
    this.baseUrl = baseUrl;
    this.accessToken = accessToken;
    this.refreshToken = refreshToken;
    this.username = username;
    this.userId = userId;
    this.isAdmin = isAdmin;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kBaseUrl, baseUrl);
    await prefs.setString(_kAccess, accessToken);
    await prefs.setString(_kRefresh, refreshToken);
    await prefs.setString(_kUsername, username);
    if (userId != null) {
      await prefs.setInt(_kUserId, userId);
    }
    await prefs.setBool(_kIsAdmin, isAdmin);
  }

  Future<void> saveTokens(String accessToken, String refreshToken) async {
    this.accessToken = accessToken;
    this.refreshToken = refreshToken;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAccess, accessToken);
    await prefs.setString(_kRefresh, refreshToken);
  }

  Future<void> clear() async {
    baseUrl = '';
    accessToken = '';
    refreshToken = '';
    username = '';
    userId = null;
    isAdmin = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kBaseUrl);
    await prefs.remove(_kAccess);
    await prefs.remove(_kRefresh);
    await prefs.remove(_kUsername);
    await prefs.remove(_kUserId);
    await prefs.remove(_kIsAdmin);
  }
}
