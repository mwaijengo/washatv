import '../utils/tzs_format.dart';

class PromoOffer {
  const PromoOffer({
    required this.id,
    required this.title,
    required this.description,
    required this.offerType,
    this.planKey,
    required this.originalPrice,
    required this.offerPrice,
    required this.discountPercent,
    required this.durationValue,
    required this.durationUnit,
    required this.maxClaims,
    required this.claimedCount,
    this.remainingClaims,
    required this.expiresAt,
  });

  final String id;
  final String title;
  final String description;
  /// `free_access` or `price_discount`.
  final String offerType;
  final String? planKey;
  final double originalPrice;
  final double offerPrice;
  final int discountPercent;
  final int durationValue;
  /// `hours`, `days`, or `weeks`.
  final String durationUnit;
  final int maxClaims;
  final int claimedCount;
  final int? remainingClaims;
  final DateTime expiresAt;

  bool get isFree => offerType == 'free_access';
  bool get isExpired => !expiresAt.isAfter(DateTime.now());
  bool get isExhausted => maxClaims > 0 && claimedCount >= maxClaims;
  bool get isActive => !isExpired && !isExhausted;

  String get formattedOfferPrice => fmtTzs(offerPrice);
  String get formattedOriginalPrice => fmtTzs(originalPrice);

  String get periodLabel {
    return switch (durationUnit) {
      'hours' => durationValue == 1 ? 'Saa 1' : 'Masaa $durationValue',
      'weeks' => durationValue == 1 ? 'Wiki 1' : 'Wiki $durationValue',
      _ => durationValue == 1 ? 'Siku 1' : 'Siku $durationValue',
    };
  }

  factory PromoOffer.fromJson(Map<String, dynamic> j) {
    DateTime parseExpiry() {
      final ms = (j['expires_at_ms'] as num?)?.toInt();
      if (ms != null && ms > 0) {
        return DateTime.fromMillisecondsSinceEpoch(ms);
      }
      final iso = (j['expires_at'] ?? '').toString().trim();
      return DateTime.tryParse(iso)?.toLocal() ??
          DateTime.now().add(const Duration(hours: 24));
    }

    final maxClaims = (j['max_claims'] as num?)?.toInt() ?? 0;
    final claimed = (j['claimed_count'] as num?)?.toInt() ?? 0;
    final rawRemaining = (j['remaining_claims'] as num?)?.toInt();

    return PromoOffer(
      id: (j['id'] ?? '').toString().trim(),
      title: (j['title'] ?? '').toString().trim(),
      description: (j['description'] ?? '').toString().trim(),
      offerType: (j['offer_type'] ?? 'free_access').toString().trim(),
      planKey: j['plan_key']?.toString().trim(),
      originalPrice: (j['original_price'] as num?)?.toDouble() ?? 0,
      offerPrice: (j['offer_price'] as num?)?.toDouble() ?? 0,
      discountPercent: (j['discount_percent'] as num?)?.toInt() ?? 0,
      durationValue: (j['duration_value'] as num?)?.toInt() ?? 1,
      durationUnit: (j['duration_unit'] ?? 'days').toString().trim(),
      maxClaims: maxClaims,
      claimedCount: claimed,
      remainingClaims: rawRemaining ??
          (maxClaims > 0 ? (maxClaims - claimed).clamp(0, maxClaims) : null),
      expiresAt: parseExpiry(),
    );
  }
}

class ClaimOfferResult {
  const ClaimOfferResult({
    required this.ok,
    required this.message,
    this.premiumUntil,
  });

  final bool ok;
  final String message;
  final DateTime? premiumUntil;
}
