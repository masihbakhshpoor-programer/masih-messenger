import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'services/api_service.dart';
import 'services/capture_protection.dart';
import 'services/notification_service.dart';
import 'services/session.dart';
import 'services/ws_service.dart';
import 'theme.dart';

/// Masih Messenger — Flutter client (Android + iOS + Web, one codebase).
/// Telegram-like dark/blue theme, Persian UI, RTL layout.
/// Login is username + password only (no phone number); the server
/// address is entered on the login screen.
void main() {
  runApp(const MasihMessengerApp());
}

class MasihMessengerApp extends StatefulWidget {
  const MasihMessengerApp({super.key});

  @override
  State<MasihMessengerApp> createState() => _MasihMessengerAppState();
}

class _MasihMessengerAppState extends State<MasihMessengerApp> {
  static final _navigatorKey = GlobalKey<NavigatorState>();
  final _session = Session();
  late final ApiService _api = ApiService(_session);
  late final WsService _ws = WsService(_session, api: _api);
  bool _ready = false;
  bool _loggedIn = false;

  @override
  void initState() {
    super.initState();
    _session.load().then((_) {
      setState(() {
        _loggedIn = _session.isLoggedIn;
        _ready = true;
      });
    });
  }

  Future<void> _logout() async {
    _ws.dispose();
    // End of the logged-in session: clear app-wide screenshot
    // protection (HomeShell's dispose does this too — belt and
    // braces, so a logout can never leave FLAG_SECURE stuck on) and
    // stop the background notification service.
    await CaptureGuard.instance.clear();
    await NotificationService.instance.stopForegroundService();
    await _session.clear();
    setState(() => _loggedIn = false);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      // Navigator key: notification taps route through
      // NotificationService.openChatRequest to the chat list, which
      // opens the requested chat; the key also lets any future
      // background handler navigate without a BuildContext.
      navigatorKey: _navigatorKey,
      title: 'Masih Messenger',
      debugShowCheckedModeBanner: false,
      locale: const Locale('fa'),
      supportedLocales: const [Locale('fa'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.theme(),
      home: !_ready
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : _loggedIn
              ? HomeShell(
                  session: _session,
                  api: _api,
                  ws: _ws,
                  onLogout: _logout,
                )
              : LoginScreen(
                  session: _session,
                  api: _api,
                  onLoggedIn: () => setState(() => _loggedIn = true),
                ),
    );
  }
}
