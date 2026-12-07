import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Screenshot / screen-record protection for the WHOLE logged-in
/// session, gated on the server-side admin flag — ONLY the admin
/// (Masih) may capture.
///
/// v0.2 fix (2026-12-07): protection used to be applied per chat
/// page only, so the chat LIST — with its message previews — was
/// unprotected for non-admins. Now there is exactly ONE place that
/// controls it: [CaptureGuard]. It is applied once when a
/// non-admin logs in (or a saved non-admin session is restored),
/// stays on for every screen until logout, and is cleared on logout.
/// The admin NEVER gets it — his own screenshots work by design.
///
/// How each platform enforces it (see ARCHITECTURE.md for the honest
/// limits):
/// - Android: the native side sets `FLAG_SECURE` on the activity window
///   for the whole session. That blocks screenshots and screen
///   recording at the OS level (capture comes out black, and the page
///   is black in Recents). Cleared on logout.
/// - iOS: the native side watches `UIScreen.captured` and tells Dart via
///   `onCaptureChanged`; Dart hides ALL content behind a cover overlay
///   while a capture is in progress, and the native side also shows an
///   opaque overlay window. (Applies app-wide now, not only the chat
///   page — the native flag is set at login.)
/// - Web: no native hook exists — the app only hides its content when
///   the browser window loses focus / the tab is hidden (best effort).
///   Web capture cannot be fully blocked; that is documented honestly.
///
/// This stops in-app screenshots and recordings. It cannot stop someone
/// photographing the screen with a second phone.
class CaptureProtection {
  static const _channel = MethodChannel('masih_messenger/capture');

  /// True while the OS reports a screen capture / recording in progress
  /// (iOS path; Android blocks the capture outright via FLAG_SECURE).
  final ValueNotifier<bool> captured = ValueNotifier<bool>(false);

  CaptureProtection() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onCaptureChanged') {
        captured.value = call.arguments == true;
      }
    });
  }

  /// Tell the native side to protect (or unprotect) the current window.
  /// On Web there is no native side — the call is a no-op there.
  Future<void> setProtected(bool protect) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('setSecure', {'secure': protect});
    } on MissingPluginException {
      // No native implementation (e.g. desktop/web test builds).
    } on PlatformException {
      // Protection unavailable on this device; the Dart-side overlay
      // (iOS capture detection / web focus hiding) is the fallback.
    }
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
    captured.dispose();
  }
}

/// The single owner of screenshot/record protection for the app.
///
/// Call [apply] once per logged-in session (HomeShell does this in
/// `initState`, for both fresh logins and restored sessions) and
/// [clear] on logout (HomeShell `dispose` + the logout path in
/// `main.dart`). Nothing else in the app touches
/// [CaptureProtection] directly — that is what guarantees the chat
/// list, the drawer, the admin screen and every other screen are
/// protected, not just the chat page.
class CaptureGuard {
  CaptureGuard._();
  static final CaptureGuard instance = CaptureGuard._();

  final CaptureProtection _protection = CaptureProtection();
  bool _applied = false;

  /// True while the OS reports a screen capture / recording in
  /// progress (iOS path; Android blocks the capture outright via
  /// FLAG_SECURE). HomeShell listens to this and covers the whole
  /// app while it is true.
  ValueNotifier<bool> get captured => _protection.captured;

  /// Whether protection is currently applied for this session.
  bool get isApplied => _applied;

  /// Apply protection for a non-admin session; a no-op for the
  /// admin (Masih is exempt by his own rule) and when already
  /// applied. Safe to call on every HomeShell mount.
  Future<void> apply({required bool isAdmin}) async {
    if (isAdmin) {
      await clear();
      return;
    }
    if (_applied) return;
    _applied = true;
    await _protection.setProtected(true);
  }

  /// Clear protection (logout). A no-op when nothing is applied.
  /// Never disposed: the guard lives for the app's lifetime so a
  /// logout + login cycle can re-apply it.
  Future<void> clear() async {
    if (!_applied) return;
    _applied = false;
    await _protection.setProtected(false);
  }
}
