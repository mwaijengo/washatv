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

/// Modern Admin Offers workspace:
/// - Create free-watching or discounted-price offers with live user popup preview
/// - Configure title, type, plan & price, expiry date/time, max claims, and period (hours/days/weeks)
/// - Publish / Unpublish, Edit, Inspect Claims, and Delete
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
  final _searchCtrl = TextEditingController();
  final Set<String> _busyIds = {};

  @override
  void initState() {
    super.initState();
    unawaited(_loadOffers());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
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
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Imeshindikana kupakia ofa. Jaribu tena.';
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
        widget.onToast(
          _extractError(res.body) ?? 'Imeshindikana kubadili hali ya ofa.',
          isError: true,
        );
        return;
      }
      widget.onToast(
        next
            ? 'Ofa ipo hewani sasa! Watumiaji wapya na wa bure pekee wataiona wakifungua app.'
            : 'Ofa imerudishwa kwenye rasimu.',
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
          'Una uhakika unataka kufuta "${offer.title}"? Hatua hii haiwezi kurudishwa.',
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
            child: const Text('Futa Ofa'),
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
      builder: (ctx) => _ModernOfferComposerDialog(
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
    final q = _searchCtrl.text.trim().toLowerCase();
    return _offers.where((o) {
      final matchesFilter = switch (_filter) {
        'live' => o.isLive,
        'draft' => !o.published,
        'ended' => o.published && (o.isExpired || o.isExhausted),
        _ => true,
      };
      if (!matchesFilter) return false;
      if (q.isEmpty) return true;
      return o.title.toLowerCase().contains(q) ||
          o.description.toLowerCase().contains(q) ||
          o.periodLabel.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final total = _offers.length;
    final liveCount = _offers.where((o) => o.isLive).length;
    final draftCount = _offers.where((o) => !o.published).length;
    final endedCount =
        _offers.where((o) => o.published && (o.isExpired || o.isExhausted)).length;
    final totalClaims = _offers.fold<int>(0, (sum, o) => sum + o.claimedCount);
    final openSlots = _offers
        .where((o) => o.isLive && o.maxClaims > 0)
        .fold<int>(0, (sum, o) => sum + (o.remainingClaims ?? 0));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Modern Hero Banner ───────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF1A1F35),
                Color(0xFF131929),
                Color(0xFF0E1422),
              ],
            ),
            border: Border.all(color: const Color(0x226366F1)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x38000000),
                blurRadius: 28,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF6366F1), Color(0xFFA855F7)],
                      ),
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x4D6366F1),
                          blurRadius: 16,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.auto_awesome_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Flexible(
                              child: Text(
                                'Ofa & Matangazo',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.3,
                                  color: AdminColors.textPrimary,
                                ),
                              ),
                            ),
                            if (liveCount > 0) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AdminColors.accentSuccess.withValues(
                                    alpha: 0.16,
                                  ),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: AdminColors.accentSuccess.withValues(
                                      alpha: 0.45,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: const BoxDecoration(
                                        color: AdminColors.accentSuccess,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      '$liveCount Live',
                                      style: const TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: AdminColors.accentSuccess,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Tengeneza ofa za bure au punguzo la bei zinazotokea kama popup kwa watumiaji wapya na wa bure pekee.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AdminColors.textSecondary,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AdminColors.accentPrimary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: AdminColors.accentPrimary.withValues(alpha: 0.4),
                            ),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.verified_user_outlined,
                                size: 13,
                                color: AdminColors.accentPrimary,
                              ),
                              SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  'Watumiaji Wapya & Bure Pekee · Sio Premium',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: AdminColors.accentPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    onPressed: _loading ? null : () => _loadOffers(),
                    tooltip: 'Onyesha upya',
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0x14FFFFFF),
                      foregroundColor: AdminColors.textPrimary,
                    ),
                    icon: _loading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 19),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Primary Gradient CTA + quick create shortcuts
              LayoutBuilder(
                builder: (context, c) {
                  final wide = c.maxWidth >= 520;
                  final cta = _GradientCtaButton(
                    icon: Icons.add_rounded,
                    label: 'Unda Ofa Mpya',
                    onTap: () => _openEditor(),
                  );
                  if (wide) {
                    return Row(
                      children: [
                        cta,
                        const SizedBox(width: 12),
                        Expanded(
                          child: _modernSearchField(),
                        ),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      cta,
                      const SizedBox(height: 10),
                      _modernSearchField(),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // ── Modern Metric Strip ──────────────────────────────────────────────
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth >= 880 ? 4 : 2;
            final metrics = [
              (
                'Jumla ya Ofa',
                '$total',
                Icons.layers_rounded,
                const Color(0xFF818CF8),
              ),
              (
                'Zipo Hewani',
                '$liveCount',
                Icons.bolt_rounded,
                AdminColors.accentSuccess,
              ),
              (
                'Waliopokea',
                '$totalClaims',
                Icons.people_alt_rounded,
                AdminColors.accentWarning,
              ),
              (
                'Nafasi Zimebaki',
                '$openSlots',
                Icons.confirmation_number_rounded,
                const Color(0xFF38BDF8),
              ),
            ];
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: metrics.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                mainAxisExtent: 86,
              ),
              itemBuilder: (context, i) {
                final m = metrics[i];
                return Container(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  decoration: BoxDecoration(
                    color: AdminColors.bgSecondary,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: m.$4.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              m.$1,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AdminColors.textSecondary,
                              ),
                            ),
                          ),
                          Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: m.$4.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(m.$3, color: m.$4, size: 15),
                          ),
                        ],
                      ),
                      Text(
                        m.$2,
                        style: const TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.5,
                          color: AdminColors.textPrimary,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
        const SizedBox(height: 14),

        // ── Sleek Segmented Filter Bar ───────────────────────────────────────
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: AdminColors.bgSecondary,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0x14FFFFFF)),
          ),
          child: Row(
            children: [
              _segmentTab('all', 'Zote', total),
              _segmentTab('live', 'Hewani', liveCount),
              _segmentTab('draft', 'Rasimu', draftCount),
              _segmentTab('ended', 'Zimeisha', endedCount),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // ── Main List / Empty / Loading ──────────────────────────────────────
        if (_loading && _offers.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 64),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_error != null)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: adminCardDecoration(
              radius: 20,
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
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 42),
            decoration: BoxDecoration(
              color: AdminColors.bgSecondary,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: const Color(0x14FFFFFF)),
            ),
            child: Column(
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0x266366F1), Color(0x26A855F7)],
                    ),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0x336366F1)),
                  ),
                  child: const Icon(
                    Icons.card_giftcard_rounded,
                    color: Color(0xFFA78BFA),
                    size: 30,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Hakuna ofa bado',
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: AdminColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Unda ofa ya kutazama bure au punguzo la bei ili kuvutia watazamaji zaidi.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AdminColors.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 16),
                _GradientCtaButton(
                  icon: Icons.add_rounded,
                  label: 'Unda Ofa ya Kwanza',
                  onTap: () => _openEditor(),
                ),
              ],
            ),
          )
        else
          LayoutBuilder(
            builder: (context, c) {
              final cols = c.maxWidth >= 980 ? 2 : 1;
              if (cols == 1) {
                return Column(
                  children: [
                    for (final o in _filteredOffers) ...[
                      _modernOfferCard(o),
                      const SizedBox(height: 12),
                    ],
                  ],
                );
              }
              final rows = <Widget>[];
              for (var i = 0; i < _filteredOffers.length; i += 2) {
                final left = _filteredOffers[i];
                final right =
                    i + 1 < _filteredOffers.length ? _filteredOffers[i + 1] : null;
                rows.add(
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _modernOfferCard(left)),
                        const SizedBox(width: 14),
                        Expanded(
                          child: right != null
                              ? _modernOfferCard(right)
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

  Widget _modernSearchField() {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: const Color(0x990A0E17),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x1AFFFFFF)),
      ),
      child: TextField(
        controller: _searchCtrl,
        onChanged: (_) => setState(() {}),
        style: const TextStyle(fontSize: 13, color: AdminColors.textPrimary),
        decoration: InputDecoration(
          hintText: 'Tafuta ofa...',
          hintStyle: const TextStyle(
            fontSize: 12.5,
            color: AdminColors.textSecondary,
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            size: 18,
            color: AdminColors.textSecondary,
          ),
          suffixIcon: _searchCtrl.text.isNotEmpty
              ? IconButton(
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() {});
                  },
                  icon: const Icon(Icons.close_rounded, size: 16),
                )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 11),
        ),
      ),
    );
  }

  Widget _segmentTab(String key, String label, int count) {
    final active = _filter == key;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _filter = key),
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 170),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
          decoration: BoxDecoration(
            color: active ? AdminColors.accentPrimary : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            count > 0 ? '$label ($count)' : label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: active ? FontWeight.w800 : FontWeight.w600,
              color: active ? Colors.white : AdminColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _modernOfferCard(AdminOffer offer) {
    final busy = _busyIds.contains(offer.id);
    final accent = offer.isFree
        ? AdminColors.accentSuccess
        : AdminColors.accentWarning;
    final statusInfo = !offer.published
        ? ('Rasimu', AdminColors.textSecondary, false)
        : offer.isExpired
            ? ('Imeisha Muda', AdminColors.accentDanger, false)
            : offer.isExhausted
                ? ('Zimejaa', AdminColors.accentDanger, false)
                : ('Hewani', AdminColors.accentSuccess, true);

    final progress = offer.maxClaims > 0
        ? (offer.claimedCount / offer.maxClaims).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AdminColors.bgSecondary,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: offer.isLive
              ? accent.withValues(alpha: 0.35)
              : const Color(0x14FFFFFF),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x30000000),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top subtle gradient bar
          Container(
            height: 3.5,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: offer.isFree
                    ? const [Color(0xFF10B981), Color(0xFF06B6D4)]
                    : const [Color(0xFFF59E0B), Color(0xFFEC4899)],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top badges + Live publish switch
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _pill(
                            offer.isFree ? 'Tazama Bure' : 'Punguzo',
                            accent,
                            icon: offer.isFree
                                ? Icons.card_giftcard_rounded
                                : Icons.local_offer_rounded,
                          ),
                          _pill(
                            statusInfo.$1,
                            statusInfo.$2,
                            liveDot: statusInfo.$3,
                          ),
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
                      Transform.scale(
                        scale: 0.85,
                        child: Switch.adaptive(
                          value: offer.published,
                          activeThumbColor: AdminColors.accentSuccess,
                          onChanged: (_) => _togglePublish(offer),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),

                // Title & Description
                Text(
                  offer.title,
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                    color: AdminColors.textPrimary,
                  ),
                ),
                if (offer.description.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    offer.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AdminColors.textSecondary,
                      height: 1.35,
                    ),
                  ),
                ],
                const SizedBox(height: 12),

                // Sleek Offer Value Box
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: AdminColors.bgPrimary,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0x12FFFFFF)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (offer.isFree)
                              const Text(
                                'BURE · TSh 0',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  color: AdminColors.accentSuccess,
                                ),
                              )
                            else
                              Wrap(
                                spacing: 7,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    fmtTzs(offer.offerPrice),
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w900,
                                      color: AdminColors.accentWarning,
                                    ),
                                  ),
                                  if (offer.originalPrice > offer.offerPrice)
                                    Text(
                                      fmtTzs(offer.originalPrice),
                                      style: const TextStyle(
                                        fontSize: 11.5,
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
                                        color: AdminColors.accentWarning
                                            .withValues(alpha: 0.18),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '-${offer.discountPercent}%',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w900,
                                          color: AdminColors.accentWarning,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            const SizedBox(height: 3),
                            Text(
                              'Inaisha: ${_formatExpirySmart(offer.expiresAt)}',
                              style: TextStyle(
                                fontSize: 11,
                                color: offer.isExpired
                                    ? AdminColors.accentDanger
                                    : AdminColors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x1A38BDF8),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: const Color(0x3338BDF8),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.schedule_rounded,
                              size: 13.5,
                              color: Color(0xFF38BDF8),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              offer.periodLabel,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF38BDF8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Claims Progress Bar
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        offer.maxClaims > 0
                            ? 'Waliopokea: ${offer.claimedCount} / ${offer.maxClaims}'
                            : 'Waliopokea: ${offer.claimedCount} (Bila kikomo)',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AdminColors.textSecondary,
                        ),
                      ),
                    ),
                    if (offer.maxClaims > 0 && offer.remainingClaims != null)
                      Text(
                        '${offer.remainingClaims} zimebaki',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: offer.isExhausted
                              ? AdminColors.accentDanger
                              : accent,
                        ),
                      ),
                  ],
                ),
                if (offer.maxClaims > 0) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                      backgroundColor: const Color(0x14FFFFFF),
                      color: offer.isExhausted ? AdminColors.accentDanger : accent,
                    ),
                  ),
                ],
                const SizedBox(height: 12),

                // Clean Action Footer
                Row(
                  children: [
                    Expanded(
                      child: _tonalActionBtn(
                        icon: Icons.edit_outlined,
                        label: 'Hariri',
                        onTap: () => _openEditor(editing: offer),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _tonalActionBtn(
                        icon: Icons.people_outline_rounded,
                        label: 'Watu (${offer.claimedCount})',
                        onTap: () => _openClaimsSheet(offer),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => _deleteOffer(offer),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 38,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AdminColors.accentDanger.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AdminColors.accentDanger.withValues(alpha: 0.25),
                          ),
                        ),
                        child: const Icon(
                          Icons.delete_outline_rounded,
                          size: 17,
                          color: AdminColors.accentDanger,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill(String label, Color color, {IconData? icon, bool liveDot = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.32)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (liveDot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
          ] else if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _tonalActionBtn({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: const Color(0x0FFFFFFF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0x14FFFFFF)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: AdminColors.textPrimary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AdminColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GradientCtaButton extends StatelessWidget {
  const _GradientCtaButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: Ink(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)],
            ),
            borderRadius: BorderRadius.circular(13),
            boxShadow: const [
              BoxShadow(
                color: Color(0x4D6366F1),
                blurRadius: 16,
                offset: Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Colors.white, size: 19),
              const SizedBox(width: 7),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModernOfferComposerDialog extends StatefulWidget {
  const _ModernOfferComposerDialog({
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
  State<_ModernOfferComposerDialog> createState() =>
      _ModernOfferComposerDialogState();
}

class _ModernOfferComposerDialogState
    extends State<_ModernOfferComposerDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _origPriceCtrl;
  late final TextEditingController _offerPriceCtrl;
  late final TextEditingController _durationValCtrl;
  late final TextEditingController _maxClaimsCtrl;

  String _offerType = 'free_access';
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
    _expiresAt = e?.expiresAt ?? DateTime.now().add(const Duration(hours: 24));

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
    final initial =
        _expiresAt.isAfter(now) ? _expiresAt : now.add(const Duration(hours: 2));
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
      widget.onToast('Andika kichwa cha ofa.', isError: true);
      return;
    }
    final durationVal = int.tryParse(_durationValCtrl.text.trim()) ?? 0;
    if (durationVal <= 0) {
      widget.onToast('Weka thamani ya muda wa ofa (angalau 1).', isError: true);
      return;
    }
    final maxClaims = int.tryParse(_maxClaimsCtrl.text.trim()) ?? -1;
    if (maxClaims < 0) {
      widget.onToast('Weka idadi sahihi ya nafasi (0 = bila kikomo).',
          isError: true);
      return;
    }
    final origPrice = double.tryParse(_origPriceCtrl.text.trim()) ?? 0;
    final offerPrice = double.tryParse(_offerPriceCtrl.text.trim()) ?? 0;
    if (_offerType == 'price_discount' && offerPrice <= 0) {
      widget.onToast('Weka bei ya ofa kubwa kuliko 0 TZS.', isError: true);
      return;
    }
    if (!_expiresAt.isAfter(DateTime.now())) {
      widget.onToast('Muda wa kuisha ofa lazima uwe baadaye.', isError: true);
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
        publish ? 'Ofa imechapishwa hewani!' : 'Ofa imehifadhiwa kama rasimu.',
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
    final accent =
        isFree ? AdminColors.accentSuccess : AdminColors.accentWarning;
    final orig = double.tryParse(_origPriceCtrl.text.trim()) ?? 0;
    final offer = double.tryParse(_offerPriceCtrl.text.trim()) ?? 0;
    final discPct = (!isFree && orig > 0 && offer > 0 && offer < orig)
        ? (((orig - offer) / orig) * 100).round()
        : 0;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      backgroundColor: AdminColors.bgSecondary,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: Color(0x1FFFFFFF)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 800),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Modern Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 14),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: isFree
                            ? const [Color(0xFF10B981), Color(0xFF06B6D4)]
                            : const [Color(0xFFF59E0B), Color(0xFFEC4899)],
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      isFree
                          ? Icons.card_giftcard_rounded
                          : Icons.local_offer_rounded,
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
                          widget.editing == null ? 'Unda Ofa Mpya' : 'Hariri Ofa',
                          style: const TextStyle(
                            fontSize: 17.5,
                            fontWeight: FontWeight.w900,
                            color: AdminColors.textPrimary,
                          ),
                        ),
                        const Text(
                          'Inaonekana kwa watumiaji wapya na wa bure pekee (sio Premium)',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AdminColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed:
                        _saving ? null : () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            // Form Body
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Segmented Type Switcher
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: AdminColors.bgPrimary,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0x18FFFFFF)),
                      ),
                      child: Row(
                        children: [
                          _typeSegment(
                            selected: isFree,
                            icon: Icons.card_giftcard_rounded,
                            label: 'Tazama Bure',
                            color: AdminColors.accentSuccess,
                            onTap: () =>
                                setState(() => _offerType = 'free_access'),
                          ),
                          const SizedBox(width: 4),
                          _typeSegment(
                            selected: !isFree,
                            icon: Icons.discount_rounded,
                            label: 'Punguzo la Bei',
                            color: AdminColors.accentWarning,
                            onTap: () =>
                                setState(() => _offerType = 'price_discount'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Title & Description
                    _sectionLabel('Taarifa za Ofa'),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _titleCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: _modernInput(
                        label: 'Kichwa cha Ofa',
                        hint: 'mf. Ofa ya Weekend — Tazama Bure!',
                        icon: Icons.title_rounded,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _descCtrl,
                      maxLines: 2,
                      onChanged: (_) => setState(() {}),
                      decoration: _modernInput(
                        label: 'Maelezo mafupi (Hiari)',
                        hint: 'Wahi sasa kabla nafasi hazijaisha!',
                        icon: Icons.notes_rounded,
                      ),
                    ),

                    // Plan & Price (for price_discount)
                    if (!isFree) ...[
                      const SizedBox(height: 18),
                      _sectionLabel('Kifurushi & Bei ya Punguzo (TZS)'),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: [
                          for (final entry in widget.pricing.entries)
                            _selectChip(
                              label:
                                  '${entry.value.name} · ${fmtTzs(entry.value.price)}',
                              selected: _selectedPlanKey == entry.key,
                              onTap: () => _applyPlanPreset(entry.key),
                            ),
                          _selectChip(
                            label: 'Bei Maalum',
                            selected: _selectedPlanKey == null,
                            onTap: () => _applyPlanPreset(null),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _origPriceCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              onChanged: (_) => setState(() {}),
                              decoration: _modernInput(
                                label: 'Bei ya Kawaida',
                                hint: '25000',
                                icon: Icons.payments_outlined,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _offerPriceCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              onChanged: (_) => setState(() {}),
                              decoration: _modernInput(
                                label: discPct > 0
                                    ? 'Bei ya Ofa (-$discPct%)'
                                    : 'Bei ya Ofa',
                                hint: '10000',
                                icon: Icons.local_offer_rounded,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],

                    // Offer Period (Value + Hours/Days/Weeks Select)
                    const SizedBox(height: 18),
                    _sectionLabel('Muda wa Kufurahia Ofa'),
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
                            decoration: _modernInput(
                              label: 'Thamani',
                              hint: '24',
                              icon: Icons.timer_outlined,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 3,
                          child: Container(
                            height: 52,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: AdminColors.bgPrimary,
                              borderRadius: BorderRadius.circular(13),
                              border: Border.all(
                                color: const Color(0x1EFFFFFF),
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
                        _quickChip('Masaa 6', () {
                          setState(() {
                            _durationUnit = 'hours';
                            _durationValCtrl.text = '6';
                          });
                        }),
                        _quickChip('Masaa 24', () {
                          setState(() {
                            _durationUnit = 'hours';
                            _durationValCtrl.text = '24';
                          });
                        }),
                        _quickChip('Siku 3', () {
                          setState(() {
                            _durationUnit = 'days';
                            _durationValCtrl.text = '3';
                          });
                        }),
                        _quickChip('Wiki 1', () {
                          setState(() {
                            _durationUnit = 'weeks';
                            _durationValCtrl.text = '1';
                          });
                        }),
                        _quickChip('Wiki 2', () {
                          setState(() {
                            _durationUnit = 'weeks';
                            _durationValCtrl.text = '2';
                          });
                        }),
                      ],
                    ),

                    // Max Claims
                    const SizedBox(height: 18),
                    _sectionLabel('Idadi ya Nafasi (Max Claims)'),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _maxClaimsCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) => setState(() {}),
                      decoration: _modernInput(
                        label: 'Idadi ya watumiaji (0 = bila kikomo)',
                        hint: '100',
                        icon: Icons.groups_rounded,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final n in [20, 50, 100, 250, 500, 0])
                          _quickChip(
                            n == 0 ? 'Bila kikomo' : 'Watu $n',
                            () => setState(() => _maxClaimsCtrl.text = '$n'),
                          ),
                      ],
                    ),

                    // Expiry Date & Time
                    const SizedBox(height: 18),
                    _sectionLabel('Muda wa Kuisha Ofa'),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: _pickExpiryDateTime,
                      borderRadius: BorderRadius.circular(13),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 13,
                        ),
                        decoration: BoxDecoration(
                          color: AdminColors.bgPrimary,
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(color: const Color(0x1EFFFFFF)),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.event_available_rounded,
                              color: Color(0xFF818CF8),
                              size: 19,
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
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0x1F818CF8),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                'Badili',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF818CF8),
                                ),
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
                        _quickChip('+Masaa 6', () {
                          setState(() => _expiresAt =
                              DateTime.now().add(const Duration(hours: 6)));
                        }),
                        _quickChip('+Masaa 24', () {
                          setState(() => _expiresAt =
                              DateTime.now().add(const Duration(hours: 24)));
                        }),
                        _quickChip('+Siku 3', () {
                          setState(() => _expiresAt =
                              DateTime.now().add(const Duration(days: 3)));
                        }),
                        _quickChip('+Siku 7', () {
                          setState(() => _expiresAt =
                              DateTime.now().add(const Duration(days: 7)));
                        }),
                      ],
                    ),

                    // Sleek Live Popup Preview
                    const SizedBox(height: 20),
                    _sectionLabel('Muonekano wa Popup kwa Mtumiaji'),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: isFree
                              ? const [Color(0xFF0A2E27), Color(0xFF0F172A)]
                              : const [Color(0xFF332307), Color(0xFF0F172A)],
                        ),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              isFree
                                  ? 'OFA YA BURE · CHANNELS ZOTE'
                                  : discPct > 0
                                      ? 'PUNGUZO -$discPct% OFF'
                                      : 'PUNGUZO MAALUM',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.7,
                                color: accent,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _titleCtrl.text.trim().isEmpty
                                ? 'Kichwa cha ofa kitaonekana hapa'
                                : _titleCtrl.text.trim(),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            isFree
                                ? 'BURE · ${_periodPreview()}'
                                : '${fmtTzs(offer)} · ${_periodPreview()}',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w900,
                              color: accent,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Nafasi: ${_maxClaimsCtrl.text.trim() == '0' ? 'Bila kikomo' : _maxClaimsCtrl.text.trim()} · Inaisha ${_formatDateTime(_expiresAt)}',
                            textAlign: TextAlign.center,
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

            // Footer Actions
            Container(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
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
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                      child: const Text(
                        'Rasimu',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: _saving ? null : () => _submit(publish: true),
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: const Color(0xFF0A0E17),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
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
                          : const Icon(Icons.rocket_launch_rounded, size: 18),
                      label: Text(
                        widget.editing == null
                            ? 'Chapisha Ofa Sasa'
                            : 'Hifadhi & Chapisha',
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

  Widget _typeSegment({
    required bool selected,
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 170),
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.18) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? color : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: selected ? color : AdminColors.textSecondary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: selected ? color : AdminColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w800,
        color: AdminColors.textPrimary,
        letterSpacing: 0.2,
      ),
    );
  }

  InputDecoration _modernInput({
    required String label,
    required String hint,
    required IconData icon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: const TextStyle(fontSize: 12.5, color: AdminColors.textSecondary),
      hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
      prefixIcon: Icon(icon, size: 18, color: AdminColors.textSecondary),
      filled: true,
      fillColor: AdminColors.bgPrimary,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: Color(0x1EFFFFFF)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: Color(0x1EFFFFFF)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: AdminColors.accentPrimary, width: 1.5),
      ),
    );
  }

  Widget _selectChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? AdminColors.accentWarning.withValues(alpha: 0.18)
              : AdminColors.bgPrimary,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AdminColors.accentWarning : const Color(0x1AFFFFFF),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: selected ? AdminColors.accentWarning : AdminColors.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _quickChip(String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0x0FFFFFFF),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0x18FFFFFF)),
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
      backgroundColor: AdminColors.bgSecondary,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: Color(0x1AFFFFFF)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 560),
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
                          widget.offer.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Waliopokea ofa: ${_claims.length}',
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
            const Divider(height: 1),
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
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(
                                  color: const Color(0x14FFFFFF),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: AdminColors.accentSuccess
                                          .withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(
                                      Icons.verified_user_rounded,
                                      color: AdminColors.accentSuccess,
                                      size: 18,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          c.userName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13.5,
                                          ),
                                        ),
                                        Text(
                                          '${c.deviceId}${c.phone.isNotEmpty && c.phone != 'N/A' ? ' · ${c.phone}' : ''}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: AdminColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _formatDateTime(c.claimedAt),
                                    style: const TextStyle(
                                      fontSize: 10.5,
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

String _formatExpirySmart(DateTime dt) {
  final diff = dt.difference(DateTime.now());
  if (diff.isNegative) return 'Imeisha (${_formatDateTime(dt)})';
  if (diff.inHours < 24) {
    final h = diff.inHours;
    final m = diff.inMinutes % 60;
    return h > 0 ? 'Baada ya saa $h dak $m' : 'Baada ya dak $m';
  }
  return _formatDateTime(dt);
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
