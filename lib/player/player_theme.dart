import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_theme.dart';

/// Full-screen player palette, tied to the Washa TV theme.
abstract final class PlayerColors {
  static const Color bg = AppTheme.background;
  static const Color section = AppTheme.surfaceElevated;
  static const Color textPrimary = AppTheme.textPrimary;
  static const Color textSecondary = AppTheme.textSecondary;
  static const Color textHint = AppTheme.textMuted;
  static const Color accent = AppTheme.cyan;
  static const Color onAccent = AppTheme.background;
  static const Color scrim = Color(0xFF06122A);

  static List<BoxShadow> glow(Color color, {double blur = 16, double opacity = 0.4}) =>
      [
        BoxShadow(
          color: color.withValues(alpha: opacity),
          blurRadius: blur,
          spreadRadius: 2,
        ),
      ];
}

abstract final class PlayerTheme {
  static TextStyle heading(
    double size, {
    Color? color,
    FontWeight weight = FontWeight.w800,
  }) =>
      GoogleFonts.sora(
        fontSize: size,
        fontWeight: weight,
        color: color ?? PlayerColors.textPrimary,
        letterSpacing: -0.4,
      );

  static TextStyle body(
    double size, {
    Color? color,
    FontWeight weight = FontWeight.w600,
  }) =>
      GoogleFonts.plusJakartaSans(
        fontSize: size,
        fontWeight: weight,
        color: color ?? PlayerColors.textSecondary,
      );
}
