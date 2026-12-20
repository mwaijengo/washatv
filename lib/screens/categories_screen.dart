import 'package:flutter/material.dart';

import '../constants/app_channel_categories.dart';
import '../models/channel.dart';
import '../theme/app_theme.dart';
import '../widgets/channel_card.dart';
import '../widgets/channel_category_style.dart';
import '../widgets/glass_panel.dart';
import '../widgets/section_header.dart';
import '../widgets/washa_app_bar.dart';

class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({
    super.key,
    required this.premium,
    required this.onOpenPlayer,
    required this.onOpenSubscription,
    required this.channels,
    this.channelImageCacheEpoch = 0,
  });

  final bool premium;
  final ValueChanged<Channel> onOpenPlayer;
  final VoidCallback onOpenSubscription;
  final List<Channel> channels;
  final int channelImageCacheEpoch;

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  final _searchCtrl = TextEditingController();
  String? selected;
  String query = '';
  String selectedCategory = 'All';

  static List<String> get categories => List<String>.from(kAppChannelCategories);

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    bool matchesQuery(String value) =>
        query.trim().isEmpty ||
        value.toLowerCase().contains(query.trim().toLowerCase());

    if (selected == null) {
      final visibleCategories = categories.where((c) {
        final byQuery = matchesQuery(c);
        final byFilter = selectedCategory == 'All' || selectedCategory == c;
        return byQuery && byFilter;
      }).toList();

      return CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          const SliverPadding(
            padding: EdgeInsets.fromLTRB(20, 14, 20, 0),
            sliver: SliverToBoxAdapter(child: WashaAppBar(showAvatar: false)),
          ),
          const SliverPadding(
            padding: EdgeInsets.fromLTRB(20, 18, 20, 0),
            sliver: SliverToBoxAdapter(
              child: SectionHeader(
                title: 'Aina za Channel',
                subtitle: 'Chagua kategoria unayopenda',
                icon: Icons.grid_view_rounded,
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            sliver: SliverToBoxAdapter(child: _searchAndFilter()),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 0.92,
              ),
              delegate: SliverChildBuilderDelegate((_, i) {
                final c = visibleCategories[i];
                final count = widget.channels.where((e) => e.category == c).length;
                final style = ChannelCategoryStyle.forCategory(c);
                return _CategoryTile(
                  category: c,
                  count: count,
                  style: style,
                  onTap: () {
                    _searchCtrl.clear();
                    setState(() {
                      selected = c;
                      selectedCategory = c;
                      query = '';
                    });
                  },
                );
              }, childCount: visibleCategories.length),
            ),
          ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 110)),
        ],
      );
    }

    final effectiveCategory = selectedCategory == 'All' ? selected : selectedCategory;
    final list = widget.channels.where((e) {
      final byCategory = e.category == effectiveCategory;
      final byQuery = matchesQuery(e.name) || matchesQuery(e.category);
      return byCategory && byQuery;
    }).toList();

    final style = ChannelCategoryStyle.forCategory(selected!);
    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 10, 20, 0),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                IconButton(
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() {
                      selected = null;
                      selectedCategory = 'All';
                      query = '';
                    });
                  },
                  icon: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.white07),
                    ),
                    child: const Icon(Icons.arrow_back_rounded, size: 20),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: SectionHeader(
                    title: categoryDisplayName(selected!),
                    subtitle: '${list.length} channeli',
                    icon: style.icon,
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
          sliver: SliverToBoxAdapter(child: _searchAndFilter()),
        ),
        if (list.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
            sliver: SliverToBoxAdapter(
              child: GlassPanel(
                radius: 18,
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    const Icon(Icons.tv_off_rounded, size: 34, color: AppTheme.textMuted),
                    const SizedBox(height: 10),
                    Text('Hakuna channel katika kategoria hii', style: AppTheme.titleMedium),
                  ],
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 0.78,
              ),
              delegate: SliverChildBuilderDelegate((_, i) {
                final c = list[i];
                return ChannelCard(
                  channel: c,
                  variant: ChannelCardVariant.grid,
                  index: i,
                  imageCacheEpoch: widget.channelImageCacheEpoch,
                  locked: c.premium && !widget.premium,
                  onTap: () => c.premium && !widget.premium
                      ? widget.onOpenSubscription()
                      : widget.onOpenPlayer(c),
                );
              }, childCount: list.length),
            ),
          ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 110)),
      ],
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
              items: <String>['All', ...categories]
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
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.category,
    required this.count,
    required this.style,
    required this.onTap,
  });

  final String category;
  final int count;
  final ChannelCategoryStyle style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppTheme.white07),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              return FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                  width: constraints.maxWidth,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            color: AppTheme.cyan,
                          ),
                          child: Icon(style.icon, size: 24, color: AppTheme.background),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          categoryDisplayName(category),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.titleMedium.copyWith(fontSize: 14, height: 1.15),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '$count',
                          style: AppTheme.displayMedium.copyWith(
                            fontSize: 26,
                            height: 1,
                            color: AppTheme.cyan,
                          ),
                        ),
                        Text(
                          'channeli',
                          maxLines: 1,
                          style: AppTheme.labelSmall.copyWith(fontSize: 10, height: 1.1),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
