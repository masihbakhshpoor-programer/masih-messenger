import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../services/session.dart';
import '../theme.dart';

/// Branded login: gradient backdrop with a glowing logo mark, app
/// name, and a glass card with the username / password / server
/// fields. Login is username + password only (no phone number).
/// The server field starts empty; leaving it empty falls back to
/// your self-hosted backend. On Web, use the machine's LAN IP or the
/// deployed host instead of 127.0.0.1 — the browser's localhost is
/// the user's own computer, not the server.
class LoginScreen extends StatefulWidget {
  final Session session;
  final ApiService api;
  final VoidCallback onLoggedIn;

  const LoginScreen({super.key, required this.session, required this.api, required this.onLoggedIn});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _server = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  /// Your own server — the default when the field is empty.
  /// Point it at your backend, e.g. 'http://YOUR_SERVER:8081'.
  static const _defaultServer = 'http://YOUR_SERVER:8081';

  Future<void> _login() async {
    final username = _username.text.trim();
    final password = _password.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = 'نام کاربری و رمز عبور را وارد کنید');
      return;
    }
    final baseUrl = _server.text.trim().isEmpty ? _defaultServer : _server.text.trim().replaceAll(RegExp(r'/$'), '');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      widget.session.baseUrl = baseUrl;
      await widget.api.login(username, password);
      final me = await widget.api.me();
      await widget.session.saveLogin(
        baseUrl: baseUrl,
        accessToken: widget.session.accessToken,
        refreshToken: widget.session.refreshToken,
        username: me.username,
        userId: me.id,
        isAdmin: me.isAdmin,
      );
      widget.onLoggedIn();
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'به سرور وصل نشد. آدرس سرور را بررسی کنید.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _server.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Stack(
        children: [
          // Gradient glow backdrop.
          Positioned(
            top: -120,
            left: -80,
            child: Container(
              width: 320,
              height: 320,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppTheme.accent.withOpacity(0.22),
              ),
            ),
          ),
          Positioned(
            bottom: -140,
            right: -60,
            child: Container(
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppTheme.accentDark.withOpacity(0.18),
              ),
            ),
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Logo mark.
                    Container(
                      width: 92,
                      height: 92,
                      decoration: BoxDecoration(
                        gradient: AppTheme.brand,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: AppTheme.accent.withOpacity(0.45),
                            blurRadius: 28,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: const Center(
                        child: _LogoSendIcon(),
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'Masih Messenger',
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'پیام‌رسان خصوصی شما، روی سرور خودتان',
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 14),
                    ),
                    const SizedBox(height: 32),
                    // Form card.
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: AppTheme.panel,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: Colors.white.withOpacity(0.06)),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.35),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: _server,
                            textDirection: TextDirection.ltr,
                            decoration: AppTheme.fieldDecoration(
                              label: 'آدرس سرور',
                              hint: _defaultServer,
                              icon: Icons.dns_outlined,
                              ltr: true,
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _username,
                            textDirection: TextDirection.ltr,
                            decoration: AppTheme.fieldDecoration(
                              label: 'نام کاربری',
                              icon: Icons.person_outline,
                              ltr: true,
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _password,
                            obscureText: !_showPassword,
                            textDirection: TextDirection.ltr,
                            onSubmitted: (_) => _login(),
                            decoration: AppTheme.fieldDecoration(
                              label: 'رمز عبور',
                              icon: Icons.lock_outline,
                              ltr: true,
                              suffix: IconButton(
                                icon: Icon(
                                  _showPassword ? Icons.visibility_off : Icons.visibility,
                                  color: AppTheme.textSecondary,
                                  size: 20,
                                ),
                                onPressed: () => setState(() => _showPassword = !_showPassword),
                              ),
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEF5350).withOpacity(0.14),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xFFEF5350).withOpacity(0.35)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.error_outline, size: 18, color: Color(0xFFEF5350)),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _error!,
                                      style: const TextStyle(color: Color(0xFFFFCDD2), fontSize: 13),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          SizedBox(
                            width: double.infinity,
                            child: AppTheme.gradientButton(
                              label: 'ورود',
                              leading: _busy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                    )
                                  : const Icon(Icons.login, size: 19, color: Colors.white),
                              onPressed: _busy ? null : _login,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.shield_outlined, size: 15, color: AppTheme.textMuted),
                        SizedBox(width: 6),
                        Text(
                          'حساب کاربری را مدیر سرور می‌سازد؛ ثبت‌نام آزاد وجود ندارد.',
                          style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Logo plane, mirrored for the RTL layout.
class _LogoSendIcon extends StatelessWidget {
  const _LogoSendIcon();

  @override
  Widget build(BuildContext context) {
    return Transform.flip(
      flipX: true,
      child: const Icon(Icons.send, size: 42, color: Colors.white),
    );
  }
}
