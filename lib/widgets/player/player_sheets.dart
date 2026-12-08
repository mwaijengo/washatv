import 'package:flutter/material.dart';

import '../../constants/app_channel_categories.dart';
import '../../models/channel.dart';
import '../../player/player_theme.dart';
import 'player_chrome.dart';

const _sheetBarrier = Color(0x8C06122A);

Future<T?> _showSheet<T>(BuildContext context, WidgetBuilder builder) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: _sheetBarrier,
    builder: builder,
  );
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 42,
        height: 5,
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}

/// Shared shell for the small option pickers (language, quality).
class _OptionSheet extends StatelessWidget {
  const _OptionSheet({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.options,
    required this.selected,
    this.labelFor,
    this.hintFor,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final List<String> options;
  final String selected;
  final String Function(String value)? labelFor;
  final String? Function(String value)? hintFor;

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;
    return SafeArea(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Container(
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(20, 10, 20, 16 + MediaQuery.paddingOf(context).bottom),
            decoration: const BoxDecoration(
              color: PlayerColors.bg,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _SheetHandle(),
                  Text(title, style: PlayerTheme.heading(19)),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: PlayerTheme.body(12, color: PlayerColors.textHint, weight: FontWeight.w600),
                  ),
                  const SizedBox(height: 16),
                  for (final value in options) _option(context, value),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _option(BuildContext context, String value) {
    final active = value == selected;
    final hint = hintFor?.call(value);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => Navigator.of(context).pop(value),
          borderRadius: BorderRadius.circular(16),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: active ? PlayerColors.accent.withValues(alpha: 0.10) : PlayerColors.section,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: active ? PlayerColors.accent.withValues(alpha: 0.45) : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                Icon(icon, color: active ? PlayerColors.accent : PlayerColors.textSecondary, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Row(
                    children: [
                      Text(
                        labelFor?.call(value) ?? value,
                        style: PlayerTheme.body(15, color: PlayerColors.textPrimary, weight: FontWeight.w700),
                      ),
                      if (hint != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          hint,
                          style: PlayerTheme.body(11, color: PlayerColors.textHint, weight: FontWeight.w600),
                        ),
                      ],
                    ],
                  ),
                ),
                if (active)
                  const Icon(Icons.check_circle_rounded, color: PlayerColors.accent, size: 22)
                else
                  Icon(Icons.circle_outlined, color: PlayerColors.textHint.withValues(alpha: 0.5), size: 22),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Audio language picker — Kiswahili / English.
abstract final class LanguagePickerSheet {
  static const labels = <String, String>{'sw': 'Kiswahili', 'en': 'English'};

  static Future<String?> show(
    BuildContext context, {
    required List<String> languages,
    required String selected,
  }) {
    return _showSheet<String>(
      context,
      (_) => _OptionSheet(
        title: 'Badili Lugha',
        subtitle: 'Kiswahili au English pekee',
        icon: Icons.translate_rounded,
        options: languages,
        selected: selected,
        labelFor: (code) => labels[code] ?? code.toUpperCase(),
      ),
    );
  }
}

/// Stream quality picker — values come from the loaded manifest.
abstract final class QualityPickerSheet {
  static Future<String?> show(
    BuildContext context, {
    required List<String> qualities,
    required String selected,
    required String defaultQuality,
  }) {
    return _showSheet<String>(
      context,
      (_) => _OptionSheet(
        title: 'Badili Ubora',
        subtitle: 'Ubora wa chini unafungua haraka na unatumia data kidogo. '
            'Chagua juu ukitaka picha kali zaidi.',
        icon: Icons.high_quality_rounded,
        options: qualities,
        selected: selected,
        hintFor: (q) => q == defaultQuality ? 'chaguo-msingi' : null,
      ),
    );
  }
}

/// In-player live channel switcher. Premium channels stay locked until the
/// viewer is subscribed.
class ChannelSwitcherSheet extends StatefulWidget {
  const ChannelSwitcherSheet({
    super.key,
    required this.channels,
    required this.currentId,
    required this.premium,
    required this.onPick,
  });

  final List<Channel> channels;
  final int? currentId;
  final bool premium;
  final ValueChanged<Channel> onPick;

  static Future<void> show(
    BuildContext context, {
    required List<Channel> channels,
    required int? currentId,
    required bool premium,
    required ValueChanged<Channel> onPick,
  }) {
    return _showSheet<void>(
      context,
      (_) => ChannelSwitcherSheet(
        channels: channels,
        currentId: currentId,
        premium: premium,
        onPick: onPick,
      ),
    );
  }

  @override
  State<ChannelSwitcherSheet> createState() => _ChannelSwitcherSheetState();
}

class _ChannelSwitcherSheetState extends State<ChannelSwitcherSheet> {
  static const _all = 'All';
  static const _categoryIcons = <String, IconData>{
    _all: Icons.grid_view_rounded,
    'Sports': Icons.sports_soccer_rounded,
    'Movies': Icons.theater_comedy_rounded,
    'News': Icons.newspaper_rounded,
    'Trending': Icons.trending_up_rounded,
    'Kids': Icons.animation_rounded,
    'Wildlife': Icons.pets_rounded,
  };

  String _category = _all;

  Channel? get _current {
    for (final c in widget.channels) {
      if (c.id == widget.currentId) return c;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.channels
        .where((c) => c.hasStream && (_category == _all || c.category == _category))
        .toList();
    final current = _current;
    final categories = [_all, ...kAppChannelCategories];

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.78),
      padding: const EdgeInsets.only(top: 10, bottom: 16),
      decoration: const BoxDecoration(
        color: PlayerColors.bg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _SheetHandle(),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Badili Chaneli', style: PlayerTheme.heading(19)),
                      Text(
                        '${widget.channels.length} chaneli za moja kwa moja',
                        style: PlayerTheme.body(11, color: PlayerColors.textHint, weight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: PlayerColors.accent.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const PulseDot(size: 7),
                      const SizedBox(width: 6),
                      Text(
                        'LIVE',
                        style: PlayerTheme.body(11, color: PlayerColors.accent, weight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (current != null) _nowPlaying(current),
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: categories.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) => _categoryChip(categories[i]),
            ),
          ),
          const SizedBox(height: 10),
          Flexible(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shrinkWrap: true,
              itemCount: list.length,
              separatorBuilder: (_, _) => const SizedBox(height: 9),
              itemBuilder: (_, i) => _channelRow(context, list[i]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _nowPlaying(Channel current) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: PlayerColors.section, borderRadius: BorderRadius.circular(20)),
        child: Row(
          children: [
            SizedBox(
              width: 96,
              height: 58,
              child: Stack(
                children: [
                  ChannelArt(
                    channel: current,
                    width: 96,
                    height: 58,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  const Positioned(top: 6, left: 6, child: LiveBadge('● LIVE')),
                  const Positioned(bottom: 6, right: 7, child: Equalizer(color: Colors.white, height: 13)),
                ],
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'UNATAZAMA SASA',
                    style: PlayerTheme.body(10, color: PlayerColors.accent, weight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    current.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PlayerTheme.body(15, color: PlayerColors.textPrimary, weight: FontWeight.w800),
                  ),
                  Text(
                    categoryDisplayName(current.category),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PlayerTheme.body(11.5, color: PlayerColors.textHint),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _categoryChip(String category) {
    final active = category == _category;
    final color = active ? PlayerColors.onAccent : PlayerColors.textSecondary;
    return GestureDetector(
      onTap: () => setState(() => _category = category),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? PlayerColors.accent : PlayerColors.section,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_categoryIcons[category] ?? Icons.live_tv_rounded, size: 15, color: color),
            const SizedBox(width: 5),
            Text(
              categoryDisplayName(category),
              style: PlayerTheme.body(12, color: color, weight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }

  Widget _channelRow(BuildContext context, Channel c) {
    final current = c.id == widget.currentId;
    final locked = c.premium && !widget.premium;
    return GestureDetector(
      onTap: () {
        Navigator.of(context).pop();
        if (!current) widget.onPick(c);
      },
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: current ? PlayerColors.accent.withValues(alpha: 0.07) : PlayerColors.section,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: current ? PlayerColors.accent.withValues(alpha: 0.35) : Colors.transparent,
            width: 1.5,
          ),
        ),
        child: Row(
          children: [
            ChannelArt(
              channel: c,
              width: 78,
              height: 52,
              borderRadius: BorderRadius.circular(13),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          c.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PlayerTheme.body(14.5, color: PlayerColors.textPrimary, weight: FontWeight.w700),
                        ),
                      ),
                      if (c.premium) ...[
                        const SizedBox(width: 7),
                        PremiumChannelBadge(unlocked: widget.premium),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    categoryDisplayName(c.category),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PlayerTheme.body(11.5, color: PlayerColors.textHint),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (current)
              const Equalizer(height: 16)
            else if (locked)
              _trailingIcon(Icons.lock_rounded, Colors.white)
            else
              _trailingIcon(Icons.play_arrow_rounded, PlayerColors.accent),
          ],
        ),
      ),
    );
  }

  Widget _trailingIcon(IconData icon, Color color) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(icon, color: color, size: 18),
    );
  }
}
