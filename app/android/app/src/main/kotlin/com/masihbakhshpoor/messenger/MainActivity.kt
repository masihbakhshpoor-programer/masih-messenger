package com.masihbakhshpoor.messenger

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Screenshot / screen-record protection (Masih's rule, 2026-12-07):
 * only the admin (Masih) may capture. Since v0.2 the Dart side
 * ([CaptureGuard]) calls `setSecure(true)` ONCE at login for a
 * non-admin and keeps it for the whole session — the chat list with
 * its message previews is protected too, not just the chat page —
 * and `setSecure(false)` on logout. The admin never gets the flag,
 * so only he can capture.
 *
 * FLAG_SECURE is a window flag, so while it is set it protects the
 * whole window. The OS blocks screenshots and screen recordings
 * (capture comes out black) and the app shows black in Recents. It
 * cannot stop photographing the screen with a second phone.
 *
 * Also hosts the `masih_messenger/foreground` channel: `start` /
 * `stop` the foreground service that keeps the WebSocket alive while
 * the app is backgrounded (local notifications only — no FCM).
 *
 * And the `masih_messenger/install` channel (v0.5 APK files):
 * `canRequestInstalls` reports whether this app may install unknown
 * apps (`PackageManager.canRequestPackageInstalls()`, Android 8+;
 * below that there is no per-app gate, so it reports true), and
 * `openUnknownSourcesSettings` opens the exact per-app
 * «نصب برنامه‌های ناشناس» Settings page
 * (`Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` for this package).
 * The Dart side checks before opening a downloaded `.apk` — without
 * this, Android refuses the install even though the file opened.
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "masih_messenger/capture"
        private const val FOREGROUND_CHANNEL = "masih_messenger/foreground"
        private const val INSTALL_CHANNEL = "masih_messenger/install"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "setSecure") {
                    val secure = call.argument<Boolean>("secure") ?: false
                    runOnUiThread {
                        if (secure) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FOREGROUND_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val intent = Intent(this, ForegroundService::class.java)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(null)
                    }
                    "stop" -> {
                        stopService(Intent(this, ForegroundService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, INSTALL_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canRequestInstalls" -> {
                        // Below Android 8 (API 26) there is no
                        // per-app unknown-sources gate.
                        val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(allowed)
                    }
                    "openUnknownSourcesSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            )
                            startActivity(intent)
                        } else {
                            // No per-app page exists pre-O: fall back
                            // to the general Settings screen.
                            startActivity(Intent(Settings.ACTION_SETTINGS))
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
