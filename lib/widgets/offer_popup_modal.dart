import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/promo_offer.dart';
import '../services/payment_config.dart';
import '../theme/app_theme.dart';

class OfferPopupModal extends StatefulWidget {
  const OfferPopupModal({
    super.key,
    required this.offer,
    required this.initialName,
    required this.onClaimFree,
    required this.onPayDiscount,
    required this.onClose,
  });

  final PromoOffer offer;
  final String initialName;
  final Future<ClaimOfferResult> Function(PromoOffer offer) onClaimFree;
  final Future<void> Function(PromoOffer offer, String phone, String name) onPayDiscount;
  final VoidCallback onClose;

  @override
  State<OfferPopupModal> createState() => _OfferPopupModalState();
}

class _OfferPopupModalState extends State<OfferPopupModal>
    with SingleTickerProviderStateMixin {
  Timer? _countdownTimer;
  late final AnimationController _entryCtrl;
  late final TextEditingController _nameCtrl;
  final TextEditingController _phoneCtrl = TextEditingController();

  bool _claiming = false;
  bool _showDiscountCheckout = false;
  bool _claimedSuccess = false;
  String? _statusMessage;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(
      text: widget.initialName == 'Mtumiaji' ? '' : widget.initialName,
    );
    _entryCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    )..forward();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _entryCtrl.dispose();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Duration get _remaining {
    final diff = widget.offer.expiresAt.difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  Future<void> _handleFreeClaim() async {
    if (_claiming) return;
    setState(() {
      _claiming = true;
      _errorMessage = null;
    });
    try {
      final res = await widget.onClaimFree(widget.offer);
      if (!mounted) return;
      if (res.ok) {
        setState(() {
          _claiming = false;
          _claimedSuccess = true;
          _statusMessage = res.message;
        });
      } else {
        setState(() {
          _claiming = false;
          _errorMessage = res.message;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _claiming = false;
        _errorMessage = 'Imeshindikana kuchukua ofa. Jaribu tena.';
      });
    }
  }

  Future<void> _handleDiscountPay() async {
    final name = _nameCtrl.text.trim();
    final phone = PaymentConfig.normalizeTzLocalPhone(_phoneCtrl.text) ??
        _phoneCtrl.text.trim();

    if (!PaymentConfig.isValidFullName(name)) {
      setState(() {
        _errorMessage = 'Andika majina yako kamili (angalau majina mawili).';
      });
      return;
    }
    if (!PaymentConfig.isValidTzLocalPhone(phone)) {
      setState(() {
        _errorMessage =
            'Weka namba sahihi ya simu (mf. 0712345678 au 0612345678).';
      });
      return;
    }

    setState(() {
      _claiming = true;
      _errorMessage = null;
    });
    try {
      await widget.onPayDiscount(widget.offer, phone, name);
    } finally {
      if (mounted) setState(() => _claiming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final offer = widget.offer;
    final isFree = offer.isFree;
    final accent = isFree ? AppTheme.emerald : AppTheme.gold;
    final rem = _remaining;

    return Positioned.fill(
      child: Material(
        color: const Color(0xCC060911),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
              child: ScaleTransition(
                scale: CurvedAnimation(
                  parent: _entryCtrl,
                  curve: Curves.easeOutBack,
                ),
                child: FadeTransition(
                  opacity: _entryCtrl,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 410),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: isFree
                              ? const [
                                  Color(0xFF0A2E27),
                                  Color(0xFF111926),
                                  Color(0xFF0C121D),
                                ]
                              : const [
                                  Color(0xFF332407),
                                  Color(0xFF151926),
                                  Color(0xFF0C121D),
                                ],
                        ),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.55),
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.24),
                            blurRadius: 34,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: Stack(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
                            child: _claimedSuccess
                                ? _buildSuccessBody(accent)
                                : _buildOfferBody(offer, isFree, accent, rem),
                          ),
                          Positioned(
                            top: 10,
                            right: 10,
                            child: IconButton(
                              onPressed: widget.onClose,
                              style: IconButton.styleFrom(
                                backgroundColor: const Color(0x33FFFFFF),
                                foregroundColor: AppTheme.textPrimary,
                              ),
                              icon: const Icon(Icons.close_rounded, size: 19),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSuccessBody(Color accent) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        Container(
          width: 74,
          height: 74,
          decoration: BoxDecoration(
            color: AppTheme.emerald,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: AppTheme.emerald.withValues(alpha: 0.45),
                blurRadius: 24,
              ),
            ],
          ),
          child: const Icon(
            Icons.check_rounded,
            color: AppTheme.background,
            size: 42,
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Hongera Sana!',
          textAlign: TextAlign.center,
          style: AppTheme.displayMedium.copyWith(fontSize: 24),
        ),
        const SizedBox(height: 8),
        Text(
          _statusMessage ??
              'Ofa yako imewashwa! Sasa unaweza kutazama channel zote za HD kwa ${widget.offer.periodLabel}.',
          textAlign: TextAlign.center,
          style: AppTheme.bodyMedium.copyWith(
            fontSize: 14,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 22),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: FilledButton(
            onPressed: widget.onClose,
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.emerald,
              foregroundColor: AppTheme.background,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: const Text(
              'Anza Kutazama Sasa',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOfferBody(
    PromoOffer offer,
    bool isFree,
    Color accent,
    Duration rem,
  ) {
    final progress = offer.maxClaims > 0
        ? (offer.claimedCount / offer.maxClaims).clamp(0.0, 1.0)
        : 0.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top Sparkle / Gift Emblem
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.18),
            shape: BoxShape.circle,
            border: Border.all(color: accent.withValues(alpha: 0.5), width: 1.5),
          ),
          child: Icon(
            isFree ? Icons.card_giftcard_rounded : Icons.local_offer_rounded,
            color: accent,
            size: 32,
          ),
        ),
        const SizedBox(height: 12),

        // Category Pill
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: accent.withValues(alpha: 0.45)),
          ),
          child: Text(
            isFree
                ? 'OFA YA BURE · CHANNELS ZOTE'
                : offer.discountPercent > 0
                    ? 'PUNGUZO MAALUM -${offer.discountPercent}% OFF'
                    : 'OFA YA PUNGUZO LA BEI',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
              color: accent,
              letterSpacing: 0.8,
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Offer Title
        Text(
          offer.title,
          textAlign: TextAlign.center,
          style: AppTheme.displayMedium.copyWith(fontSize: 21, height: 1.2),
        ),
        if (offer.description.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            offer.description,
            textAlign: TextAlign.center,
            style: AppTheme.bodyMedium.copyWith(fontSize: 13),
          ),
        ],
        const SizedBox(height: 16),

        // Price / Period Highlight Box
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: const Color(0x880B0F17),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
          ),
          child: Column(
            children: [
              if (isFree) ...[
                Text(
                  'BURE · TSh 0',
                  style: AppTheme.displayLarge.copyWith(
                    fontSize: 28,
                    color: AppTheme.emerald,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Tazama channel zote bila malipo kwa ${offer.periodLabel}',
                  textAlign: TextAlign.center,
                  style: AppTheme.bodyMedium.copyWith(
                    fontSize: 12.5,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ] else ...[
                if (offer.originalPrice > offer.offerPrice)
                  Text(
                    'Bei ya kawaida: ${offer.formattedOriginalPrice}',
                    style: AppTheme.bodyMedium.copyWith(
                      fontSize: 12.5,
                      color: AppTheme.textMuted,
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                const SizedBox(height: 2),
                Text(
                  offer.formattedOfferPrice,
                  style: AppTheme.displayLarge.copyWith(
                    fontSize: 30,
                    color: AppTheme.gold,
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.cyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Muda wa kutazama: ${offer.periodLabel}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.cyan,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Live Countdown Row
        Row(
          children: [
            Expanded(child: _timeBox('${rem.inDays}', 'Siku')),
            _timeSep(),
            Expanded(child: _timeBox('${rem.inHours % 24}', 'Saa')),
            _timeSep(),
            Expanded(child: _timeBox('${rem.inMinutes % 60}', 'Dak')),
            _timeSep(),
            Expanded(child: _timeBox('${rem.inSeconds % 60}', 'Sek')),
          ],
        ),

        // Remaining Claims Scarcity Bar
        if (offer.maxClaims > 0 && offer.remainingClaims != null) ...[
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Nafasi zilizobaki',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.labelSmall.copyWith(
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${offer.remainingClaims} / ${offer.maxClaims}',
                style: AppTheme.labelSmall.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: (1 - progress).clamp(0.05, 1.0),
              minHeight: 7,
              backgroundColor: AppTheme.white10,
              color: accent,
            ),
          ),
        ],

        // Inline Checkout for Price Discount Offers
        if (!isFree && _showDiscountCheckout) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.white10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Kamilisha Malipo (${offer.formattedOfferPrice})',
                  style: AppTheme.titleMedium.copyWith(fontSize: 13.5),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  style: const TextStyle(fontSize: 13.5),
                  decoration: _fieldDeco(
                    hint: 'Jina kamili (mf. Juma Hassan)',
                    icon: Icons.person_outline_rounded,
                  ),
                ),
                const SizedBox(height: 9),
                TextField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9+]')),
                  ],
                  style: const TextStyle(fontSize: 13.5),
                  decoration: _fieldDeco(
                    hint: 'Namba ya simu (07... au 06...)',
                    icon: Icons.phone_android_rounded,
                  ),
                ),
              ],
            ),
          ),
        ],

        if (_errorMessage != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.danger.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.danger.withValues(alpha: 0.4)),
            ),
            child: Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xFFFCA5A5),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],

        const SizedBox(height: 18),

        // Primary CTA Button
        SizedBox(
          width: double.infinity,
          height: 50,
          child: FilledButton(
            onPressed: _claiming
                ? null
                : isFree
                    ? _handleFreeClaim
                    : _showDiscountCheckout
                        ? _handleDiscountPay
                        : () => setState(() => _showDiscountCheckout = true),
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: AppTheme.background,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: _claiming
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: AppTheme.background,
                    ),
                  )
                : Text(
                    isFree
                        ? 'Chukua Ofa Bure Sasa'
                        : _showDiscountCheckout
                            ? 'Lipa ${offer.formattedOfferPrice} Sasa'
                            : 'Pata Ofa Kwa ${offer.formattedOfferPrice}',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: widget.onClose,
          child: Text(
            'Labda baadaye',
            style: AppTheme.bodyMedium.copyWith(
              fontSize: 12.5,
              color: AppTheme.textMuted,
            ),
          ),
        ),
      ],
    );
  }

  Widget _timeBox(String value, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: AppTheme.white10),
      ),
      child: Column(
        children: [
          Text(
            value.padLeft(2, '0'),
            maxLines: 1,
            style: AppTheme.titleLarge.copyWith(
              fontSize: 15,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.labelSmall.copyWith(fontSize: 9),
          ),
        ],
      ),
    );
  }

  Widget _timeSep() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        ':',
        style: AppTheme.titleLarge.copyWith(
          color: AppTheme.textMuted,
          fontSize: 16,
        ),
      ),
    );
  }

  InputDecoration _fieldDeco({required String hint, required IconData icon}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 12.5),
      prefixIcon: Icon(icon, size: 18, color: AppTheme.cyan),
      filled: true,
      fillColor: AppTheme.background,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppTheme.white10),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppTheme.white10),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppTheme.cyan),
      ),
    );
  }
}
