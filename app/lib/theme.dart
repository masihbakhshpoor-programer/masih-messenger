import 'package:flutter/material.dart';

/// Masih Messenger design system — one Telegram-like dark language
/// shared by every screen. No screen hardcodes its own palette any
/// more: colours, radii, text styles and transitions all live here.
///
/// Palette (Telegram dark):
///   background  #0E1621  ·  panel / app bar  #17212B
///   card / field #242F3D  ·  divider #0E1621
///   accent #2AABEE  ·  outgoing bubble gradient #37AEE2 → #1E96C8
///   incoming bubble #182533
class AppTheme {
  static const Color bg = Color(0xFF0E1621);
  static const Color panel = Color(0xFF17212B);
  static const Color card = Color(0xFF242F3D);
  static const Color field = Color(0xFF242F3D);
  static const Color divider = Color(0xFF1C2733);
  static const Color accent = Color(0xFF2AABEE);
  static const Color accentLight = Color(0xFF64B5EF);
  static const Color accentDark = Color(0xFF1E96C8);
  static const Color incomingBubble = Color(0xFF182533);
  static const Color textPrimary = Colors.white;
  static const Color textSecondary = Color(0xFF8A9BA8);
  static const Color textMuted = Color(0xFF6B7C8D);

  /// Outgoing message bubble: Telegram blue, top-left lighter.
  static const LinearGradient outgoingBubble = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF37AEE2), Color(0xFF1E96C8)],
  );

  /// Brand gradient (logo, primary buttons, drawer header).
  static const LinearGradient brand = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF37AEE2), Color(0xFF1E96C8), Color(0xFF0E7AA8)],
  );

  /// Avatar gradients — picked by a hash of the name so every chat
  /// has a stable, recognisable colour.
  static const List<List<Color>> avatarGradients = [
    [Color(0xFF37AEE2), Color(0xFF1E96C8)],
    [Color(0xFF8E6BEF), Color(0xFF5B3EDB)],
    [Color(0xFF4CAF50), Color(0xFF2E7D32)],
    [Color(0xFFFFA726), Color(0xFFEF6C00)],
    [Color(0xFFEC407A), Color(0xFFC2185B)],
    [Color(0xFF26A69A), Color(0xFF00796B)],
    [Color(0xFFEF5350), Color(0xFFC62828)],
    [Color(0xFF7E57C2), Color(0xFF4527A0)],
  ];

  static List<Color> avatarGradientFor(String name) {
    var h = 0;
    for (final c in name.codeUnits) {
      h = (h * 31 + c) % avatarGradients.length;
    }
    return avatarGradients[h];
  }

  static const TextStyle title = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w700,
    color: textPrimary,
  );
  static const TextStyle subtitle = TextStyle(
    fontSize: 14,
    color: textSecondary,
  );
  static const TextStyle body = TextStyle(fontSize: 15, color: textPrimary);
  static const TextStyle caption = TextStyle(
    fontSize: 12,
    color: textMuted,
  );

  /// Rounded filled text field, Telegram style.
  static InputDecoration fieldDecoration({
    required String label,
    String? hint,
    IconData? icon,
    Widget? suffix,
    bool ltr = false,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: icon == null
          ? null
          : Icon(icon, size: 20, color: textSecondary),
      suffixIcon: suffix,
      filled: true,
      fillColor: field,
      labelStyle: const TextStyle(color: textSecondary),
      hintStyle: const TextStyle(color: textMuted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: accent, width: 1.5),
      ),
    );
  }

  /// Primary gradient button (login, create user, empty-state CTA).
  static Widget gradientButton({
    required VoidCallback? onPressed,
    required String label,
    Widget? leading,
    double height = 50,
  }) {
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (leading != null) ...[leading, const SizedBox(width: 8)],
        Text(
          label,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ],
    );
    return Container(
      height: height,
      decoration: BoxDecoration(
        gradient: brand,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: accent.withOpacity(0.35),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(14),
          child: Center(child: child),
        ),
      ),
    );
  }

  static ThemeData theme() {
    return ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: bg,
      colorScheme: const ColorScheme.dark(
        primary: accent,
        secondary: accentLight,
        surface: panel,
        onSurface: textPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: panel,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: title,
      ),
      drawerTheme: const DrawerThemeData(backgroundColor: panel),
      dividerTheme: const DividerThemeData(color: divider, thickness: 1),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: card,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: accent,
      ),
    );
  }
}

/// Slide + fade page transition, used for every push in the app.
Route<T> slideRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    pageBuilder: (_, __, ___) => page,
    transitionDuration: const Duration(milliseconds: 240),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    transitionsBuilder: (_, animation, __, child) {
      final offset = Tween<Offset>(
        begin: const Offset(0.08, 0),
        end: Offset.zero,
      ).animate(
        CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
      );
      return FadeTransition(
        opacity: animation,
        child: SlideTransition(position: offset, child: child),
      );
    },
  );
}
