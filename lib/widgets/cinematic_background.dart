import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Solid, distraction-free background canvas for smooth 60fps rendering.
class CinematicBackground extends StatelessWidget {
  const CinematicBackground({super.key});

  @override
  Widget build(BuildContext context) {
    return const Positioned.fill(
      child: IgnorePointer(
        child: ColoredBox(color: AppTheme.background),
      ),
    );
  }
}
