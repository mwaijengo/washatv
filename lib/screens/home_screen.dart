import 'package:flutter/material.dart';

import '../constants/app_channel_categories.dart';
import '../models/app_user_settings.dart';
import '../models/channel.dart';
import '../models/hero_slide.dart';
import '../theme/app_theme.dart';
import '../widgets/channel_flex_grid.dart';
import '../widgets/channel_row.dart';
import '../widgets/glass_panel.dart';
import '../widgets/gradient_button.dart';
import '../widgets/hero_carousel.dart';
import '../widgets/section_header.dart';
import '../widgets/washa_app_bar.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.carouselIndex,
    required this.onCarouselDot,
    required this.onOpenPlayer,
    required this.onOpenSubscription,
    required this.premium,
    required this.channels,
    required this.slides,
    this.carouselConfigVersion = 0,
    this.displayName,
    this.channelDisplay = ChannelDisplayStyle.scroll,
  });

  final int carouselIndex;
  final ValueChanged<int> onCarouselDot;
  final ValueChanged<Channel> onOpenPlayer;
  final VoidCallback onOpenSubscription;
  final bool premium;
  final List<Channel> channels;
  final List<HeroSlide> slides;
  final int carouselConfigVersion;
  final String? displayName;
  final ChannelDisplayStyle channelDisplay;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _searchCtrl = TextEditingController();
  String query = '';
  String selectedCategory = 'All';

  List<String> get categories => ['All', ...kAppChannelCategories];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    bool matches(Channel c) {
      final byCategory = selectedCategory == 'All' || c.category == selectedCategory;
      final q = query.trim().toLowerCase();
      final byQuery = q.isEmpty || c.name.toLowerCase().contains(q) || c.category.toLowerCase().contains(q);
      return byCategory && byQuery;
    }

    final free = widget.channels.where((e) => !e.premium && matches(e)).toList();
    final premiumChannels = widget.channels.where((e) => e.premium && matches(e)).toList();
    final slideCount = widget.slides.length;
    final hasFilter = query.trim().isNotEmpty || selectedCategory != 'All';

    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          sliver: SliverToBoxAdapter(
            child: WashaAppBar(
              displayName: widget.displayName,
              premium: widget.premium,
            ),
          ),
        ),
        if (slideCount > 0)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(0, 16, 0, 0),
            sliver: SliverToBoxAdapter(
              child: HeroCarousel(
                slides: widget.slides,
                currentIndex: widget.carouselIndex,
                onIndexChanged: widget.onCarouselDot,
                imageCacheEpoch: widget.carouselConfigVersion,
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          sliver: SliverToBoxAdapter(child: _searchAndFilter()),
        ),
        if (hasFilter && free.isEmpty && premiumChannels.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
            sliver: SliverToBoxAdapter(child: _emptyFilterState()),
          )
        else ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
            sliver: SliverToBoxAdapter(
              child: SectionHeader(
                title: kSectionFreeChannelsTitle,
                subtitle: '${free.length} channeli za bure',
                icon: Icons.tv_rounded,
                accentColor: AppTheme.cyan,
              ),
            ),
          ),
          _freeChannelsSection(free),
          if (!widget.premium)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              sliver: SliverToBoxAdapter(child: _premiumCta()),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
            sliver: SliverToBoxAdapter(
              child: SectionHeader(
                title: kSectionPremiumChannelsTitle,
                subtitle: '${premiumChannels.length} channeli za premium',
                icon: Icons.diamond_rounded,
                accentColor: AppTheme.gold,
              ),
            ),
          ),
          _premiumChannelsSection(premiumChannels, free.length),
        ],
        const SliverPadding(padding: EdgeInsets.only(bottom: 110)),
      ],
    );
  }

  Widget _emptyFilterState() {
    return GlassPanel(
      radius: 18,
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          const Icon(Icons.search_off_rounded, size: 36, color: AppTheme.textMuted),
          const SizedBox(height: 10),
          Text('Hakuna channel iliyopatikana', style: AppTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Jaribu jina lingine au ondoa kichujio.',
            textAlign: TextAlign.center,
            style: AppTheme.bodyMedium.copyWith(fontSize: 13),
          ),
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: () {
              _searchCtrl.clear();
              setState(() {
                query = '';
                selectedCategory = 'All';
              });
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.cyan,
              side: const BorderSide(color: AppTheme.white14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Onyesha zote'),
          ),
        ],
      ),
    );
  }

  Widget _searchAndFilter() {
    return Row(
      children: [
        Expanded(
          flex: 7,
          child: GlassPanel(
            radius: 14,
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => query = v),
              style: AppTheme.titleMedium.copyWith(fontSize: 14),
              decoration: InputDecoration(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                border: InputBorder.none,
                hintText: 'Tafuta channel...',
                hintStyle: AppTheme.bodyMedium.copyWith(fontSize: 13),
                prefixIcon: const Icon(Icons.search_rounded, color: AppTheme.cyan, size: 20),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, color: AppTheme.textMuted, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => query = '');
                        },
                      ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 5,
          child: GlassPanel(
            radius: 14,
            child: DropdownButtonFormField<String>(
              initialValue: selectedCategory,
              isExpanded: true,
              dropdownColor: AppTheme.surfaceElevated,
              icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppTheme.cyan),
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                border: InputBorder.none,
              ),
              items: categories
                  .map(
                    (c) => DropdownMenuItem<String>(
                      value: c,
                      child: Text(
                        categoryDisplayName(c),
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.titleMedium.copyWith(fontSize: 13),
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v == null) return;
                setState(() => selectedCategory = v);
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _premiumCta() {
    return GlassPanel(
      radius: 18,
      glow: true,
      glowColor: AppTheme.gold,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: AppTheme.gold,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.diamond_rounded, color: AppTheme.background, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Fungua Channel Zote', style: AppTheme.titleLarge.copyWith(fontSize: 16)),
                const SizedBox(height: 2),
                Text(
                  'Tazama channeli zote za premium HD',
                  style: AppTheme.bodyMedium.copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          GradientButton(
            label: 'Fungua',
            style: GradientButtonStyle.premium,
            onPressed: widget.onOpenSubscription,
            height: 40,
          ),
        ],
      ),
    );
  }

  void _onChannelTap(Channel c) {
    if (c.premium && !widget.premium) {
      widget.onOpenSubscription();
    } else {
      widget.onOpenPlayer(c);
    }
  }

  Widget _freeChannelsSection(List<Channel> free) {
    if (widget.channelDisplay == ChannelDisplayStyle.grid) {
      return ChannelFlexGridSliver(
        channels: free,
        startIndex: 0,
        imageCacheEpoch: widget.carouselConfigVersion,
        lockedFor: (c) => c.premium && !widget.premium,
        onTap: _onChannelTap,
        childAspectRatio: 0.78,
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.only(top: 10),
      sliver: SliverToBoxAdapter(
        child: ChannelRow(
          channels: free,
          startIndex: 0,
          height: 224,
          imageCacheEpoch: widget.carouselConfigVersion,
          lockedFor: (c) => c.premium && !widget.premium,
          onTap: _onChannelTap,
        ),
      ),
    );
  }

  Widget _premiumChannelsSection(List<Channel> premiumChannels, int startIndex) {
    return ChannelFlexGridSliver(
      channels: premiumChannels,
      startIndex: startIndex,
      imageCacheEpoch: widget.carouselConfigVersion,
      lockedFor: (c) => c.premium && !widget.premium,
      onTap: _onChannelTap,
      childAspectRatio: 0.78,
      premiumSection: true,
    );
  }
}
