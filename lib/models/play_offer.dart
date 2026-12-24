import 'package:intl/intl.dart';

/// A discount offer configured in Play Console on a one-time credit pack.
///
/// Play owns the price and the window; the app only displays the offer and passes [offerToken]
/// when buying, so the discounted price is what gets charged.
class PlayOffer {
  final String productId;
  final String offerId;
  final String offerToken;
  final List<String> tags;
  final String formattedPrice;
  final int priceMicros;
  final String currency;
  final int? fullPriceMicros;
  final int percentDiscount;
  final DateTime? startsAt;
  final DateTime? endsAt;

  const PlayOffer({
    required this.productId,
    required this.offerId,
    required this.offerToken,
    required this.tags,
    required this.formattedPrice,
    required this.priceMicros,
    required this.currency,
    required this.fullPriceMicros,
    required this.percentDiscount,
    required this.startsAt,
    required this.endsAt,
  });

  /// Null for entries that are not a usable discount (the base purchase option has no offer id).
  static PlayOffer? fromMap(Map<dynamic, dynamic> m) {
    final offerId = m['offerId'] as String?;
    final token = m['offerToken'] as String?;
    if (offerId == null || token == null) return null;
    DateTime? at(Object? ms) =>
        ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
    return PlayOffer(
      productId: m['productId'] as String,
      offerId: offerId,
      offerToken: token,
      tags: (m['offerTags'] as List?)?.cast<String>() ?? const [],
      formattedPrice: m['formattedPrice'] as String? ?? '',
      priceMicros: (m['priceMicros'] as num?)?.toInt() ?? 0,
      currency: m['currency'] as String? ?? '',
      fullPriceMicros: (m['fullPriceMicros'] as num?)?.toInt(),
      percentDiscount: (m['percentDiscount'] as num?)?.toInt() ?? _derivedPercent(m),
      startsAt: at(m['startMillis']),
      endsAt: at(m['endMillis']),
    );
  }

  /// Play reports a percentage only for percentage discounts; an amount-off offer still has a
  /// full price, so the percentage is derived from that.
  static int _derivedPercent(Map<dynamic, dynamic> m) {
    final full = (m['fullPriceMicros'] as num?)?.toInt();
    final price = (m['priceMicros'] as num?)?.toInt();
    if (full == null || price == null || full <= 0 || price >= full) return 0;
    return ((full - price) * 100 / full).round();
  }

  /// A real discount that is running at [now].
  bool isLiveAt(DateTime now) =>
      percentDiscount > 0 &&
      (startsAt == null || !now.isBefore(startsAt!)) &&
      (endsAt == null || now.isBefore(endsAt!));

  /// The undiscounted price in the store currency, for the strike-through label.
  String? get formattedFullPrice {
    final full = fullPriceMicros;
    if (full == null || full <= priceMicros) return null;
    try {
      return NumberFormat.simpleCurrency(name: currency).format(full / 1e6);
    } catch (_) {
      return null;
    }
  }
}
