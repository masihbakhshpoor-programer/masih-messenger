import Flutter
import UIKit

/// Screenshot / screen-record protection (Masih's rule, 2026-12-07):
/// only the admin (Masih) may capture.
///
/// Since v0.2 the Dart side ([CaptureGuard]) calls `setSecure(true)`
/// ONCE at login for a non-admin and keeps it for the WHOLE session
/// — the chat list with its message previews is protected too, not
/// just the chat page — and `setSecure(false)` on logout. While
/// protected, this class watches `UIScreen.captured`:
/// - when a capture starts it shows an opaque overlay over the window
///   and tells Dart (`onCaptureChanged(true)`) so the chat content is
///   hidden behind a cover in Flutter as well;
/// - when the capture ends it removes the overlay and tells Dart
///   (`onCaptureChanged(false)`).
///
/// iOS has no FLAG_SECURE equivalent, so this is detection + hiding,
/// not prevention at the compositor level. It cannot stop photographing
/// the screen with a second phone.
@main
@objc class AppDelegate: FlutterAppDelegate {
  private var captureChannel: FlutterMethodChannel?
  private var captureProtected = false
  private var captureOverlay: UIView?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    guard let controller = window?.rootViewController as? FlutterViewController else {
      return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }
    let channel = FlutterMethodChannel(
      name: "masih_messenger/capture",
      binaryMessenger: controller.binaryMessenger)
    captureChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result.success(nil); return }
      if call.method == "setSecure" {
        let args = call.arguments as? [String: Any]
        self.captureProtected = (args?["secure"] as? Bool) ?? false
        self.updateCaptureOverlay()
        result.success(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(capturedDidChange),
      name: UIScreen.capturedDidChangeNotification,
      object: nil)

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  @objc private func capturedDidChange() {
    updateCaptureOverlay()
  }

  private func updateCaptureOverlay() {
    let captured = UIScreen.main.isCaptured
    captureChannel?.invokeMethod("onCaptureChanged", arguments: captured)
    guard let window = window else { return }
    if captureProtected && captured {
      if captureOverlay == nil {
        let overlay = UIView(frame: window.bounds)
        overlay.backgroundColor = .black
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let label = UILabel()
        label.text = "🔒"
        label.font = .systemFont(ofSize: 64)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(label)
        NSLayoutConstraint.activate([
          label.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
          label.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
        ])
        captureOverlay = overlay
        window.addSubview(overlay)
      }
    } else {
      captureOverlay?.removeFromSuperview()
      captureOverlay = nil
    }
  }
}
