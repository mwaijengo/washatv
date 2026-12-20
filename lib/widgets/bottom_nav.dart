import 'package:flutter/material.dart';

import '../app.dart';
import '../theme/app_theme.dart';

class BottomNav extends StatelessWidget {
  const BottomNav({
    super.key,
    required this.current,
    required this.onTap,
    this.radioPlaying = false,
  });

  final AppScreen current;
  final ValueChanged<AppScreen> onTap;
  final bool radioPlaying;

  static const _items = [
    (Icons.home_rounded, 'Nyumbani', AppScreen.home),
    (Icons.grid_view_rounded, 'Aina', AppScreen.categories),
    (Icons.radio_rounded, 'Radio', AppScreen.radio),
    (Icons.sports_soccer_rounded, 'Ratiba', AppScreen.ratiba),
    (Icons.diamond_rounded, 'Premium', AppScreen.subscription),
    (Icons.person_rounded, 'Akaunti', AppScreen.profile),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        decoration: BoxDecoration(
          color: AppTheme.navPanel,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: AppTheme.white07),
        ),
        child: Row(
          children: [
            for (var i = 0; i < _items.length; i++)
              _NavItem(
                icon: _items[i].$1,
                label: _items[i].$2,
                active: current == _items[i].$3 ||
                    (current == AppScreen.settings && _items[i].$3 == AppScreen.profile),
                pulseDot: radioPlaying && _items[i].$3 == AppScreen.radio,
                onTap: () => onTap(_items[i].$3),
              ),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.pulseDot = false,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final bool pulseDot;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            color: active ? AppTheme.cyan : Colors.transparent,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    icon,
                    size: 19,
                    color: active ? AppTheme.background : AppTheme.textSecondary,
                  ),
                  if (pulseDot)
                    Positioned(
                      right: -4,
                      top: -2,
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: active ? AppTheme.background : AppTheme.emerald,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: active ? AppTheme.cyan : AppTheme.navPanel,
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.labelSmall.copyWith(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w700,
                  color: active ? AppTheme.background : AppTheme.textSecondary,
                  letterSpacing: 0.0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
