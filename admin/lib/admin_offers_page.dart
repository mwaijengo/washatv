import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'admin_auth.dart';
import 'admin_colors.dart';
import 'admin_currency.dart';
import 'admin_models.dart';
import 'admin_ui.dart';

/// Complete Admin Offers management page:
/// - Create free watching channels offers or price discount offers
/// - Set offer title, plan & price, offer expiry date/time, max claims, offer period (hours/days/weeks)
/// - Publish / Unpublish, Edit, View Claims, Delete
class AdminOffersPage extends StatefulWidget {
  const AdminOffersPage({
    super.key,
    required this.auth,
    required this.pricing,
    required this.onToast,
    this.onUnauthorized,
  });

  final AdminAuth auth;
  final Map<String, PricingPlan> pricing;
  final void Function(String message, {bool isError, bool isInfo}) onToast;
  final VoidCallback? onUnauthorized;

  @override
  State<AdminOffersPage> createState() => _AdminOffersPageState();
}

class _AdminOffersPageState extends State<AdminOffersPage> {
  List<AdminOffer> _offers = const [];
  bool _loading = true;
  String? _error;
  String _filter = 'all'; // all | live | draft | ended
  final Set<String> _busyIds = {};

  @override
  void initState() {
    super.initState();
    unawaited(_loadOffers());
  }

  Future<void> _loadOffers({bool silent = false}) async {
    if (!widget.auth.hasSession) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res = await http
          .get(
            Uri.parse('${widget.auth.apiBase}/api/v1/admin/offers'),
            headers: widget.auth.headers(),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 401) {
        widget.onUnauthorized?.call();
        return;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('HTTP ${res.statusCode}');
      }
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      final raw = (map['offers'] as List?) ?? const [];
      final parsed = raw
          .whereType<Map>()
          .map((e) => AdminOffer.fromJson(e.cast<String, dynamic>()))
          .toList();
      if (!mounted) return;
      setState(() {
        _offers = parsed;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Imeshindikana kupakia ofa. Vuta chini ujaribu tena.';
      });
    }
  }

  Future<void> _togglePublish(AdminOffer offer) async {
    if (_busyIds.contains(offer.id)) return;
    setState(() => _busyIds.add(offer.id));
    final next = !offer.published;
    try {
      final res = await http
          .patch(
            Uri.parse(
              '${widget.auth.apiBase}/api/v1/admin/offers/${Uri.encodeComponent(offer.id)}',
            ),
            headers: widget.auth.headers(contentType: 'application/json'),
            body: jsonEncode({'published': next}),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 401) {
        widget.onUnauthorized?.call();
        return;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final msg = _extractError(res.body) ?? 'Imeshindikana kubadili hali ya ofa.';
        widget.onToast(msg, isError: true);
        return;
      }
      widget.onToast(
        next
            ? 'Ofa imechapishwa! Watumiaji wataiona wakifungua app.'
            : 'Ofa imefichwa (Rasimu).',
      );
      await _loadOffers(silent: true);
    } catch (_) {
      widget.onToast('Hitilafu ya mtandao.', isError: true);
    } finally {
      if (mounted) setState(() => _busyIds.remove(offer.id));
    }
  }

  Future<void> _deleteOffer(AdminOffer offer) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Futa Ofa?'),
        content: Text(
          'Una uhakika unataka kufuta ofa "${offer.title}"? Hatua hii haiwezi kurudishwa.',
          style: const TextStyle(color: AdminColors.textSecondary, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Ghairi'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AdminColors.accentDanger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Futa'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _busyIds.add(offer.id));
    try {
      final res = await http
          .delete(
            Uri.parse(
              '${widget.auth.apiBase}/api/v1/admin/offers/${Uri.encodeComponent(offer.id)}',
            ),
            headers: widget.auth.headers(),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 401) {
        widget.onUnauthorized?.call();
        return;
      }
      if (res.statusCode >= 200 && res.statusCode < 300) {
        widget.onToast('Ofa imefutwa.');
        await _loadOffers(silent: true);
      } else {
        widget.onToast(
          _extractError(res.body) ?? 'Imeshindikana kufuta ofa.',
          isError: true,
        );
      }
    } catch (_) {
      widget.onToast('Hitilafu ya mtandao.', isError: true);
    } finally {
      if (mounted) setState(() => _busyIds.remove(offer.id));
    }
  }

  Future<void> _openEditor({AdminOffer? editing}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _OfferEditorDialog(
        auth: widget.auth,
        pricing: widget.pricing,
        editing: editing,
        onToast: widget.onToast,
        onUnauthorized: widget.onUnauthorized,
      ),
    );
    if (saved == true) {
      await _loadOffers(silent: true);
    }
  }

  Future<void> _openClaimsSheet(AdminOffer offer) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _OfferClaimsDialog(auth: widget.auth, offer: offer),
    );
  }

  List<AdminOffer> get _filteredOffers {
    return switch (_filter) {
      'live' => _offers.where((o) => o.isLive).toList(),
      'draft' => _offers.where((o) => !o.published).toList(),
      'ended' => _offers.where((o) => o.published && (o.isExpired || o.isExhausted)).toList(),
      _ => _offers,
    };
  }

  @override
  Widget build(BuildContext context) {
    final total = _offers.length;
    final liveCount = _offers.where((o) => o.isLive).length;
    final totalClaims = _offers.fold<int>(0, (sum, o) => sum + o.claimedCount);
    final openSlots = _offers
        .where((o) => o.isLive && o.maxClaims > 0)
        .fold<int>(0, (sum, o) => sum + (o.remainingClaims ?? 0));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Header banner ────────────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.all(18),
          decoration: adminCardDecoration(
            radius: 22,
            glow: const Color(0xFFF59E0B),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFF59E0B), Color(0xFFEA580C)],
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.local_offer_rounded,
                      color: Colors.white,
                      size: 25,
                    ),
                  ),
                  const SizedBox(width: 13),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Ofa za Watumiaji',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: AdminColors.textPrimary,
                          ),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'Unda ofa za kutazama bure au punguzo la bei · Huonekana kama Popup kwenye app',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AdminColors.textSecondary,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton.icon(
                    onPressed: _loading ? null : () => _loadOffers(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AdminColors.textPrimary,
                      side: const BorderSide(color: Color(0x26FFFFFF)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Onyesha Upya'),
                  ),
                  FilledButton.icon(
                    onPressed: () => _openEditor(),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFF59E0B),
                      foregroundColor: const Color(0xFF0A0E17),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 13,
                      ),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 20),
                    label: const Text(
                      'Unda Ofa Mpya',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // ── KPI cards ────────────────────────────────────────────────────────
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth >= 900 ? 4 : 2;
            final kpis = [
              (
                'Jumla ya Ofa',
                '$total',
                Icons.campaign_rounded,
                AdminColors.accentPrimary,
              ),
              (
                'Ofa Zilizo Hewani',
                '$liveCount',
                Icons.bolt_rounded,
                AdminColors.accentSuccess,
              ),
              (
                'Waliopokea Ofa',
                '$totalClaims',
                Icons.people_alt_rounded,
                AdminColors.accentWarning,
              ),
              (
                'Nafasi Zilizobaki',
                '$openSlots',
                Icons.confirmation_number_rounded,
                const Color(0xFF06B6D4),
              ),
            ];
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: kpis.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                mainAxisExtent: 92,
              ),
              itemBuilder: (context, i) {
                final k = kpis[i];
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: adminCardDecoration(radius: 16, glow: k.$4),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: k.$4.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(k.$3, color: k.$4, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              k.$2,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w900,
                                color: AdminColors.textPrimary,
                              ),
                            ),
                            Text(
                              k.$1,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AdminColors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
        const SizedBox(height: 16),

        // ── Filter bar ───────────────────────────────────────────────────────
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _filterPill('all', 'Zote ($total)'),
            _filterPill('live', 'Zilizochapishwa ($liveCount)'),
            _filterPill(
              'draft',
              'Rasimu (${_offers.where((o) => !o.published).length})',
            ),
            _filterPill(
              'ended',
              'Zimeisha (${_offers.where((o) => o.published && (o.isExpired || o.isExhausted)).length})',
            ),
          ],
        ),
        const SizedBox(height: 16),

        // ── Body ─────────────────────────────────────────────────────────────
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 60),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_error != null)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: adminCardDecoration(
              radius: 18,
              glow: AdminColors.accentDanger,
            ),
            child: Column(
              children: [
                const Icon(
                  Icons.cloud_off_rounded,
                  color: AdminColors.accentDanger,
                  size: 36,
                ),
                const SizedBox(height: 10),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AdminColors.textSecondary),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () => _loadOffers(),
                  child: const Text('Jaribu Tena'),
                ),
              ],
            ),
          )
        else if (_filteredOffers.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 44),
            decoration: adminCardDecoration(radius: 20),
            child: Column(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: const Color(0x1AF59E0B),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Icon(
                    Icons.card_giftcard_rounded,
                    color: Color(0xFFF59E0B),
                    size: 34,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Hakuna ofa hapa bado',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: AdminColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Bonyeza "Unda Ofa Mpya" ili kuwapa watumiaji ofa ya kutazama bure au punguzo la bei.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: AdminColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => _openEditor(),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFF59E0B),
                    foregroundColor: const Color(0xFF0A0E17),
                  ),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Unda Ofa ya Kwanza'),
                ),
              ],
            ),
          )
        else
          LayoutBuilder(
            builder: (context, c) {
              final cols = c.maxWidth >= 1020 ? 2 : 1;
              if (cols == 1) {
                return Column(
                  children: [
                    for (final o in _filteredOffers) ...[
                      _offerCard(o),
                      const SizedBox(height: 12),
                    ],
                  ],
                );
              }
              final rows = <Widget>[];
              for (var i = 0; i < _filteredOffers.length; i += 2) {
                final left = _filteredOffers[i];
                final right = i + 1 < _filteredOffers.length
                    ? _filteredOffers[i + 1]
                    : null;
                rows.add(
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _offerCard(left)),
                        const SizedBox(width: 14),
                        Expanded(
                          child: right != null
                              ? _offerCard(right)
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                );
              }
              return Column(children: rows);
            },
          ),
      ],
    );
  }

  Widget _filterPill(String key, String label) {
    final active = _filter == key;
    return GestureDetector(
      onTap: () => setState(() => _filter = key),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: active ? AdminColors.accentPrimary : AdminColors.bgTertiary,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? AdminColors.accentPrimary : const Color(0x1AFFFFFF),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: active ? Colors.white : AdminColors.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _offerCard(AdminOffer offer) {
    final busy = _busyIds.contains(offer.id);
    final accent = offer.isFree
        ? AdminColors.accentSuccess
        : AdminColors.accentWarning;
    final statusBadge = !offer.published
        ? ('RASIMU', AdminColors.textSecondary)
        : offer.isExpired
            ? ('IMEISHA MUDA', AdminColors.accentDanger)
            : offer.isExhausted
                ? ('NAFASI ZIMEJAA', AdminColors.accentDanger)
                : ('HEWANI · LIVE', AdminColors.accentSuccess);

    final progress = offer.maxClaims > 0
        ? (offer.claimedCount / offer.maxClaims).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: adminCardDecoration(
        radius: 20,
        glow: offer.isLive ? accent : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _badge(
                      offer.isFree ? 'TAZAMA BURE' : 'PUNGUZO LA BEI',
                      accent,
                      icon: offer.isFree
                          ? Icons.card_giftcard_rounded
                          : Icons.discount_rounded,
                    ),
                    _badge(statusBadge.$1, statusBadge.$2),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (busy)
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Switch.adaptive(
                  value: offer.published,
                  activeThumbColor: AdminColors.accentSuccess,
                  onChanged: (_) => _togglePublish(offer),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            offer.title,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: AdminColors.textPrimary,
            ),
          ),
          if (offer.description.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              offer.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                color: AdminColors.textSecondary,
                height: 1.35,
              ),
            ),
          ],
          const SizedBox(height: 14),

          // ── Price + Period summary row ───────────────────────────────────
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AdminColors.bgSecondary,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x14FFFFFF)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'BEI / THAMANI',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AdminColors.textSecondary,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (offer.isFree)
                        const Text(
                          'BURE (TSh 0)',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: AdminColors.accentSuccess,
                          ),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              fmtTzs(offer.offerPrice),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                                color: AdminColors.accentWarning,
                              ),
                            ),
                            if (offer.originalPrice > offer.offerPrice)
                              Text(
                                fmtTzs(offer.originalPrice),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AdminColors.textSecondary,
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                            if (offer.discountPercent > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AdminColors.accentWarning.withValues(
                                    alpha: 0.2,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '-${offer.discountPercent}%',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: AdminColors.accentWarning,
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
                Container(
                  height: 34,
                  width: 1,
                  color: const Color(0x1AFFFFFF),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'MUDA WA OFA',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AdminColors.textSecondary,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      offer.periodLabel,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF38BDF8),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ── Claims progress & expiry ─────────────────────────────────────
          Row(
            children: [
              const Icon(
                Icons.people_outline_rounded,
                size: 15,
                color: AdminColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  offer.maxClaims > 0
                      ? '${offer.claimedCount} / ${offer.maxClaims} wamechukua (${offer.remainingClaims} zimebaki)'
                      : '${offer.claimedCount} wamechukua (Bila kikomo)',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AdminColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          if (offer.maxClaims > 0) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: const Color(0x1AFFFFFF),
                color: offer.isExhausted ? AdminColors.accentDanger : accent,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(
                Icons.schedule_rounded,
                size: 15,
                color: AdminColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                'Inaisha: ${_formatDateTime(offer.expiresAt)}',
                style: TextStyle(
                  fontSize: 12,
                  color: offer.isExpired
                      ? AdminColors.accentDanger
                      : AdminColors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Action bar ───────────────────────────────────────────────────
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _actionChip(
                icon: Icons.edit_rounded,
                label: 'Hariri',
                onTap: () => _openEditor(editing: offer),
              ),
              _actionChip(
                icon: Icons.fact_check_rounded,
                label: 'Waliopokea (${offer.claimedCount})',
                onTap: () => _openClaimsSheet(offer),
              ),
              _actionChip(
                icon: offer.published
                    ? Icons.visibility_off_rounded
                    : Icons.publish_rounded,
                label: offer.published ? 'Ficha' : 'Chapisha',
                color: offer.published
                    ? AdminColors.textSecondary
                    : AdminColors.accentSuccess,
                onTap: () => _togglePublish(offer),
              ),
              _actionChip(
                icon: Icons.delete_outline_rounded,
                label: 'Futa',
                color: AdminColors.accentDanger,
                onTap: () => _deleteOffer(offer),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _badge(String text, Color color, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12.5, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: color,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionChip({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color color = AdminColors.textPrimary,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: AdminColors.bgSecondary,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0x1AFFFFFF)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14.5, color: color),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfferEditorDialog extends StatefulWidget {
  const _OfferEditorDialog({
    required this.auth,
    required this.pricing,
    required this.onToast,
    this.editing,
    this.onUnauthorized,
  });

  final AdminAuth auth;
  final Map<String, PricingPlan> pricing;
  final AdminOffer? editing;
  final void Function(String message, {bool isError, bool isInfo}) onToast;
  final VoidCallback? onUnauthorized;

  @override
  State<_OfferEditorDialog> createState() => _OfferEditorDialogState();
}

class _OfferEditorDialogState extends State<_OfferEditorDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _origPriceCtrl;
  late final TextEditingController _offerPriceCtrl;
  late final TextEditingController _durationValCtrl;
  late final TextEditingController _maxClaimsCtrl;

  String _offerType = 'free_access'; // free_access | price_discount
  String? _selectedPlanKey;
  String _durationUnit = 'days'; // hours | days | weeks
  late DateTime _expiresAt;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    _offerType = e?.offerType ?? 'free_access';
    _selectedPlanKey = e?.planKey;
    _durationUnit = e?.durationUnit ?? 'days';
    _expiresAt =
        e?.expiresAt ?? DateTime.now().add(const Duration(hours: 24));

    _titleCtrl = TextEditingController(text: e?.title ?? '');
    _descCtrl = TextEditingController(text: e?.description ?? '');
    _origPriceCtrl = TextEditingController(
      text: e != null && e.originalPrice > 0
          ? e.originalPrice.round().toString()
          : '25000',
    );
    _offerPriceCtrl = TextEditingController(
      text: e != null && e.offerPrice > 0
          ? e.offerPrice.round().toString()
          : '10000',
    );
    _durationValCtrl = TextEditingController(
      text: (e?.durationValue ?? 1).toString(),
    );
    _maxClaimsCtrl = TextEditingController(
      text: (e?.maxClaims ?? 100).toString(),
    );
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _origPriceCtrl.dispose();
    _offerPriceCtrl.dispose();
    _durationValCtrl.dispose();
    _maxClaimsCtrl.dispose();
    super.dispose();
  }

  void _applyPlanPreset(String? planKey) {
    setState(() {
      _selectedPlanKey = planKey;
      if (planKey != null && widget.pricing.containsKey(planKey)) {
        final plan = widget.pricing[planKey]!;
        _origPriceCtrl.text = plan.price.round().toString();
        final suggested = (plan.price * 0.5).round();
        _offerPriceCtrl.text = suggested > 0 ? suggested.toString() : '5000';
        if (plan.duration % 7 == 0 && plan.duration <= 21) {
          _durationUnit = 'weeks';
          _durationValCtrl.text = (plan.duration ~/ 7).toString();
        } else {
          _durationUnit = 'days';
          _durationValCtrl.text = plan.duration.toString();
        }
      }
    });
  }

  Future<void> _pickExpiryDateTime() async {
    final now = DateTime.now();
    final initial = _expiresAt.isAfter(now) ? _expiresAt : now.add(const Duration(hours: 2));
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null || !mounted) return;
    setState(() {
      _expiresAt = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  Future<void> _submit({required bool publish}) async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      widget.onToast('Tafadhali andika kichwa cha ofa.', isError: true);
      return;
    }
    final durationVal = int.tryParse(_durationValCtrl.text.trim()) ?? 0;
    if (durationVal <= 0) {
      widget.onToast('Weka thamani ya muda wa ofa (angalau 1).', isError: true);
      return;
    }
    final maxClaims = int.tryParse(_maxClaimsCtrl.text.trim()) ?? -1;
    if (maxClaims < 0) {
      widget.onToast('Weka idadi sahihi ya nafasi (0 = bila kikomo).', isError: true);
      return;
    }
    final origPrice = double.tryParse(_origPriceCtrl.text.trim()) ?? 0;
    final offerPrice = double.tryParse(_offerPriceCtrl.text.trim()) ?? 0;
    if (_offerType == 'price_discount' && offerPrice <= 0) {
      widget.onToast('Weka bei ya ofa kubwa kuliko 0 TZS.', isError: true);
      return;
    }
    if (!_expiresAt.isAfter(DateTime.now())) {
      widget.onToast('Tarehe ya kuisha ofa lazima iwe baadaye.', isError: true);
      return;
    }

    setState(() => _saving = true);
    try {
      final payload = <String, dynamic>{
        'title': title,
        'description': _descCtrl.text.trim(),
        'offer_type': _offerType,
        'plan_key': _offerType == 'price_discount' ? _selectedPlanKey : null,
        'original_price': _offerType == 'price_discount' ? origPrice : 0,
        'offer_price': _offerType == 'price_discount' ? offerPrice : 0,
        'duration_value': durationVal,
        'duration_unit': _durationUnit,
        'max_claims': maxClaims,
        'expires_at': _expiresAt.toUtc().toIso8601String(),
        'published': publish,
      };

      final isEdit = widget.editing != null;
      final uri = isEdit
          ? Uri.parse(
              '${widget.auth.apiBase}/api/v1/admin/offers/${Uri.encodeComponent(widget.editing!.id)}',
            )
          : Uri.parse('${widget.auth.apiBase}/api/v1/admin/offers');

      final res = await (isEdit
              ? http.patch(
                  uri,
                  headers: widget.auth.headers(contentType: 'application/json'),
                  body: jsonEncode(payload),
                )
              : http.post(
                  uri,
                  headers: widget.auth.headers(contentType: 'application/json'),
                  body: jsonEncode(payload),
                ))
          .timeout(const Duration(seconds: 20));

      if (res.statusCode == 401) {
        widget.onUnauthorized?.call();
        return;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        widget.onToast(
          _extractError(res.body) ?? 'Imeshindikana kuhifadhi ofa.',
          isError: true,
        );
        return;
      }
      widget.onToast(
        publish
            ? 'Ofa imechapishwa kwa mafanikio!'
            : 'Ofa imehifadhiwa kama rasimu.',
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      widget.onToast('Hitilafu ya mtandao. Jaribu tena.', isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _periodPreview() {
    final v = int.tryParse(_durationValCtrl.text.trim()) ?? 1;
    return switch (_durationUnit) {
      'hours' => v == 1 ? 'Saa 1' : 'Masaa $v',
      'weeks' => v == 1 ? 'Wiki 1' : 'Wiki $v',
      _ => v == 1 ? 'Siku 1' : 'Siku $v',
    };
  }

  @override
  Widget build(BuildContext context) {
    final isFree = _offerType == 'free_access';
    final orig = double.tryParse(_origPriceCtrl.text.trim()) ?? 0;
    final offer = double.tryParse(_offerPriceCtrl.text.trim()) ?? 0;
    final discPct = (!isFree && orig > 0 && offer > 0 && offer < orig)
        ? (((orig - offer) / orig) * 100).round()
        : 0;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 780),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── Dialog Header ────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(22, 18, 14, 16),
              decoration: const BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: Color(0x14FFFFFF)),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFF59E0B), Color(0xFFEA580C)],
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.local_offer_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.editing == null
                              ? 'Unda Ofa Mpya'
                              : 'Hariri Ofa',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AdminColors.textPrimary,
                          ),
                        ),
                        const Text(
                          'Watumiaji wataona popup nzuri wanapofungua Washa TV',
                          style: TextStyle(
                            fontSize: 12,
                            color: AdminColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _saving ? null : () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),

            // ── Scrollable Form ──────────────────────────────────────────────
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 1. Offer Title & Description
                    _label('1. Kichwa cha Ofa (Offer Title)'),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _titleCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: _inputDeco(
                        hint: 'mf. Ofa ya Weekend — Tazama Channel Zote Bure!',
                        icon: Icons.title_rounded,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _descCtrl,
                      maxLines: 2,
                      onChanged: (_) => setState(() {}),
                      decoration: _inputDeco(
                        hint: 'Maelezo mafupi (hiari), mf. Wahi sasa kabla nafasi hazijaisha!',
                        icon: Icons.notes_rounded,
                      ),
                    ),
                    const SizedBox(height: 18),

                    // 2. Offer Type Selector (Free Watching vs Price Discount)
                    _label('2. Chagua Aina ya Ofa'),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _typeCard(
                            selected: isFree,
                            title: 'Tazama Bure',
                            subtitle: 'Fungua channel zote bure bila kulipa',
                            icon: Icons.card_giftcard_rounded,
                            color: AdminColors.accentSuccess,
                            onTap: () => setState(() => _offerType = 'free_access'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _typeCard(
                            selected: !isFree,
                            title: 'Punguzo la Bei',
                            subtitle: 'Weka bei maalumu ya punguzo',
                            icon: Icons.discount_rounded,
                            color: AdminColors.accentWarning,
                            onTap: () => setState(() => _offerType = 'price_discount'),
                          ),
                        ),
                      ],
                    ),

                    // 3. Plan & Price (only for price_discount)
                    if (!isFree) ...[
                      const SizedBox(height: 18),
                      _label('3. Chagua Kifurushi na Bei ya Punguzo (TZS)'),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final entry in widget.pricing.entries)
                            ChoiceChip(
                              label: Text(
                                '${entry.value.name} (${fmtTzs(entry.value.price)})',
                              ),
                              selected: _selectedPlanKey == entry.key,
                              onSelected: (_) => _applyPlanPreset(entry.key),
                            ),
                          ChoiceChip(
                            label: const Text('Bei Maalum'),
                            selected: _selectedPlanKey == null,
                            onSelected: (_) => _applyPlanPreset(null),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Bei ya Kawaida (TZS)',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: AdminColors.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                TextField(
                                  controller: _origPriceCtrl,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  onChanged: (_) => setState(() {}),
                                  decoration: _inputDeco(
                                    hint: '25000',
                                    icon: Icons.payments_outlined,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Text(
                                      'Bei ya Ofa (TZS)',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: AdminColors.accentWarning,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    if (discPct > 0) ...[
                                      const Spacer(),
                                      Text(
                                        '-$discPct% OFF',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: AdminColors.accentSuccess,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 5),
                                TextField(
                                  controller: _offerPriceCtrl,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  onChanged: (_) => setState(() {}),
                                  decoration: _inputDeco(
                                    hint: '10000',
                                    icon: Icons.local_offer_rounded,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],

                    // 4. Offer Period (Hours / Days / Weeks + value input)
                    const SizedBox(height: 18),
                    _label(
                      '${isFree ? '3' : '4'}. Muda wa Kufurahia Ofa (Masaa / Siku / Wiki)',
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _durationValCtrl,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            onChanged: (_) => setState(() {}),
                            decoration: _inputDeco(
                              hint: 'Thamani (mf. 24)',
                              icon: Icons.timer_rounded,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 3,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: AdminColors.bgPrimary,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: const Color(0x1FFFFFFF),
                              ),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: _durationUnit,
                                isExpanded: true,
                                dropdownColor: AdminColors.bgSecondary,
                                items: const [
                                  DropdownMenuItem(
                                    value: 'hours',
                                    child: Text('Masaa (Hours)'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'days',
                                    child: Text('Siku (Days)'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'weeks',
                                    child: Text('Wiki (Weeks)'),
                                  ),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() => _durationUnit = v);
                                  }
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _presetChip('Masaa 6', () {
                          setState(() {
                            _durationUnit = 'hours';
                            _durationValCtrl.text = '6';
                          });
                        }),
                        _presetChip('Masaa 24', () {
                          setState(() {
                            _durationUnit = 'hours';
                            _durationValCtrl.text = '24';
                          });
                        }),
                        _presetChip('Siku 3', () {
                          setState(() {
                            _durationUnit = 'days';
                            _durationValCtrl.text = '3';
                          });
                        }),
                        _presetChip('Wiki 1', () {
                          setState(() {
                            _durationUnit = 'weeks';
                            _durationValCtrl.text = '1';
                          });
                        }),
                        _presetChip('Wiki 2', () {
                          setState(() {
                            _durationUnit = 'weeks';
                            _durationValCtrl.text = '2';
                          });
                        }),
                      ],
                    ),

                    // 5. Max Claims
                    const SizedBox(height: 18),
                    _label(
                      '${isFree ? '4' : '5'}. Idadi ya Watumiaji Watakaoweza Kuchukua Ofa',
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _maxClaimsCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) => setState(() {}),
                      decoration: _inputDeco(
                        hint: 'mf. 100 (andika 0 kwa bila kikomo)',
                        icon: Icons.groups_rounded,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final n in [20, 50, 100, 250, 500, 0])
                          _presetChip(
                            n == 0 ? 'Bila kikomo' : 'Watu $n',
                            () => setState(() => _maxClaimsCtrl.text = '$n'),
                          ),
                      ],
                    ),

                    // 6. Expiry Date & Time
                    const SizedBox(height: 18),
                    _label(
                      '${isFree ? '5' : '6'}. Ofa Itaisha Lini (Offer Expiration)',
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: _pickExpiryDateTime,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: AdminColors.bgPrimary,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0x1FFFFFFF)),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.event_available_rounded,
                              color: AdminColors.accentPrimary,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _formatDateTime(_expiresAt),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AdminColors.textPrimary,
                                ),
                              ),
                            ),
                            const Text(
                              'Badili',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF818CF8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _presetChip('+Masaa 6', () {
                          setState(
                            () => _expiresAt = DateTime.now().add(
                              const Duration(hours: 6),
                            ),
                          );
                        }),
                        _presetChip('+Masaa 24', () {
                          setState(
                            () => _expiresAt = DateTime.now().add(
                              const Duration(hours: 24),
                            ),
                          );
                        }),
                        _presetChip('+Siku 3', () {
                          setState(
                            () => _expiresAt = DateTime.now().add(
                              const Duration(days: 3),
                            ),
                          );
                        }),
                        _presetChip('+Siku 7', () {
                          setState(
                            () => _expiresAt = DateTime.now().add(
                              const Duration(days: 7),
                            ),
                          );
                        }),
                      ],
                    ),

                    // ── Live Preview ─────────────────────────────────────────
                    const SizedBox(height: 20),
                    _label('Muonekano wa Popup kwa Mtumiaji (Preview)'),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: isFree
                              ? const [Color(0xFF0A2E26), Color(0xFF111827)]
                              : const [Color(0xFF2E2208), Color(0xFF111827)],
                        ),
                        border: Border.all(
                          color: (isFree
                                  ? AdminColors.accentSuccess
                                  : AdminColors.accentWarning)
                              .withValues(alpha: 0.5),
                        ),
                      ),
                      child: Column(
                        children: [
                          Text(
                            isFree ? 'OFA YA BURE MAALUM' : 'PUNGUZO MAALUM',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.1,
                              color: isFree
                                  ? AdminColors.accentSuccess
                                  : AdminColors.accentWarning,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _titleCtrl.text.trim().isEmpty
                                ? 'Kichwa cha ofa yako kitaonekana hapa'
                                : _titleCtrl.text.trim(),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            isFree
                                ? 'BURE · ${_periodPreview()}'
                                : '${fmtTzs(offer)} · ${_periodPreview()}${discPct > 0 ? ' (-$discPct%)' : ''}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: isFree
                                  ? AdminColors.accentSuccess
                                  : AdminColors.accentWarning,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Nafasi: ${_maxClaimsCtrl.text.trim() == '0' ? 'Bila kikomo' : _maxClaimsCtrl.text.trim()} · Inaisha ${_formatDateTime(_expiresAt)}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AdminColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── Dialog Footer Buttons ────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0x14FFFFFF))),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => _submit(publish: false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AdminColors.textPrimary,
                        side: const BorderSide(color: Color(0x26FFFFFF)),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Hifadhi Rasimu',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: _saving ? null : () => _submit(publish: true),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFF59E0B),
                        foregroundColor: const Color(0xFF0A0E17),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      icon: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF0A0E17),
                              ),
                            )
                          : const Icon(Icons.publish_rounded, size: 19),
                      label: Text(
                        widget.editing == null
                            ? 'Unda na Chapisha Sasa'
                            : 'Hifadhi na Chapisha',
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w800,
        color: AdminColors.textPrimary,
      ),
    );
  }

  InputDecoration _inputDeco({required String hint, required IconData icon}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: AdminColors.textSecondary, fontSize: 13),
      prefixIcon: Icon(icon, size: 18, color: AdminColors.textSecondary),
      filled: true,
      fillColor: AdminColors.bgPrimary,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0x1FFFFFFF)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0x1FFFFFFF)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AdminColors.accentPrimary),
      ),
    );
  }

  Widget _typeCard({
    required bool selected,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.14) : AdminColors.bgPrimary,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? color : const Color(0x1AFFFFFF),
            width: selected ? 1.8 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 22),
                const Spacer(),
                if (selected)
                  Icon(Icons.check_circle_rounded, color: color, size: 18),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AdminColors.textPrimary,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 11,
                color: AdminColors.textSecondary,
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _presetChip(String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AdminColors.bgTertiary,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0x1AFFFFFF)),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: AdminColors.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _OfferClaimsDialog extends StatefulWidget {
  const _OfferClaimsDialog({required this.auth, required this.offer});

  final AdminAuth auth;
  final AdminOffer offer;

  @override
  State<_OfferClaimsDialog> createState() => _OfferClaimsDialogState();
}

class _OfferClaimsDialogState extends State<_OfferClaimsDialog> {
  List<AdminOfferClaim> _claims = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final res = await http
          .get(
            Uri.parse(
              '${widget.auth.apiBase}/api/v1/admin/offers/${Uri.encodeComponent(widget.offer.id)}/claims',
            ),
            headers: widget.auth.headers(),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final map = jsonDecode(res.body) as Map<String, dynamic>;
        final raw = (map['claims'] as List?) ?? const [];
        _claims = raw
            .whereType<Map>()
            .map((e) => AdminOfferClaim.fromJson(e.cast<String, dynamic>()))
            .toList();
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 580),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Waliopokea: ${widget.offer.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Jumla: ${_claims.length}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AdminColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(),
            Flexible(
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : _claims.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(40),
                          child: Center(
                            child: Text(
                              'Hakuna mtumiaji aliyepokea ofa hii bado.',
                              style: TextStyle(color: AdminColors.textSecondary),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: _claims.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final c = _claims[i];
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AdminColors.bgPrimary,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0x14FFFFFF),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.verified_user_rounded,
                                    color: AdminColors.accentSuccess,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          c.userName,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13.5,
                                          ),
                                        ),
                                        Text(
                                          '${c.deviceId}${c.phone.isNotEmpty && c.phone != 'N/A' ? ' · ${c.phone}' : ''}',
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: AdminColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    _formatDateTime(c.claimedAt),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AdminColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatDateTime(DateTime dt) {
  final d = dt.day.toString().padLeft(2, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$d/$m/${dt.year} · $hh:$mm';
}

String? _extractError(String body) {
  try {
    final map = jsonDecode(body);
    if (map is Map && map['error'] != null) {
      return map['error'].toString();
    }
  } catch (_) {}
  return null;
}
