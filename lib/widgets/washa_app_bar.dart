import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class WashaAppBar extends StatelessWidget {
  const WashaAppBar({
    super.key,
    this.displayName,
    this.premium = false,
    this.showAvatar = true,
    this.trailing,
  });

  final String? displayName;
  final bool premium;
  final bool showAvatar;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final initials = _initials(displayName);
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: AppTheme.cyan,
          ),
          child: const Icon(Icons.play_arrow_rounded, color: AppTheme.background, size: 24),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'WASHA TV',
                style: AppTheme.displayLarge.copyWith(
                  fontSize: 22,
                  color: AppTheme.textPrimary,
                ),
              ),
              Text(
                'Stream bora, ubora wa HD',
                style: AppTheme.labelSmall.copyWith(
                  color: AppTheme.textMuted,
                  letterSpacing: 0.2,
                  fontSize: 10,
                ),
              ),
            ],
          ),
        ),
        if (trailing case final Widget t) t,
        if (showAvatar) ...[
          const SizedBox(width: 8),
          _PremiumBadge(premium: premium),
          const SizedBox(width: 8),
          _Avatar(initials: initials),
        ],
      ],
    );
  }

  String _initials(String? name) {
    final n = (name ?? '').trim();
    if (n.isEmpty || n.toLowerCase() == 'free user' || n.toLowerCase() == 'mtumiaji') {
      return 'MT';
    }
    final parts = n.split(RegExp(r'\s+'));
    if (parts.length == 1) {
      return parts.first.substring(0, parts.first.length.clamp(1, 2)).toUpperCase();
    }
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }
}

class _PremiumBadge extends StatelessWidget {
  const _PremiumBadge({required this.premium});

  final bool premium;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: premium ? AppTheme.gold : AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: premium ? AppTheme.gold : AppTheme.white10,
        ),
      ),
      child: Text(
        premium ? 'PREMIUM' : 'FREE',
        style: AppTheme.labelSmall.copyWith(
          fontSize: 9,
          color: premium ? AppTheme.background : AppTheme.textSecondary,
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.initials});

  final String initials;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTheme.surfaceElevated,
        border: Border.all(color: AppTheme.cyan, width: 1.5),
      ),
      child: Center(
        child: Text(
          initials,
          style: AppTheme.titleMedium.copyWith(fontSize: 13),
        ),
      ),
    );
  }
}
