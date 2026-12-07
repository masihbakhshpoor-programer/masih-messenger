import 'package:flutter/services.dart';

/// Install-from-unknown-sources gate for APK downloads (v0.5).
///
/// Android blocks installing an APK opened by an app that is not
/// allowed to install unknown apps. The native side
/// (`MainActivity`, channel `masih_messenger/install`) wraps
/// `PackageManager.canRequestPackageInstalls()` and opens the exact
/// per-app Settings page
/// (`Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` for this package)
/// so the user can allow it. On Android < 26 there is no per-app
/// gate, so the native side reports `true`.
class InstallService {
  static const _channel = MethodChannel('masih_messenger/install');

  /// True when this app may install APKs (or the OS has no gate).
  /// False on any platform error — the chat then shows the
  /// settings prompt instead of opening a file Android would
  /// refuse.
  Future<bool> canRequestInstalls() async {
    try {
      final allowed = await _channel.invokeMethod<bool>('canRequestInstalls');
      return allowed ?? false;
    } on PlatformException {
      return false;
    }
  }

  /// Open the per-app «نصب برنامه‌های ناشناس» Settings page.
  Future<void> openUnknownSourcesSettings() async {
    try {
      await _channel.invokeMethod<void>('openUnknownSourcesSettings');
    } on PlatformException {
      // Nothing to do — the user is already in the chat and can
      // open Settings by hand; opening the file is retried from
      // the tile.
    }
  }
}
