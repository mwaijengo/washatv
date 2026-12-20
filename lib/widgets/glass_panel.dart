import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Clean solid card container (no heavy blur layers) for smooth scrolling.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding,
    this.radius = 18,
    this.color,
    this.border,
    this.glowColor,
    this.glow = false,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double radius;
  final Color? color;
  final Border? border;
  final Color? glowColor;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final borderColor = glow
        ? (glowColor ?? AppTheme.cyan).withValues(alpha: 0.35)
        : AppTheme.white07;

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? AppTheme.surface,
        borderRadius: BorderRadius.circular(radius),
        border: border ?? Border.all(color: borderColor),
      ),
      child: child,
    );
  }
}
