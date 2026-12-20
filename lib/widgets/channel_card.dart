import 'package:flutter/material.dart';

import '../constants/app_channel_categories.dart';
import '../models/channel.dart';
import '../theme/app_theme.dart';
import '../utils/cache_bust_image_url.dart';
import 'channel_category_style.dart';

enum ChannelCardVariant { poster, grid, premium }

class ChannelCard extends StatefulWidget {
  const ChannelCard({
    super.key,
    required this.channel,
    required this.locked,
    required this.onTap,
    this.imageCacheEpoch = 0,
    this.index = 0,
    this.variant = ChannelCardVariant.grid,
  });

  final Channel channel;
  final bool locked;
  final VoidCallback onTap;
  final int imageCacheEpoch;
  final int index;
  final ChannelCardVariant variant;

  @override
  State<ChannelCard> createState() => _ChannelCardState();
}

class _ChannelCardState extends State<ChannelCard> {
  bool _pressed = false;

  Color get _borderColor {
    if (_pressed) return AppTheme.cyan;
    if (widget.locked) return AppTheme.white10;
    return AppTheme.white07;
  }

  @override
  Widget build(BuildContext context) {
    final child = switch (widget.variant) {
      ChannelCardVariant.poster => _buildPosterCard(),
      ChannelCardVariant.premium => _buildPremiumFlexCard(),
      ChannelCardVariant.grid => _buildGridCard(),
    };

    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: child,
      ),
    );
  }

  Widget _buildPosterCard() {
    const width = 166.0;
    const imageHeight = 142.0;

    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardFrame(
            borderColor: _borderColor,
            child: SizedBox(
              height: imageHeight,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _ChannelThumbnail(
                    url: imageUrlWithCacheEpoch(widget.channel.imageUrl, widget.imageCacheEpoch),
                    channelId: widget.channel.id,
                    borderRadius: 15,
                  ),
                  if (widget.channel.live) const _LiveBadge(),
                  const Positioned(top: 8, right: 8, child: _QualityBadge()),
                  if (_pressed && !widget.locked) const _PlayOverlay(),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            widget.channel.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.titleMedium.copyWith(fontSize: 13, height: 1.2),
          ),
          const SizedBox(height: 5),
          _AccessPill(
            channel: widget.channel,
            locked: widget.locked,
            compact: true,
          ),
        ],
      ),
    );
  }

  Widget _buildPremiumFlexCard() {
    final style = ChannelCategoryStyle.forCategory(widget.channel.category);

    return _CardFrame(
      borderColor: _borderColor,
      child: AspectRatio(
        aspectRatio: 4 / 5,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _ChannelThumbnail(
              url: imageUrlWithCacheEpoch(widget.channel.imageUrl, widget.imageCacheEpoch),
              channelId: widget.channel.id,
              borderRadius: 15,
            ),
            const DecoratedBox(decoration: BoxDecoration(gradient: AppTheme.cardOverlay)),
            if (widget.channel.live) const _LiveBadge(),
            const Positioned(top: 8, right: 8, child: _QualityBadge()),
            if (widget.locked) const _LockBadge(),
            if (_pressed && !widget.locked) const _PlayOverlay(),
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.channel.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.titleMedium.copyWith(fontSize: 13, height: 1.2),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(style.icon, size: 12, color: AppTheme.cyan),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          channelCategoryLabel(widget.channel.category),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.labelSmall.copyWith(
                            color: AppTheme.textSecondary,
                            fontSize: 9.5,
                          ),
                        ),
                      ),
                      _AccessPill(
                        channel: widget.channel,
                        locked: widget.locked,
                        compact: true,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGridCard() {
    return _CardFrame(
      borderColor: _borderColor,
      child: AspectRatio(
        aspectRatio: 4 / 5,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _ChannelThumbnail(
              url: imageUrlWithCacheEpoch(widget.channel.imageUrl, widget.imageCacheEpoch),
              channelId: widget.channel.id,
              borderRadius: 15,
            ),
            const DecoratedBox(decoration: BoxDecoration(gradient: AppTheme.cardOverlay)),
            if (widget.channel.live) const _LiveBadge(),
            const Positioned(top: 8, right: 8, child: _QualityBadge()),
            if (widget.locked) const _LockBadge(),
            if (_pressed && !widget.locked) const _PlayOverlay(),
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _CategoryChip(category: widget.channel.category),
                  const SizedBox(height: 6),
                  Text(
                    widget.channel.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.titleMedium.copyWith(fontSize: 13.5, height: 1.2),
                  ),
                  const SizedBox(height: 6),
                  _AccessPill(
                    channel: widget.channel,
                    locked: widget.locked,
                    compact: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardFrame extends StatelessWidget {
  const _CardFrame({required this.borderColor, required this.child});

  final Color borderColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: child,
      ),
    );
  }
}

class _ChannelThumbnail extends StatelessWidget {
  const _ChannelThumbnail({
    required this.url,
    required this.channelId,
    required this.borderRadius,
  });

  final String url;
  final int channelId;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Image.network(
        url,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        width: double.infinity,
        height: double.infinity,
        key: ValueKey('$channelId|$url'),
        loadingBuilder: (_, child, progress) {
          if (progress == null) return child;
          return const ColoredBox(color: AppTheme.surfaceElevated);
        },
        errorBuilder: (_, _, _) => Container(
          color: AppTheme.surfaceElevated,
          alignment: Alignment.center,
          child: Icon(
            Icons.live_tv_rounded,
            color: AppTheme.textMuted.withValues(alpha: 0.5),
            size: 32,
          ),
        ),
      ),
    );
  }
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 8,
      left: 8,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: AppTheme.live,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 5,
              height: 5,
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
            ),
            const SizedBox(width: 4),
            Text(
              'LIVE',
              style: AppTheme.labelSmall.copyWith(
                color: Colors.white,
                fontSize: 8.5,
                letterSpacing: 0.6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QualityBadge extends StatelessWidget {
  const _QualityBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xCC0B0F17),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.white14),
      ),
      child: Text(
        'HD',
        style: AppTheme.labelSmall.copyWith(
          color: AppTheme.cyan,
          fontSize: 8.5,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

class _LockBadge extends StatelessWidget {
  const _LockBadge();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ColoredBox(
        color: const Color(0x660B0F17),
        child: Center(
          child: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xCC0B0F17),
              border: Border.all(color: AppTheme.gold, width: 1.5),
            ),
            child: const Icon(Icons.lock_rounded, color: AppTheme.gold, size: 20),
          ),
        ),
      ),
    );
  }
}

class _PlayOverlay extends StatelessWidget {
  const _PlayOverlay();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0x550B0F17),
      alignment: Alignment.center,
      child: Container(
        width: 44,
        height: 44,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: AppTheme.cyan,
        ),
        child: const Icon(Icons.play_arrow_rounded, color: AppTheme.background, size: 26),
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({required this.category});

  final String category;

  @override
  Widget build(BuildContext context) {
    final style = ChannelCategoryStyle.forCategory(category);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xCC0B0F17),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.white10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(style.icon, size: 10, color: AppTheme.cyan),
          const SizedBox(width: 4),
          Text(
            channelCategoryLabel(category),
            style: AppTheme.labelSmall.copyWith(color: AppTheme.textPrimary, fontSize: 9),
          ),
        ],
      ),
    );
  }
}

class _AccessPill extends StatelessWidget {
  const _AccessPill({
    required this.channel,
    required this.locked,
    this.compact = false,
  });

  final Channel channel;
  final bool locked;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final label = channelAccessLabel(channelPremium: channel.premium, locked: locked);
    final Color color;
    if (!channel.premium) {
      color = AppTheme.emerald;
    } else if (locked) {
      color = AppTheme.danger;
    } else {
      color = AppTheme.gold;
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 2.5 : 3.5,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: AppTheme.labelSmall.copyWith(
          color: color,
          fontSize: compact ? 8 : 9,
        ),
      ),
    );
  }
}
