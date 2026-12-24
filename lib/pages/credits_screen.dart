import 'package:dio/dio.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf_craft/models/http_state.dart';
import 'package:flutter/material.dart';
import 'package:pdf_craft/routes.dart';
import 'package:pdf_craft/singletons/auth_service.dart';
import 'package:pdf_craft/theme/app_spacing.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/singletons/credit_service.dart';
import 'package:pdf_craft/singletons/purchase_service.dart';
import 'package:pdf_craft/singletons/rewarded_ad_manager.dart';
import 'package:pdf_craft/singletons/notification_service.dart';
import 'package:pdf_craft/singletons/play_offer_service.dart';
import 'package:pdf_craft/widgets/offer_banner.dart';
import 'package:pdf_craft/theme/app_radius.dart';
import 'package:pdf_craft/utils/ad_units.dart';

/// A credit pack the app sells. Its price always comes from Google Play, in the buyer's
/// currency; there is no local fallback price, which was a rupee figure shown to everyone.
class _Pack {
  final String id;
  final int credits;
  const _Pack(this.id, this.credits);
}

/// Credit wallet: shows the balance and the ways to top up — claim the daily free
/// allowance, watch a rewarded ad, or buy a credit pack (Google Play INAPP). Purchases
/// are verified server-side (the token is redeemed via [CreditService.redeemPurchase]).
class CreditsScreen extends StatefulWidget {
  const CreditsScreen({super.key});

  @override
  State<CreditsScreen> createState() => _CreditsScreenState();
}

class _CreditsScreenState extends State<CreditsScreen> {
  /// The packs the app offers. Ids must match the Play Console INAPP product ids.
  static const _packs = <_Pack>[
    _Pack('pdfcraft_credits_10', 10),
    _Pack('pdfcraft_credits_30', 30),
    _Pack('pdfcraft_credits_60', 60),
  ];

  /// Which action is running, or null. Not a bare `bool`: one shared flag made *every* earn
  /// tile show a spinner whenever any one of them was working, so watching an ad appeared to
  /// also be claiming the daily credit and restoring purchases at the same time. A spinner has
  /// to say which thing is happening.
  String? _running;

  bool get _busy => _running != null;
  bool _isRunning(String action) => _running == action;

  /// Runs [action] with its own spinner, guaranteeing the tile is released afterwards.
  Future<void> _run(String action, Future<void> Function() body) async {
    if (_busy) return;
    setState(() => _running = action);
    try {
      await body();
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  static const _actionDaily = 'daily';
  static const _actionAd = 'ad';
  static const _actionRestore = 'restore';
  static const _actionBuy = 'buy';

  @override
  void initState() {
    super.initState();
    // Ensure IAP is initialized (no-op if already) and refresh balance + costs.
    PurchaseService().init();
    CreditService().load();
    // Retries a rewarded ad that failed to load earlier, so the tile is not dead all session.
    RewardedAdManager().ensureLoaded();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.of(context).credits),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: L10n.of(context).refresh,
            onPressed: () => CreditService().load(),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => CreditService().load(),
        child: AnimatedBuilder(
          // AuthService included so converting lifts the guest gate below without the screen
          // needing to be reopened.
          animation: Listenable.merge(
              [CreditService(), PurchaseService(), AuthService(), PlayOfferService()]),
          builder: (context, _) => ListView(
            padding: AppSpacing.screenPadding,
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              _balanceCard(theme),
              const SizedBox(height: 16),
              const OfferBanner(tappable: false, margin: EdgeInsets.only(bottom: 8)),
              const SizedBox(height: 8),
              Text(L10n.of(context).creditsEarnFree, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              _earnTile(
                icon: Icons.calendar_today_outlined,
                title: L10n.of(context).creditsClaimDaily,
                subtitle: L10n.of(context).creditsClaimDailySub,
                action: _actionDaily,
                onTap: _claimDaily,
              ),
              // Hidden when no rewarded unit is configured, rather than offering a way to
              // earn credits that always fails.
              // `rewardedAvailable` is a compile-time constant that is always true, so this
              // said nothing about whether an ad is actually loaded. With none cached the tile
              // looked ready and a tap fell straight through to a "no ad" snackbar.
              if (AdUnits.rewardedAvailable)
                // Rebuilds when an ad finishes loading. Reading isReady once left the tile
                // saying "ad loading" for as long as the screen stayed open, even after one
                // had arrived.
                ListenableBuilder(
                  listenable: RewardedAdManager(),
                  builder: (context, _) => _earnTile(
                    icon: Icons.smart_display_outlined,
                    title: L10n.of(context).creditsWatchAd,
                    subtitle: L10n.of(context).creditsWatchAdSub,
                    action: _actionAd,
                    onTap: _watchAd,
                    unavailableReason: RewardedAdManager().isReady
                        ? null
                        : L10n.of(context).creditsAdLoading,
                  ),
                ),
              const SizedBox(height: 24),
              Text(L10n.of(context).creditsBuy, style: theme.textTheme.titleMedium),
              // Said up front rather than only in the dialog, so tapping a price is not a
              // surprise. The prices stay visible either way — deciding whether an account is
              // worth it means knowing what a pack costs.
              if (AuthService().isGuest)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    L10n.of(context).creditsSignInToBuy,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              const SizedBox(height: 8),
              ..._packs.map((p) => _packTile(theme, p)),
              if (PurchaseService().initialized && !PurchaseService().available)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    L10n.of(context).creditsIapUnavailable,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              // A user who reinstalled or switched device could previously only wait and hope;
              // the restore ran silently at launch with no way to ask for it again.
              _earnTile(
                icon: Icons.restore,
                title: L10n.of(context).restorePurchasesTitle,
                subtitle: L10n.of(context).restorePurchasesSub,
                action: _actionRestore,
                // No busy guard at all before this: the tile stayed tappable for the whole
                // round trip and showed nothing, so it read as broken and invited repeat taps.
                onTap: () => _run(_actionRestore, () async {
                  final ran = await PurchaseService().restore();
                  await CreditService().refreshBalance();
                  NotificationService.showSnackbar(
                      text: ran ? L10n.current.restorePurchasesDone : L10n.current.creditsIapUnavailable,
                      kind: ran ? SnackKind.success : SnackKind.warning);
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _balanceCard(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [theme.colorScheme.primary, theme.colorScheme.primaryContainer],
        ),
        borderRadius: BorderRadius.circular(AppRadius.surface),
      ),
      child: Row(
        children: [
          Icon(Icons.toll, color: theme.colorScheme.onPrimary, size: 40),
          const SizedBox(width: 16),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(L10n.of(context).creditsYourBalance,
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onPrimary)),
              // A dash until the first load answers: "0 credits" for someone who has credits
              // reads as having lost them.
              Text(
                  CreditService().loaded
                      ? L10n.of(context).creditsCount(CreditService().balance)
                      : '–',
                  style: theme.textTheme.headlineSmall
                      ?.copyWith(color: theme.colorScheme.onPrimary, fontWeight: FontWeight.bold)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _earnTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    /// Identifies this tile's action, so only the tile the user actually tapped spins.
    required String action,
    /// Why the tile cannot be used right now, shown in place of the subtitle. Null means usable.
    String? unavailableReason,
  }) {
    final running = _isRunning(action);
    // Other tiles are disabled while one runs — two of these at once would race over the same
    // balance — but they are not made to look busy, because they are not.
    final disabled = _busy || unavailableReason != null;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        // `enabled` is what actually greys a ListTile out. With only `onTap: null` the tile
        // rendered at full opacity and simply swallowed taps — for up to twelve seconds while
        // the balance was polled — which is exactly "the button looks active but does nothing".
        enabled: !disabled,
        leading: running
            ? const SizedBox(
                width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.2))
            : Icon(icon),
        title: Text(title),
        subtitle: Text(unavailableReason ?? subtitle),
        trailing: disabled ? null : const Icon(Icons.chevron_right),
        onTap: disabled ? null : onTap,
      ),
    );
  }

  Widget _packTile(ThemeData theme, _Pack pack) {
    final product = PurchaseService().product(pack.id); // non-null once the Play product exists
    final l10n = L10n.of(context);
    if (product == null) {
      return Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        child: ListTile(
          enabled: false,
          leading: const Icon(Icons.toll_outlined),
          title: Text(l10n.creditsCount(pack.credits)),
          subtitle: Text(l10n.creditsAvailableSoon),
        ),
      );
    }
    final offer = PlayOfferService().offerFor(pack.id);
    final wasPrice = offer?.formattedFullPrice;
    final scheme = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      // An offer pack is outlined so the eye lands on it before the full-price ones.
      shape: offer == null
          ? null
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.surface),
              side: BorderSide(color: scheme.tertiary, width: 1.5)),
      child: ListTile(
        leading: Icon(Icons.toll_outlined, color: scheme.primary),
        title: Row(children: [
          Flexible(child: Text(l10n.creditsCount(pack.credits))),
          if (offer != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: scheme.tertiary,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
              child: Text(l10n.offerPercentOff(offer.percentDiscount),
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: scheme.onTertiary, fontWeight: FontWeight.bold)),
            ),
          ],
        ]),
        subtitle: offer == null
            ? Text(l10n.creditsOneTime)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (wasPrice != null)
                    Text(l10n.offerWasPrice(wasPrice),
                        style: const TextStyle(decoration: TextDecoration.lineThrough)),
                  if (offer.endsAt != null)
                    MinuteTicker(
                      builder: (context) => Text(
                        formatOfferRemaining(l10n, offer.endsAt!, DateTime.now()) ?? '',
                        style: TextStyle(color: scheme.tertiary, fontWeight: FontWeight.w600),
                      ),
                    ),
                ],
              ),
        isThreeLine: offer != null && wasPrice != null && offer.endsAt != null,
        trailing: FilledButton(
          onPressed: _busy ? null : () => _buy(pack.id),
          child: Text(offer?.formattedPrice ?? product.price),
        ),
      ),
    );
  }

  Future<void> _claimDaily() => _run(_actionDaily, () async {
    try {
      final granted = await CreditService().claimDaily();
      NotificationService.showSnackbar(text: L10n.current.creditsClaimed(granted), kind: SnackKind.success);
    } on DioException catch (e) {
      // Every exception used to become "Already claimed today". With the server unreachable a
      // network failure therefore read as a successful-but-used-up claim, which is both wrong
      // and the most confusing possible wording — it tells the user to come back tomorrow for a
      // problem that a retry would fix.
      final alreadyClaimed = e.response?.statusCode == 409;
      NotificationService.showSnackbar(
        text: alreadyClaimed
            ? L10n.current.creditsAlreadyClaimed
            : HttpState.fromDio(e, L10n.current.errSomethingWrong).error!,
        kind: SnackKind.warning,
      );
    } catch (_) {
      NotificationService.showSnackbar(
          text: L10n.current.errSomethingWrong, kind: SnackKind.warning);
    }
  });

  void _watchAd() {
    if (_busy) return;
    // Not through _run: the ad hands control to Google and reports back through callbacks, so
    // there is no future to await here. Each callback clears the marker.
    setState(() => _running = _actionAd);
    RewardedAdManager().show(
      // The reward is granted by Google's verification callback to the API, not by us,
      // so this waits for the balance to move rather than asking for credits.
      onRewardEarned: () async {
        try {
          final granted = await CreditService().awaitRewardedCredits();
          if (granted > 0) {
            NotificationService.showSnackbar(
                text: L10n.current.creditsEarned(granted), kind: SnackKind.success);
          } else {
            // The poll gives the SSV callback twelve seconds to land. If nothing arrived, the
            // credit is not "on its way" — the grant happens only when Google's callback
            // reaches the API, so if it has not by now it almost certainly never will. Saying
            // "your credits will appear shortly" left people waiting for something that was
            // not coming.
            NotificationService.showSnackbar(
                text: L10n.current.creditsRewardUnconfirmed,
                kind: SnackKind.warning);
          }
        } catch (_) {
          NotificationService.showSnackbar(
              text: L10n.current.creditsCouldNotConfirm,
              kind: SnackKind.warning);
        } finally {
          if (mounted) setState(() => _running = null);
        }
      },
      onUnavailable: () {
        if (mounted) setState(() => _running = null);
        NotificationService.showSnackbar(
            text: L10n.current.creditsNoAd, kind: SnackKind.warning);
      },
    );
  }

  Future<void> _buy(String productId) async {
    // Asked before Play is involved, not after. The server will not credit a guest, and Play
    // would still take the money, so a guest who gets as far as the purchase sheet has been sold
    // something that cannot be delivered — recoverable only by a three-day refund.
    if (AuthService().isGuest) {
      await _offerAccount();
      return;
    }
    return _run(_actionBuy, () async {
      // The result (credit grant) is handled globally by PurchaseService via the purchase
      // stream, so it completes even if the user leaves this screen.
      await PurchaseService().buy(productId);
    });
  }

  /// Invites a guest to create an account, which is what makes buying possible.
  ///
  /// Conversion keeps the same account, so their balance comes with them — which is the fact
  /// that makes this a fair thing to ask, and so it is what the dialog leads with.
  Future<void> _offerAccount() async {
    final balance = CreditService().balance;
    final create = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.account_circle_outlined),
        title: Text(L10n.of(ctx).creditsGuestBuyTitle),
        content: Text(balance > 0
            ? L10n.of(ctx).creditsGuestBuyBodyWithCredits(balance)
            : L10n.of(ctx).creditsGuestBuyBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(L10n.of(ctx).notNow),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(L10n.of(ctx).authCreateAccount),
          ),
        ],
      ),
    );
    if (create != true || !mounted) return;
    // The auth route defaults to create mode, which is the mode that converts this guest in
    // place rather than switching to another account and leaving the balance behind.
    context.pushNamed(AppRoutes.authRoute.name);
  }
}
