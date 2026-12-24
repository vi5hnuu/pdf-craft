import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf_craft/routes.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/singletons/credit_service.dart';
import 'package:pdf_craft/singletons/play_offer_service.dart';
import 'package:pdf_craft/theme/app_radius.dart';

/// Compact credit-balance pill for app bars. Shows the live balance and opens the
/// Credits (earn/buy) screen when tapped. Rebuilds automatically as the balance changes.
class CreditBalanceChip extends StatelessWidget {
  const CreditBalanceChip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: Listenable.merge([CreditService(), PlayOfferService()]),
      builder: (context, _) => Semantics(
        button: true,
        label: L10n.of(context).creditBalanceA11y(CreditService().balance),
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          onTap: () => context.pushNamed(AppRoutes.creditsRoute.name),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            margin: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.toll,
                    size: 18, color: theme.colorScheme.onPrimaryContainer),
                const SizedBox(width: 4),
                Text(
                  CreditService().loaded ? '${CreditService().balance}' : '–',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 2),
                // A live sale swaps "+" for a tag, so the offer is visible from every app bar.
                PlayOfferService().campaign != null
                    ? Icon(Icons.local_offer,
                        size: 16, color: theme.colorScheme.tertiary)
                    : Icon(Icons.add,
                        size: 16, color: theme.colorScheme.onPrimaryContainer),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
