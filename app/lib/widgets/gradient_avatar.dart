import 'package:flutter/material.dart';

import '../theme.dart';

/// Telegram-style avatar: gradient circle with the first initial,
/// stable per name. Optional online dot and admin crown badge.
class GradientAvatar extends StatelessWidget {
  final String name;
  final double radius;
  final bool online;
  final bool showAdminBadge;

  const GradientAvatar({
    super.key,
    required this.name,
    this.radius = 26,
    this.online = false,
    this.showAdminBadge = false,
  });

  @override
  Widget build(BuildContext context) {
    final gradient = AppTheme.avatarGradientFor(name.isEmpty ? '?' : name);
    final initial = name.isNotEmpty ? name.characters.first : '?';
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: radius * 2,
          height: radius * 2,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: gradient,
            ),
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: gradient.last.withOpacity(0.35),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Center(
            child: Text(
              initial.toUpperCase(),
              style: TextStyle(
                color: Colors.white,
                fontSize: radius * 0.85,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        if (online)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: radius * 0.42,
              height: radius * 0.42,
              decoration: BoxDecoration(
                color: const Color(0xFF4CAF50),
                shape: BoxShape.circle,
                border: Border.all(color: AppTheme.bg, width: 2),
              ),
            ),
          ),
        if (showAdminBadge)
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: const BoxDecoration(
                color: Color(0xFFFFC107),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.star, size: 10, color: Color(0xFF3E2723)),
            ),
          ),
      ],
    );
  }
}
