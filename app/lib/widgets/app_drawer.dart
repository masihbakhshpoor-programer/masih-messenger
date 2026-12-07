import 'package:flutter/material.dart';

import '../services/session.dart';
import '../theme.dart';
import 'gradient_avatar.dart';

/// Telegram-style side drawer: gradient profile header with avatar,
/// name, username and admin badge, then icon menu items. This replaces
/// the old cramped overflow popup that had no identity at all.
class AppDrawer extends StatelessWidget {
  final Session session;
  final VoidCallback onNewChat;
  final VoidCallback onManageUsers;
  final VoidCallback onAbout;
  final VoidCallback onLogout;

  const AppDrawer({
    super.key,
    required this.session,
    required this.onNewChat,
    required this.onManageUsers,
    required this.onAbout,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context) {
    final name = session.username.isEmpty ? 'کاربر' : session.username;
    return Drawer(
      width: 300,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Profile header.
          Container(
            padding: const EdgeInsets.fromLTRB(20, 56, 20, 20),
            decoration: const BoxDecoration(gradient: AppTheme.brand),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GradientAvatar(name: name, radius: 34),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (session.isAdmin) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.22),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.star, size: 12, color: Colors.white),
                            SizedBox(width: 3),
                            Text(
                              'مدیر',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '@$name',
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.white.withOpacity(0.85),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                _item(
                  context,
                  icon: Icons.chat_bubble_outline,
                  label: 'چت جدید',
                  onTap: () {
                    Navigator.pop(context);
                    onNewChat();
                  },
                ),
                if (session.isAdmin)
                  _item(
                    context,
                    icon: Icons.group_add_outlined,
                    label: 'مدیریت کاربران',
                    subtitle: 'ساخت کاربر جدید',
                    onTap: () {
                      Navigator.pop(context);
                      onManageUsers();
                    },
                  ),
                _item(
                  context,
                  icon: Icons.info_outline,
                  label: 'درباره Masih Messenger',
                  onTap: () {
                    Navigator.pop(context);
                    onAbout();
                  },
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: _item(
              context,
              icon: Icons.logout,
              label: 'خروج از حساب',
              danger: true,
              onTap: () {
                Navigator.pop(context);
                onLogout();
              },
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _item(
    BuildContext context, {
    required IconData icon,
    required String label,
    String? subtitle,
    bool danger = false,
    required VoidCallback onTap,
  }) {
    final color = danger ? const Color(0xFFEF5350) : AppTheme.textPrimary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: (danger ? const Color(0xFFEF5350) : AppTheme.accent)
                      .withOpacity(0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 20, color: color),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(subtitle, style: AppTheme.caption),
                    ],
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_left,
                size: 18,
                color: AppTheme.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
