import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Local notifications — NO Firebase / FCM (no Firebase project
/// exists for this app, and FCM was explicitly declined by the user
/// 2026-12-07 — "فعلاً همین‌جوری بمونه" — so no Firebase code or
/// dependencies are added; revisit only if he asks again).
///
/// How it works (see BUILD.md):
/// - On Android, HomeShell starts a small native foreground service
///   ([startForegroundService]) at login. That keeps the app process
///   — and the WebSocket inside it — alive while the app is
///   backgrounded, so incoming messages still arrive.
/// - Every incoming WS message for a chat that is NOT currently open
///   posts a local notification (sender name + preview) through
///   `flutter_local_notifications`. Tapping it opens that chat:
///   the plugin reports the tap with the chat id as payload, and
///   [openChatRequest] carries it to the chat list, which opens the
///   matching chat once it is loaded.
/// - Android 13+ needs the runtime notification permission; it is
///   requested once at login / first run ([requestPermission]).
///   Declining it only means no notifications — chat keeps working.
///
/// Platform limits (honest):
/// - iOS: the OS suspends background sockets, so there is no
///   background delivery without APNs/FCM. Local notifications still
///   work while the app is alive; the foreground-service call is a
///   no-op there. FCM/APNs is a later option, not built here.
/// - Web: notifications are a no-op (no plugin, no crash).
/// - Doze / battery optimisation can still delay the socket on some
///   Android phones; the foreground service is the mitigation, not a
///   guarantee.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  /// Chat id requested by tapping a notification. The chat list
  /// listens to this and opens the chat once its list is loaded.
  /// Set to null again after the chat opens.
  static final ValueNotifier<int?> openChatRequest = ValueNotifier<int?>(null);

  static const _channelId = 'masih_messenger_messages';
  static const _foregroundChannel =
      MethodChannel('masih_messenger/foreground');

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _permissionRequested = false;

  Future<void> init() async {
    if (_initialized || kIsWeb) return;
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    await _plugin.initialize(
      const InitializationSettings(android: androidSettings, iOS: iosSettings),
      onDidReceiveNotificationResponse: (response) {
        final id = int.tryParse(response.payload ?? '');
        if (id != null) openChatRequest.value = id;
      },
    );
    _initialized = true;
  }

  /// Android 13+ runtime notification permission (and the iOS alert
  /// permission). Called once, at login / first run, from HomeShell.
  /// Never throws; declining only disables notifications.
  Future<void> requestPermission() async {
    if (kIsWeb || _permissionRequested) return;
    _permissionRequested = true;
    try {
      if (Platform.isAndroid) {
        await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      } else if (Platform.isIOS) {
        await _plugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: true, sound: true);
      }
    } catch (_) {
      // Notifications unavailable on this device — chat still works.
    }
  }

  /// Post a local notification for an incoming message. The
  /// notification id IS the chat id, so several messages in one
  /// chat collapse into a single (latest) notification.
  Future<void> showMessage({
    required int chatId,
    required String senderName,
    required String preview,
  }) async {
    if (kIsWeb || !_initialized) return;
    try {
      await _plugin.show(
        chatId,
        senderName,
        preview,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            'پیام‌های جدید',
            channelDescription: 'اعلان پیام‌های رسیده در مسیح مسنجر',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        payload: '$chatId',
      );
    } catch (_) {
      // A failed notification must never break the chat.
    }
  }

  /// Start the native Android foreground service (a minimal,
  /// silent, IMPORTANCE_MIN persistent entry — just the app name —
  /// required by Android for a foreground service) so the process
  /// and its WebSocket survive backgrounding. No-op on iOS/Web.
  Future<void> startForegroundService() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _foregroundChannel.invokeMethod<void>('start');
    } on MissingPluginException {
      // No native implementation (e.g. test builds).
    } on PlatformException {
      // Service could not start; messages still arrive while the
      // app is in the foreground.
    }
  }

  /// Stop the foreground service (logout).
  Future<void> stopForegroundService() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _foregroundChannel.invokeMethod<void>('stop');
    } catch (_) {}
  }
}
