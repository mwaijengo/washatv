import 'package:flutter/material.dart';

import '../../models/channel.dart';
import '../../player/player_theme.dart';

class LiveBadge extends StatelessWidget {
  const LiveBadge(
    this.text, {
    super.key,
    this.color = PlayerColors.accent,
    this.textColor = PlayerColors.onAccent,
    this.icon,
  });

  final String text;
  final Color color;
  final Color textColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: textColor),
            const SizedBox(width: 3),
          ],
          Text(text, style: PlayerTheme.body(9.5, color: textColor, weight: FontWeight.w800)),
        ],
      ),
    );
  }
}

class PremiumChannelBadge extends StatelessWidget {
  const PremiumChannelBadge({super.key, required this.unlocked});

  final bool unlocked;

  @override
  Widget build(BuildContext context) {
    if (unlocked) {
      return const LiveBadge('Imelipiwa', icon: Icons.verified_rounded);
    }
    return const LiveBadge('PREMIUM');
  }
}

class PulseDot extends StatefulWidget {
  const PulseDot({super.key, this.color = PlayerColors.accent, this.size = 8});

  final Color color;
  final double size;

  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))
        ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: 0.5, end: 1.0).animate(_c),
      child: ScaleTransition(
        scale: Tween(begin: 0.85, end: 1.15).animate(_c),
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

class Equalizer extends StatefulWidget {
  const Equalizer({super.key, this.color = PlayerColors.accent, this.height = 16});

  final Color color;
  final double height;

  @override
  State<Equalizer> createState() => _EqualizerState();
}

class _EqualizerState extends State<Equalizer> with TickerProviderStateMixin {
  late final List<AnimationController> _cs = List.generate(
    3,
    (i) => AnimationController(vsync: this, duration: const Duration(milliseconds: 800))
      ..repeat(reverse: true)
      ..value = i * 0.25,
  );

  @override
  void dispose() {
    for (final c in _cs) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: List.generate(3, (i) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1.2),
          child: AnimatedBuilder(
            animation: _cs[i],
            builder: (_, _) => Container(
              width: 3.2,
              height: widget.height * (0.35 + 0.65 * _cs[i].value),
              decoration: BoxDecoration(
                color: widget.color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class ChannelArt extends StatelessWidget {
  const ChannelArt({
    super.key,
    required this.channel,
    this.width,
    this.height,
    this.borderRadius = BorderRadius.zero,
    this.fit = BoxFit.cover,
  });

  final Channel channel;
  final double? width;
  final double? height;
  final BorderRadius borderRadius;
  final BoxFit fit;

  static const _gradient = LinearGradient(
    colors: [Color(0xFF12182B), Color(0xFF1D2A4A)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: borderRadius,
      child: SizedBox(
        width: width,
        height: height,
        child: channel.imageUrl.isEmpty
            ? _fallback(Center(
                child: Text(
                  channel.name.isEmpty
                      ? '?'
                      : channel.name.substring(0, channel.name.length.clamp(0, 2)).toUpperCase(),
                  style: PlayerTheme.body(16, color: Colors.white, weight: FontWeight.w800),
                ),
              ))
            : Image.network(
                channel.imageUrl,
                width: width,
                height: height,
                fit: fit,
                gaplessPlayback: true,
                loadingBuilder: (_, child, progress) =>
                    progress == null ? child : _fallback(null),
                errorBuilder: (_, _, _) => _fallback(
                  const Center(child: Icon(Icons.tv_rounded, color: Colors.white70)),
                ),
              ),
      ),
    );
  }

  Widget _fallback(Widget? child) =>
      DecoratedBox(decoration: const BoxDecoration(gradient: _gradient), child: child);
}
