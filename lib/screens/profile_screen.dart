import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/app_user_settings.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_panel.dart';
import '../widgets/gradient_button.dart';
import '../widgets/section_header.dart';
import '../widgets/washa_app_bar.dart';
import 'settings_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.premium,
    required this.userName,
    required this.deviceId,
    required this.endDate,
    required this.planLabel,
    required this.accessSource,
    required this.supportWhatsapp,
    required this.onOpenSubscription,
    this.initialShowSettings = false,
    this.settingsBusy = false,
    this.onSaveAndRefreshSettings,
    this.onUpdateData,
    this.onClearCaches,
    this.onCheckPayment,
  });

  final bool premium;
  final String userName;
  final String deviceId;
  final DateTime? endDate;
  final String planLabel;
  final String accessSource;
  final String supportWhatsapp;
  final VoidCallback onOpenSubscription;
  final bool initialShowSettings;
  final bool settingsBusy;
  final Future<void> Function(AppUserSettings settings)? onSaveAndRefreshSettings;
  final Future<void> Function(AppUserSettings settings)? onUpdateData;
  final Future<void> Function()? onClearCaches;
  final Future<String> Function()? onCheckPayment;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late bool _showSettings;

  @override
  void initState() {
    super.initState();
    _showSettings = widget.initialShowSettings;
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialShowSettings && !oldWidget.initialShowSettings) {
      _showSettings = true;
    }
  }

  bool get premium => widget.premium;
  String get userName => widget.userName;
  String get deviceId => widget.deviceId;
  DateTime? get endDate => widget.endDate;
  String get planLabel => widget.planLabel;
  String get accessSource => widget.accessSource;
  String get supportWhatsapp => widget.supportWhatsapp;
  VoidCallback get onOpenSubscription => widget.onOpenSubscription;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final diff = endDate?.difference(now) ?? Duration.zero;
    final initials = _initials(userName);

    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          sliver: SliverToBoxAdapter(
            child: WashaAppBar(
              displayName: userName,
              premium: premium,
              showAvatar: false,
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          sliver: SliverToBoxAdapter(child: _accountSectionSwitcher()),
        ),
        if (_showSettings)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            sliver: SliverToBoxAdapter(
              child: SettingsScreen(
                embedded: true,
                premium: premium,
                busy: widget.settingsBusy,
                onSaveAndRefresh: widget.onSaveAndRefreshSettings ?? (_) async {},
                onUpdateData: widget.onUpdateData ?? (_) async {},
                onClearCaches: widget.onClearCaches ?? () async {},
                onCheckPayment: widget.onCheckPayment ?? () async => '',
              ),
            ),
          )
        else ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            sliver: SliverToBoxAdapter(child: _profileHero(initials)),
          ),
          if (!premium)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              sliver: SliverToBoxAdapter(child: _premiumUpsell(context)),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            sliver: SliverToBoxAdapter(child: _countdownCard(diff)),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            sliver: SliverToBoxAdapter(child: _whatsappCard(context)),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            sliver: SliverToBoxAdapter(child: _subscriptionCard()),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            sliver: SliverToBoxAdapter(child: _settingsShortcutCard()),
          ),
        ],
        const SliverPadding(padding: EdgeInsets.only(bottom: 110)),
      ],
    );
  }

  Widget _accountSectionSwitcher() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.white07),
      ),
      child: Row(
        children: [
          _subTabButton(
            label: 'Akaunti',
            icon: Icons.person_rounded,
            active: !_showSettings,
            onTap: () => setState(() => _showSettings = false),
          ),
          const SizedBox(width: 4),
          _subTabButton(
            label: 'Mipangilio',
            icon: Icons.settings_rounded,
            active: _showSettings,
            onTap: () => setState(() => _showSettings = true),
          ),
        ],
      ),
    );
  }

  Widget _subTabButton({
    required String label,
    required IconData icon,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: active ? AppTheme.cyan : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: active ? AppTheme.background : AppTheme.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: AppTheme.labelSmall.copyWith(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: active ? AppTheme.background : AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _settingsShortcutCard() {
    return GlassPanel(
      radius: 18,
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: () => setState(() => _showSettings = true),
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppTheme.cyan.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.3)),
                ),
                child: const Icon(Icons.tune_rounded, color: AppTheme.cyan, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Mipangilio ya App', style: AppTheme.titleMedium),
                    Text(
                      'Ubora wa video, zoom, data saver, cache na malipo',
                      style: AppTheme.bodyMedium.copyWith(fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppTheme.textSecondary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _profileHero(String initials) {
    final ringColor = premium ? AppTheme.gold : AppTheme.cyan;
    return GlassPanel(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
      child: Column(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 92,
                height: 92,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTheme.surfaceElevated,
                  border: Border.all(color: ringColor, width: 2.5),
                ),
                child: Center(
                  child: Text(
                    initials,
                    style: AppTheme.displayMedium.copyWith(fontSize: 28),
                  ),
                ),
              ),
              Positioned(
                bottom: 0,
                right: 0,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppTheme.background, width: 2),
                  ),
                  child: Icon(
                    premium ? Icons.verified_rounded : Icons.person_rounded,
                    size: 16,
                    color: premium ? AppTheme.gold : AppTheme.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(userName, style: AppTheme.displayMedium.copyWith(fontSize: 22)),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              _statusChip(premium ? 'PREMIUM' : 'FREE', premium),
              _deviceIdChip(),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusChip(String label, bool isPremium) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: isPremium ? AppTheme.gold : AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: isPremium ? AppTheme.gold : AppTheme.white10),
      ),
      child: Text(
        label,
        style: AppTheme.labelSmall.copyWith(
          color: isPremium ? AppTheme.background : AppTheme.textSecondary,
          fontSize: 10.5,
        ),
      ),
    );
  }

  Widget _deviceIdChip() {
    return Builder(
      builder: (context) => Material(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: deviceId.trim().isEmpty ? null : () => _copyDeviceId(context),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.white10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.smartphone_rounded, size: 13, color: AppTheme.cyan),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 130),
                  child: Text(
                    deviceId.trim().isEmpty ? '—' : deviceId,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.labelSmall.copyWith(fontSize: 10, color: AppTheme.textSecondary),
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.copy_rounded, size: 12, color: AppTheme.cyan),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _premiumUpsell(BuildContext context) {
    return GlassPanel(
      radius: 20,
      glow: true,
      glowColor: AppTheme.gold,
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: AppTheme.gold,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.diamond_rounded, color: AppTheme.background, size: 26),
          ),
          const SizedBox(height: 12),
          Text('Fungua Channel Zote', style: AppTheme.titleLarge.copyWith(fontSize: 18)),
          const SizedBox(height: 4),
          Text('Tazama channeli zote za HD bila kikomo', style: AppTheme.bodyMedium),
          const SizedBox(height: 14),
          GradientButton(
            label: 'Fungua Sasa',
            style: GradientButtonStyle.premium,
            expanded: true,
            onPressed: onOpenSubscription,
          ),
        ],
      ),
    );
  }

  Widget _countdownCard(Duration diff) {
    return GlassPanel(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(
            title: 'Muda Uliosalia',
            icon: Icons.hourglass_top_rounded,
            accentColor: AppTheme.cyan,
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _count('Siku', premium ? diff.inDays : -1),
              _count('Masaa', premium ? diff.inHours % 24 : -1),
              _count('Dakika', premium ? diff.inMinutes % 60 : -1),
              _count('Sek', premium ? diff.inSeconds % 60 : -1),
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              premium ? _expiryText(endDate) : 'Huna usajili',
              style: AppTheme.bodyMedium.copyWith(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _whatsappCard(BuildContext context) {
    return GlassPanel(
      radius: 18,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.white10),
            ),
            child: const Icon(Icons.chat_rounded, color: AppTheme.emerald, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('WhatsApp', style: AppTheme.titleMedium),
                Text(
                  supportWhatsapp.trim().isEmpty ? 'Hakuna namba bado' : supportWhatsapp.trim(),
                  style: AppTheme.bodyMedium.copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
          GradientButton(
            label: 'Chat',
            onPressed: _whatsappDigits(supportWhatsapp).isEmpty
                ? null
                : () => launchProfileWhatsapp(supportWhatsapp),
            height: 38,
          ),
        ],
      ),
    );
  }

  Widget _subscriptionCard() {
    return GlassPanel(
      radius: 18,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Usajili', style: AppTheme.titleLarge),
          const SizedBox(height: 12),
          if (premium)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.gold.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.verified_rounded, color: AppTheme.gold, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'PREMIUM IMETHIBITISHWA',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.labelSmall.copyWith(color: AppTheme.gold, fontSize: 10.5),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    planLabel.isNotEmpty ? 'Mpango: $planLabel' : 'Mpango: Premium',
                    style: AppTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(_accessSourceLabel(accessSource), style: AppTheme.bodyMedium.copyWith(fontSize: 12)),
                  const SizedBox(height: 4),
                  Text(_expiryText(endDate), style: AppTheme.bodyMedium.copyWith(fontSize: 12)),
                ],
              ),
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.white07),
              ),
              child: Center(
                child: Text('Akaunti ya Bure', style: AppTheme.titleMedium),
              ),
            ),
        ],
      ),
    );
  }

  Widget _count(String label, int v) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 3),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.white07),
        ),
        child: Column(
          children: [
            Text(
              v < 0 ? '--' : v.toString().padLeft(2, '0'),
              style: AppTheme.displayMedium.copyWith(fontSize: 20),
            ),
            const SizedBox(height: 2),
            Text(label, style: AppTheme.labelSmall.copyWith(fontSize: 9.5)),
          ],
        ),
      ),
    );
  }

  String _expiryText(DateTime? e) {
    if (e == null) return 'Muda uliosalia unaonyeshwa hapo juu';
    return 'Inaisha: ${e.day}/${e.month}/${e.year} ${e.hour.toString().padLeft(2, '0')}:${e.minute.toString().padLeft(2, '0')}';
  }

  String _accessSourceLabel(String source) {
    return switch (source) {
      'admin' => 'Ufikiaji uliotolewa na msimamizi',
      'payment' => 'Malipo yaliyothibitishwa',
      'legacy' => 'Usajili wa premium',
      _ => 'Akaunti ya premium',
    };
  }

  String _initials(String n) {
    final p = n.trim().split(RegExp(r'\s+'));
    if (p.isEmpty || p.first.isEmpty) return 'MT';
    if (p.length == 1) return p.first.substring(0, p.first.length.clamp(1, 2)).toUpperCase();
    return '${p.first[0]}${p.last[0]}'.toUpperCase();
  }

  void _copyDeviceId(BuildContext context) {
    final id = deviceId.trim();
    if (id.isEmpty) return;
    Clipboard.setData(ClipboardData(text: id));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Device ID imenakiliwa: $id')),
    );
  }
}

String _whatsappDigits(String raw) => raw.replaceAll(RegExp(r'\D'), '');

Future<void> launchProfileWhatsapp(String raw) async {
  final d = _whatsappDigits(raw);
  if (d.isEmpty) return;
  final uri = Uri.parse('https://wa.me/$d');
  if (await canLaunchUrl(uri)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
