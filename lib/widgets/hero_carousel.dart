import 'package:flutter/material.dart';

import '../models/hero_slide.dart';
import '../theme/app_theme.dart';
import '../utils/cache_bust_image_url.dart';

/// Clean, smooth hero carousel with crisp swipe transitions and auto-play bar.
class HeroCarousel extends StatefulWidget {
  const HeroCarousel({
    super.key,
    required this.slides,
    required this.currentIndex,
    required this.onIndexChanged,
    this.imageCacheEpoch = 0,
    this.autoPlayDuration = const Duration(seconds: 5),
  });

  final List<HeroSlide> slides;
  final int currentIndex;
  final ValueChanged<int> onIndexChanged;
  final int imageCacheEpoch;
  final Duration autoPlayDuration;

  @override
  State<HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<HeroCarousel> with SingleTickerProviderStateMixin {
  late PageController _pageController;
  late AnimationController _progressController;

  @override
  void initState() {
    super.initState();
    final initial = _clampIndex(widget.currentIndex);
    _pageController = PageController(
      viewportFraction: 0.92,
      initialPage: initial,
    );
    _progressController = AnimationController(vsync: this, duration: widget.autoPlayDuration);
    _restartProgress();
  }

  @override
  void didUpdateWidget(HeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.autoPlayDuration != oldWidget.autoPlayDuration) {
      _progressController.duration = widget.autoPlayDuration;
    }
    if (widget.currentIndex != oldWidget.currentIndex &&
        widget.currentIndex != _pageController.page?.round()) {
      _animateToPage(widget.currentIndex);
    } else if (widget.currentIndex != oldWidget.currentIndex) {
      _restartProgress();
    }
    if (widget.slides.length != oldWidget.slides.length) {
      final next = _clampIndex(widget.currentIndex);
      if (next != _pageController.page?.round()) {
        _animateToPage(next);
      }
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    _progressController.dispose();
    super.dispose();
  }

  int _clampIndex(int i) {
    if (widget.slides.isEmpty) return 0;
    return i.clamp(0, widget.slides.length - 1);
  }

  void _restartProgress() {
    if (widget.slides.length <= 1) return;
    _progressController.forward(from: 0);
  }

  Future<void> _animateToPage(int index) async {
    final target = _clampIndex(index);
    _restartProgress();
    if (!_pageController.hasClients) return;
    await _pageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
    );
  }

  void _onPageChanged(int index) {
    if (index != widget.currentIndex) {
      widget.onIndexChanged(index);
    }
    _restartProgress();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.slides.isEmpty) return const SizedBox.shrink();

    final count = widget.slides.length;
    final active = _clampIndex(widget.currentIndex);

    return Column(
      children: [
        SizedBox(
          height: 230,
          child: PageView.builder(
            controller: _pageController,
            itemCount: count,
            onPageChanged: _onPageChanged,
            physics: const BouncingScrollPhysics(),
            itemBuilder: (context, index) {
              final slide = widget.slides[index];
              final isActive = index == active;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: _CarouselCard(
                  slide: slide,
                  imageCacheEpoch: widget.imageCacheEpoch,
                  isActive: isActive,
                  progress: isActive ? _progressController : null,
                ),
              );
            },
          ),
        ),
        if (count > 1) ...[
          const SizedBox(height: 12),
          _CarouselIndicators(
            count: count,
            current: active,
            progress: _progressController,
            onTap: (i) {
              widget.onIndexChanged(i);
              _animateToPage(i);
            },
          ),
        ],
      ],
    );
  }
}

class _CarouselCard extends StatelessWidget {
  const _CarouselCard({
    required this.slide,
    required this.imageCacheEpoch,
    required this.isActive,
    this.progress,
  });

  final HeroSlide slide;
  final int imageCacheEpoch;
  final bool isActive;
  final AnimationController? progress;

  @override
  Widget build(BuildContext context) {
    final imageUrl = imageUrlWithCacheEpoch(slide.imageUrl, imageCacheEpoch);

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.network(
            imageUrl,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            width: double.infinity,
            height: double.infinity,
            alignment: Alignment.center,
            key: ValueKey('${slide.id}|$imageCacheEpoch|$imageUrl'),
            loadingBuilder: (_, child, p) {
              if (p == null) return child;
              return Container(
                color: AppTheme.surface,
                child: const Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyan),
                  ),
                ),
              );
            },
            errorBuilder: (_, _, _) => Container(
              color: AppTheme.surface,
              alignment: Alignment.center,
              child: const Icon(Icons.broken_image_outlined, size: 36, color: AppTheme.textMuted),
            ),
          ),
          const Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 130,
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: AppTheme.heroOverlay),
            ),
          ),
          if (progress != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AnimatedBuilder(
                animation: progress!,
                builder: (_, _) => LinearProgressIndicator(
                  value: progress!.value,
                  minHeight: 2.5,
                  backgroundColor: AppTheme.white07,
                  valueColor: const AlwaysStoppedAnimation(AppTheme.cyan),
                ),
              ),
            ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isActive ? AppTheme.cyan.withValues(alpha: 0.45) : AppTheme.white07,
                  width: 1,
                ),
              ),
            ),
          ),
          Positioned(
            left: 18,
            right: 18,
            bottom: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (slide.premium) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.gold,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.diamond_rounded, size: 11, color: AppTheme.background),
                        const SizedBox(width: 4),
                        Text(
                          'PREMIUM',
                          style: AppTheme.labelSmall.copyWith(color: AppTheme.background, fontSize: 9),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  slide.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.displayMedium.copyWith(fontSize: 22),
                ),
                if (slide.subtitle.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    slide.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.bodyMedium.copyWith(
                      fontSize: 13,
                      color: AppTheme.textPrimary.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CarouselIndicators extends StatelessWidget {
  const _CarouselIndicators({
    required this.count,
    required this.current,
    required this.progress,
    required this.onTap,
  });

  final int count;
  final int current;
  final AnimationController progress;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppTheme.white07),
            ),
            child: Text(
              '${current + 1}/$count',
              style: AppTheme.labelSmall.copyWith(color: AppTheme.cyan, fontSize: 10),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Row(
              children: List.generate(count, (i) {
                final active = i == current;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => onTap(i),
                    child: Container(
                      margin: EdgeInsets.only(right: i < count - 1 ? 6 : 0),
                      height: 3.5,
                      child: active
                          ? AnimatedBuilder(
                              animation: progress,
                              builder: (_, _) => ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Container(color: AppTheme.white10),
                                    FractionallySizedBox(
                                      widthFactor: progress.value.clamp(0.01, 1.0),
                                      alignment: Alignment.centerLeft,
                                      child: const ColoredBox(color: AppTheme.cyan),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : Container(
                              decoration: BoxDecoration(
                                color: AppTheme.white14,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}
