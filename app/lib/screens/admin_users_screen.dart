import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/api_service.dart';
import '../services/session.dart';
import '../theme.dart';

/// Admin-only user management (Masih's rule, 2026-12-07): the app had
/// no place to create users — creation was curl + admin key only.
/// This screen lets the logged-in admin create accounts from the app.
/// Auth uses the admin's JWT (see ApiService.registerUser); the admin
/// key is never stored in the app. Regular users never see this screen.
class AdminUsersScreen extends StatefulWidget {
  final Session session;
  final ApiService api;

  const AdminUsersScreen({super.key, required this.session, required this.api});

  @override
  State<AdminUsersScreen> createState() => _AdminUsersScreenState();
}

class _AdminUsersScreenState extends State<AdminUsersScreen> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _displayName = TextEditingController();
  bool _isAdmin = false;
  bool _showPassword = false;
  bool _busy = false;
  String? _error;
  AppUser? _created;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _displayName.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final username = _username.text.trim();
    final password = _password.text;
    if (username.length < 3) {
      setState(() => _error = 'نام کاربری حداقل ۳ حرف باشد');
      return;
    }
    if (password.length < 8) {
      setState(() => _error = 'رمز عبور حداقل ۸ حرف باشد');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _created = null;
    });
    try {
      final user = await widget.api.registerUser(
        username: username,
        password: password,
        displayName: _displayName.text.trim(),
        isAdmin: _isAdmin,
      );
      if (!mounted) return;
      setState(() {
        _created = user;
        _username.clear();
        _password.clear();
        _displayName.clear();
        _isAdmin = false;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'ساخت کاربر ناموفق بود');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.session.isAdmin) {
      return Scaffold(
        backgroundColor: AppTheme.bg,
        appBar: AppBar(title: const Text('مدیریت کاربران')),
        body: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_outline, size: 56, color: AppTheme.textMuted),
              SizedBox(height: 12),
              Text('شما دسترسی به این صفحه ندارید', style: AppTheme.title),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        title: const Text('مدیریت کاربران'),
        backgroundColor: AppTheme.panel,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header card.
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: AppTheme.brand,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.accent.withOpacity(0.3),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: const Row(
                children: [
                  Icon(Icons.group_add_outlined, size: 34, color: Colors.white),
                  SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ساخت کاربر جدید',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'کاربر ساخته‌شده فقط با شما (مدیر) چت می‌کند و کاربر دیگری را نمی‌بیند.',
                          style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            // Form card.
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppTheme.panel,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withOpacity(0.06)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _username,
                    textDirection: TextDirection.ltr,
                    decoration: AppTheme.fieldDecoration(
                      label: 'نام کاربری',
                      hint: 'فقط حروف، عدد، _ و .',
                      icon: Icons.person_outline,
                      ltr: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    obscureText: !_showPassword,
                    textDirection: TextDirection.ltr,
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
                  const SizedBox(height: 12),
                  TextField(
                    controller: _displayName,
                    decoration: AppTheme.fieldDecoration(
                      label: 'نام نمایشی (اختیاری)',
                      icon: Icons.badge_outlined,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.field,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.admin_panel_settings_outlined, color: AppTheme.accent),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('دسترسی ادمین', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                              SizedBox(height: 2),
                              Text(
                                'کاربر ادمین همه چت‌ها را می‌بیند و می‌تواند گروه بسازد',
                                style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _isAdmin,
                          activeColor: AppTheme.accent,
                          onChanged: (v) => setState(() => _isAdmin = v),
                        ),
                      ],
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
                            child: Text(_error!, style: const TextStyle(color: Color(0xFFFFCDD2), fontSize: 13)),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  AppTheme.gradientButton(
                    label: 'ساخت کاربر',
                    leading: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.person_add_alt_1, size: 19, color: Colors.white),
                    onPressed: _busy ? null : _create,
                  ),
                ],
              ),
            ),
            if (_created != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF4CAF50).withOpacity(0.14),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF4CAF50).withOpacity(0.4)),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: const BoxDecoration(
                        color: Color(0xFF4CAF50),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.check, color: Colors.white, size: 18),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'کاربر «${_created!.username}» ساخته شد'
                        '${_created!.isAdmin ? ' (ادمین)' : ''}',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
