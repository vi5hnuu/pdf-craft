import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/routes.dart';
import 'package:pdf_craft/singletons/play_offer_service.dart';
import 'package:pdf_craft/theme/app_radius.dart';

/// "Ends in 2d 4h" / "3h 12m" / "12m", or null once the time has passed.
String? formatOfferRemaining(AppLocalizations l10n, DateTime endsAt, DateTime now) {
  final left = endsAt.difference(now);
  if (left.isNegative) return null;
  final String time;
  if (left.inDays > 0) {
    time = l10n.offerDaysHours(left.inDays, left.inHours % 24);
  } else if (left.inHours > 0) {
    time = l10n.offerHoursMinutes(left.inHours, left.inMinutes % 60);
  } else {
    time = l10n.offerMinutes(left.inMinutes < 1 ? 1 : left.inMinutes);
  }
  return l10n.offerEndsIn(time);
}

/// Rebuilds [builder] every minute while mounted, so countdowns move and an offer that ends
/// while the screen is open disappears on its own.
class MinuteTicker extends StatefulWidget {
  final WidgetBuilder builder;
  const MinuteTicker({super.key, required this.builder});

  @override
  State<MinuteTicker> createState() => _MinuteTickerState();
}

class _MinuteTickerState extends State<MinuteTicker> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// The running Play Console sale, as a tappable banner that opens the credits screen.
///
/// Renders nothing when no pack is discounted, so it can be placed unconditionally.
/// [compact] drops the call-to-action button for tight spots.
class OfferBanner extends StatelessWidget {
  final bool compact;

  /// Off on the credits screen itself, where the packs are already on screen.
  final bool tappable;
  final EdgeInsetsGeometry margin;

  const OfferBanner({
    super.key,
    this.compact = false,
    this.tappable = true,
    this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 8),
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: PlayOfferService(),
      builder: (context, _) => MinuteTicker(builder: (context) {
        final campaign = PlayOfferService().campaign;
        if (campaign == null) return const SizedBox.shrink();
        return _content(context, campaign);
      }),
    );
  }

  Widget _content(BuildContext context, OfferCampaign campaign) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final scheme = theme.colorScheme;
    final title = campaign.tag == null
        ? l10n.offerTitle(campaign.maxPercent)
        : l10n.offerTitleNamed(_titleCase(campaign.tag!), campaign.maxPercent);
    final subtitle = campaign.endsAt == null
        ? l10n.offerLimitedTime
        : formatOfferRemaining(l10n, campaign.endsAt!, DateTime.now()) ?? l10n.offerLimitedTime;
    void open() => context.pushNamed(AppRoutes.creditsRoute.name);

    return Padding(
      padding: margin,
      child: Material(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(AppRadius.surface),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tappable ? open : null,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: compact ? 10 : 14),
            child: Row(
              children: [
                Icon(Icons.local_offer_outlined, color: scheme.onTertiaryContainer),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: theme.textTheme.titleSmall?.copyWith(
                              color: scheme.onTertiaryContainer, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 2),
                      Row(children: [
                        Icon(Icons.schedule, size: 14, color: scheme.onTertiaryContainer),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(subtitle,
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(color: scheme.onTertiaryContainer)),
                        ),
                      ]),
                    ],
                  ),
                ),
                if (tappable && !compact) ...[
                  const SizedBox(width: 8),
                  FilledButton(onPressed: open, child: Text(l10n.offerCta)),
                ] else if (tappable)
                  Icon(Icons.chevron_right, color: scheme.onTertiaryContainer),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Offer tags are lowercase identifiers in Play Console ("diwali", "new-year").
  static String _titleCase(String tag) => tag
      .split(RegExp(r'[-_ ]+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');
}
