import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/api_service.dart';
import '../services/capture_protection.dart';
import '../services/notification_service.dart';
import '../services/session.dart';
import '../services/ws_service.dart';
import '../theme.dart';
import 'chat_list_screen.dart';
import 'chat_screen.dart';
import '../widgets/capture_cover.dart';

/// Responsive home: on wide screens (Web desktop / tablet, >= 900 px)
/// a Telegram-Web-style master-detail layout — chat list on the side,
/// open conversation beside it. On narrow screens (phones) the list
/// fills the screen and opening a chat pushes it on the Navigator.
///
/// Also owns:
/// - Screenshot/record protection for the whole session
///   ([CaptureGuard]): applied once here in `initState` for a
///   non-admin (the admin is never protected), kept for every screen
///   until logout, cleared in `dispose`. This is the ONLY place that
///   controls it — the chat list is protected too, not just the chat
///   page. While iOS reports a capture in progress (or the Web tab
///   loses focus) the whole app is covered by [CaptureCover].
/// - Client-side unread badges: a live message for a chat that is
///   not currently open increments that chat's badge; opening the
///   chat clears it.
/// - Local notifications: a live message for a chat that is not
///   currently open posts a local notification (sender + preview)
///   via [NotificationService]; tapping it opens that chat. The
///   Android foreground service (keeps the WebSocket alive while
///   backgrounded) is started here, and the notification permission
///   is requested once here, at first run after login.
class HomeShell extends StatefulWidget {
  final Session session;
  final ApiService api;
  final WsService ws;
  final VoidCallback onLogout;

  const HomeShell({
    super.key,
    required this.session,
    required this.api,
    required this.ws,
    required this.onLogout,
  });

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  Chat? _selected;
  int? _openChatId;
  final Map<int, int> _unread = {};
  final ValueNotifier<int> _refreshSignal = ValueNotifier<int>(0);
  /// Latest live WS message (for a chat that is not open): the chat
  /// list applies it to the row in place — no REST round-trip per
  /// message. Only a chat the list does not know yet falls back to
  /// a quiet reload (see ChatListScreen).
  final ValueNotifier<ChatMessage?> _latestMessage = ValueNotifier<ChatMessage?>(null);
  StreamSubscription<Map<String, dynamic>>? _sub;
  StreamSubscription<void>? _connSub;

  /// iOS capture in progress (via CaptureGuard) — cover the app.
  bool _isCaptured = false;

  /// Web best-effort: hide everything when the tab loses focus.
  bool _webHidden = false;

  bool get _protected => !widget.session.isAdmin;

  @override
  void initState() {
    super.initState();
    // Screenshot/record protection, app-wide, for the whole session.
    CaptureGuard.instance.apply(isAdmin: widget.session.isAdmin);
    CaptureGuard.instance.captured.addListener(_onCaptureChanged);
    if (kIsWeb) WidgetsBinding.instance.addObserver(this);
    // Local notifications: init + permission + background service.
    NotificationService.instance.init();
    NotificationService.instance.requestPermission();
    NotificationService.instance.startForegroundService();
    widget.ws.connect();
    _sub = widget.ws.events.listen(_onWsEvent);
    // (Re)connect catch-up: reload the chat list, so chats whose
    // messages arrived while the socket was down appear. The open
    // chat refetches itself (ChatScreen listens too).
    _connSub = widget.ws.connected.listen((_) {
      _refreshSignal.value++;
    });
  }

  void _onCaptureChanged() {
    if (mounted) {
      setState(() => _isCaptured = CaptureGuard.instance.captured.value);
    }
  }

  /// Web best-effort: hide the app when the browser window/tab loses
  /// focus. Web capture cannot be fully blocked (see ARCHITECTURE.md).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (kIsWeb && _protected) {
      setState(() => _webHidden = state != AppLifecycleState.resumed);
    }
  }

  void _onWsEvent(Map<String, dynamic> event) {
    final msg = messageFromEvent(event);
    if (msg == null) return;
    if (msg.senderUsername == widget.session.username) return;
    if (msg.chatId == _openChatId) return;
    setState(() {
      _unread[msg.chatId] = (_unread[msg.chatId] ?? 0) + 1;
    });
    // Notify (local notification, sender + preview) for a chat the
    // user is not looking at right now.
    NotificationService.instance.showMessage(
      chatId: msg.chatId,
      senderName: msg.senderUsername,
      preview: msg.content,
    );
    // Apply to the chat-list row in place (no REST round-trip);
    // the list falls back to a quiet reload for unknown chats.
    _latestMessage.value = msg;
  }

  void _openChat(Chat chat, bool wide) {
    setState(() {
      _unread.remove(chat.id);
      _openChatId = chat.id;
      if (wide) _selected = chat;
    });
    if (!wide) {
      Navigator.of(context)
          .push(
            slideRoute(
              ChatScreen(
                session: widget.session,
                api: widget.api,
                ws: widget.ws,
                chat: chat,
              ),
            ),
          )
          .then((_) {
            if (mounted) setState(() => _openChatId = null);
          });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _connSub?.cancel();
    _refreshSignal.dispose();
    _latestMessage.dispose();
    if (kIsWeb) WidgetsBinding.instance.removeObserver(this);
    CaptureGuard.instance.captured.removeListener(_onCaptureChanged);
    // End of the logged-in session: clear FLAG_SECURE / iOS hiding.
    CaptureGuard.instance.clear();
    NotificationService.instance.stopForegroundService();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // iOS capture in progress, or the Web tab lost focus: hide ALL
    // content for non-admins (chat list included).
    final contentHidden = _protected && (_isCaptured || _webHidden);
    return Stack(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            final list = ChatListScreen(
              session: widget.session,
              api: widget.api,
              selectedChat: _selected,
              onOpenChat: (chat) => _openChat(chat, wide),
              onLogout: widget.onLogout,
              unreadCounts: Map<int, int>.from(_unread),
              refreshSignal: _refreshSignal,
              latestMessageSignal: _latestMessage,
            );
            if (!wide) return list;
            return Scaffold(
              body: Row(
                children: [
                  SizedBox(width: 340, child: list),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: _selected == null
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 96,
                                  height: 96,
                                  decoration: BoxDecoration(
                                    gradient: AppTheme.brand,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppTheme.accent.withOpacity(0.35),
                                        blurRadius: 24,
                                        offset: const Offset(0, 8),
                                      ),
                                    ],
                                  ),
                                  child: const Icon(
                                    Icons.send,
                                    size: 44,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 20),
                                const Text(
                                  'Masih Messenger',
                                  style: TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  'یک چت را از لیست انتخاب کنید',
                                  style: AppTheme.subtitle,
                                ),
                              ],
                            ),
                          )
                        : ChatScreen(
                            key: ValueKey(_selected!.id),
                            session: widget.session,
                            api: widget.api,
                            ws: widget.ws,
                            chat: _selected!,
                          ),
                  ),
                ],
              ),
            );
          },
        ),
        if (contentHidden) const Positioned.fill(child: CaptureCover()),
      ],
    );
  }
}
