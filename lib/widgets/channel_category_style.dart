import 'package:flutter/material.dart';

import '../constants/app_channel_categories.dart';
import '../theme/app_theme.dart';

class ChannelCategoryStyle {
  const ChannelCategoryStyle({
    required this.icon,
    required this.color,
    required this.gradient,
  });

  final IconData icon;
  final Color color;
  final List<Color> gradient;

  static ChannelCategoryStyle forCategory(String category) {
    return _styles[category] ?? _default;
  }

  static const _default = ChannelCategoryStyle(
    icon: Icons.live_tv_rounded,
    color: AppTheme.cyan,
    gradient: [AppTheme.cyan, AppTheme.cyan],
  );

  static const _styles = <String, ChannelCategoryStyle>{
    'Sports': ChannelCategoryStyle(
      icon: Icons.sports_soccer_rounded,
      color: AppTheme.cyan,
      gradient: [AppTheme.cyan, AppTheme.cyan],
    ),
    'Movies': ChannelCategoryStyle(
      icon: Icons.movie_rounded,
      color: AppTheme.cyan,
      gradient: [AppTheme.cyan, AppTheme.cyan],
    ),
    'News': ChannelCategoryStyle(
      icon: Icons.newspaper_rounded,
      color: AppTheme.cyan,
      gradient: [AppTheme.cyan, AppTheme.cyan],
    ),
    'Trending': ChannelCategoryStyle(
      icon: Icons.local_fire_department_rounded,
      color: AppTheme.cyan,
      gradient: [AppTheme.cyan, AppTheme.cyan],
    ),
    'Kids': ChannelCategoryStyle(
      icon: Icons.child_care_rounded,
      color: AppTheme.cyan,
      gradient: [AppTheme.cyan, AppTheme.cyan],
    ),
    'Wildlife': ChannelCategoryStyle(
      icon: Icons.pets_rounded,
      color: AppTheme.cyan,
      gradient: [AppTheme.cyan, AppTheme.cyan],
    ),
  };
}

String channelCategoryLabel(String category) => categoryDisplayName(category);
