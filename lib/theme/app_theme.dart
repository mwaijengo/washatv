import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Clean single-solid-color streaming design system.
class AppTheme {
  // ── Core solid palette ────────────────────────────────────────────────────
  static const Color background = Color(0xFF0B0F17);
  static const Color surface = Color(0xFF131924);
  static const Color surfaceElevated = Color(0xFF1B2333);
  static const Color panel = surface;
  static const Color navPanel = Color(0xFF111722);

  // Single primary accent
  static const Color cyan = Color(0xFF00C2FF);
  static const Color teal = cyan;
  static const Color violet = cyan;
  static const Color indigo = cyan;
  static const Color purple = cyan;

  // Semantic status colors
  static const Color gold = Color(0xFFF5B700);
  static const Color amber = Color(0xFFF59E0B);
  static const Color orange = gold;
  static const Color emerald = Color(0xFF10B981);
  static const Color danger = Color(0xFFEF4444);
  static const Color live = Color(0xFFEF4444);

  // Crisp hairline borders
  static const Color white04 = Color(0xFF192130);
  static const Color white07 = Color(0xFF1E2738);
  static const Color white10 = Color(0xFF253044);
  static const Color white14 = Color(0xFF2E3B52);
  static const Color white20 = Color(0xFF3A4963);

  // Text
  static const Color textPrimary = Color(0xFFF3F6FC);
  static const Color textSecondary = Color(0xFF9AA5BA);
  static const Color textMuted = Color(0xFF68748B);

  // Kept for compatibility; kept solid-feeling without multi-hue shifts.
  static const LinearGradient primaryGradient = LinearGradient(
    colors: [cyan, cyan],
  );

  static const LinearGradient accentGradient = LinearGradient(
    colors: [cyan, cyan],
  );

  static const LinearGradient premiumGradient = LinearGradient(
    colors: [gold, gold],
  );

  static const LinearGradient heroOverlay = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [Color(0xEB0B0F17), Color(0x730B0F17), Colors.transparent],
    stops: [0.0, 0.5, 1.0],
  );

  static const LinearGradient cardOverlay = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [Color(0xE00B0F17), Color(0x550B0F17), Colors.transparent],
    stops: [0.0, 0.55, 1.0],
  );

  static TextStyle get displayLarge => GoogleFonts.plusJakartaSans(
        fontSize: 30,
        fontWeight: FontWeight.w800,
        color: textPrimary,
        letterSpacing: -0.6,
        height: 1.12,
      );

  static TextStyle get displayMedium => GoogleFonts.plusJakartaSans(
        fontSize: 22,
        fontWeight: FontWeight.w800,
        color: textPrimary,
        letterSpacing: -0.4,
        height: 1.15,
      );

  static TextStyle get titleLarge => GoogleFonts.plusJakartaSans(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: textPrimary,
        letterSpacing: -0.2,
      );

  static TextStyle get titleMedium => GoogleFonts.plusJakartaSans(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: textPrimary,
      );

  static TextStyle get bodyMedium => GoogleFonts.plusJakartaSans(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: textSecondary,
        height: 1.45,
      );

  static TextStyle get labelSmall => GoogleFonts.plusJakartaSans(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: textMuted,
        letterSpacing: 0.4,
      );

  static ThemeData build() {
    final base = GoogleFonts.plusJakartaSansTextTheme(
      ThemeData.dark().textTheme,
    );
    return ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: background,
      useMaterial3: true,
      colorScheme: const ColorScheme.dark(
        primary: cyan,
        secondary: cyan,
        surface: surface,
        error: danger,
      ),
      textTheme: base.apply(
        bodyColor: textPrimary,
        displayColor: textPrimary,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: cyan,
          foregroundColor: background,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w800,
            fontSize: 14,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: cyan,
          foregroundColor: background,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w800,
            fontSize: 14,
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: white10),
        ),
        contentTextStyle: GoogleFonts.plusJakartaSans(
          color: textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: cyan,
        linearTrackColor: white07,
      ),
    );
  }

  static BoxDecoration glass({
    BorderRadius? radius,
    Color? color,
    Border? border,
    List<BoxShadow>? shadow,
    Gradient? gradient,
  }) {
    return BoxDecoration(
      color: gradient == null ? (color ?? surface) : null,
      gradient: gradient,
      borderRadius: radius ?? BorderRadius.circular(18),
      border: border ?? Border.all(color: white07),
      boxShadow: shadow,
    );
  }

  static BoxDecoration glowBorder({
    required BorderRadius radius,
    Color glowColor = cyan,
    double glowOpacity = 0.35,
  }) {
    return BoxDecoration(
      borderRadius: radius,
      border: Border.all(color: glowColor.withValues(alpha: 0.45)),
    );
  }
}
