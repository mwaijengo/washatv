import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class NoInternetModal extends StatefulWidget {
  const NoInternetModal({
    super.key,
    required this.onRetry,
    this.isRetrying = false,
  });

  final VoidCallback onRetry;
  final bool isRetrying;

  @override
  State<NoInternetModal> createState() => _NoInternetModalState();
}

class _NoInternetModalState extends State<NoInternetModal> {
  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xE60B0F17),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxWidth: 380),
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: AppTheme.white10),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppTheme.surfaceElevated,
                    border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.4), width: 1.5),
                  ),
                  child: Icon(
                    widget.isRetrying ? Icons.sync_rounded : Icons.wifi_off_rounded,
                    size: 32,
                    color: AppTheme.cyan,
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  'Hakuna Internet',
                  textAlign: TextAlign.center,
                  style: AppTheme.displayMedium.copyWith(fontSize: 22),
                ),
                const SizedBox(height: 10),
                Text(
                  'Hakikisha umewasha data\nna una MB katika kifaa chako.',
                  textAlign: TextAlign.center,
                  style: AppTheme.bodyMedium.copyWith(fontSize: 14),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.white07),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.info_outline_rounded, size: 14, color: AppTheme.cyan),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          'Ahsante kwa uvumilivu wako!',
                          style: AppTheme.bodyMedium.copyWith(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: widget.isRetrying ? null : widget.onRetry,
                    icon: widget.isRetrying
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.background,
                            ),
                          )
                        : const Icon(Icons.refresh_rounded, size: 20),
                    label: Text(widget.isRetrying ? 'Inaunganisha…' : 'Jaribu Tena'),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: widget.isRetrying ? AppTheme.amber : AppTheme.textMuted,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      widget.isRetrying ? 'Inatafuta muunganiko…' : 'Haijaunganishwa',
                      style: AppTheme.labelSmall.copyWith(
                        fontSize: 11,
                        color: widget.isRetrying ? AppTheme.amber : AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
