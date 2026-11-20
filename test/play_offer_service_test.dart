import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_craft/l10n/generated/app_localizations_en.dart';
import 'package:pdf_craft/models/play_offer.dart';
import 'package:pdf_craft/singletons/play_offer_service.dart';
import 'package:pdf_craft/widgets/offer_banner.dart';

class _FakeSource implements PlayOfferSource {
  final List<PlayOffer> offers;
  _FakeSource(this.offers);
  @override
  Future<List<PlayOffer>> query(Set<String> productIds) async => offers;
}

PlayOffer _offer(String product, int percent, {DateTime? start, DateTime? end, String? tag}) =>
    PlayOffer.fromMap({
      'productId': product,
      'offerId': 'o-$product-$percent',
      'offerToken': 't',
      'offerTags': [if (tag != null) tag],
      'formattedPrice': '₹99',
      'priceMicros': 99000000,
      'currency': 'INR',
      'fullPriceMicros': 129000000,
      'percentDiscount': percent,
      'startMillis': start?.millisecondsSinceEpoch,
      'endMillis': end?.millisecondsSinceEpoch,
    })!;

void main() {
  final now = DateTime(2026, 11, 20, 12);

  test('base purchase option without an offer id is not an offer', () {
    expect(PlayOffer.fromMap({'productId': 'p', 'offerToken': 't'}), isNull);
  });

  test('percentage is derived from the full price for amount-off offers', () {
    final o = PlayOffer.fromMap({
      'productId': 'p', 'offerId': 'o', 'offerToken': 't',
      'priceMicros': 75000000, 'fullPriceMicros': 100000000,
    })!;
    expect(o.percentDiscount, 25);
  });

  test('only offers inside their window and with a discount are live', () async {
    final service = PlayOfferService.forTest(
      _FakeSource([
        _offer('a', 20, end: now.add(const Duration(days: 1))),
        _offer('a', 40, start: now.add(const Duration(hours: 1))), // not started
        _offer('b', 30, end: now.subtract(const Duration(minutes: 1))), // ended
        _offer('c', 0), // no discount
      ]),
      () => now,
    );
    await service.load({'a', 'b', 'c'});
    expect(service.offerFor('a')?.percentDiscount, 20);
    expect(service.offerFor('b'), isNull);
    expect(service.offerFor('c'), isNull);
  });

  test('campaign reports the best discount and the earliest end', () async {
    final service = PlayOfferService.forTest(
      _FakeSource([
        _offer('a', 20, end: now.add(const Duration(days: 2))),
        _offer('b', 40, end: now.add(const Duration(days: 1)), tag: 'diwali'),
      ]),
      () => now,
    );
    await service.load({'a', 'b'});
    final c = service.campaign!;
    expect(c.maxPercent, 40);
    expect(c.endsAt, now.add(const Duration(days: 1)));
    expect(c.tag, 'diwali');
  });

  test('no campaign without live offers', () async {
    final service = PlayOfferService.forTest(_FakeSource(const []), () => now);
    await service.load({'a'});
    expect(service.campaign, isNull);
  });

  test('countdown formatting', () {
    final l10n = AppLocalizationsEn();
    expect(formatOfferRemaining(l10n, now.add(const Duration(days: 2, hours: 4)), now),
        'Ends in 2d 4h');
    expect(formatOfferRemaining(l10n, now.add(const Duration(hours: 3, minutes: 12)), now),
        'Ends in 3h 12m');
    expect(formatOfferRemaining(l10n, now.add(const Duration(seconds: 20)), now), 'Ends in 1m');
    expect(formatOfferRemaining(l10n, now.subtract(const Duration(seconds: 1)), now), isNull);
  });
}
