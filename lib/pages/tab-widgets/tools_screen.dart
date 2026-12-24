import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:pdf_craft/theme/app_semantic_colors.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/routes.dart';
import 'package:pdf_craft/singletons/favorite_tools_service.dart';
import 'package:pdf_craft/singletons/notification_service.dart';
import 'package:pdf_craft/singletons/recent_tools_service.dart';
import 'package:pdf_craft/tools/tool_registry.dart';
import 'package:pdf_craft/utils/debouncer.dart';
import 'package:pdf_craft/widgets/banner_add.dart';
import 'package:pdf_craft/widgets/credit_balance_chip.dart';
import 'package:pdf_craft/widgets/offer_banner.dart';
import 'package:pdf_craft/singletons/credit_service.dart';
import 'package:pdf_craft/theme/app_radius.dart';
import 'package:pdf_craft/l10n/locale_manager.dart';

/// Tools tab. Reads the data-driven [ToolRegistry] (single source of truth) and
/// adds tool search + a "Recently used" shortcut row.
class ToolsScreen extends StatefulWidget {
  const ToolsScreen({super.key});

  @override
  State<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends State<ToolsScreen> {
  final _searchController = TextEditingController();
  final _debouncer = Debouncer(milliseconds: 200);
  String _query = '';

  /// Whether this tab was on screen at the last dependency change — see
  /// [didChangeDependencies], which uses the edge to decide when to drop the query.
  bool _wasVisible = true;

  @override
  void initState() {
    super.initState();
    // Warm the favourites cache so cards can render their star synchronously.
    FavoriteToolsService().load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // This tab lives in a GoRouter shell branch, so its state survives a tab switch. That left a
    // stale query filtering the grid on the next visit — and since the box scrolls away with the
    // rest of the content, the cause was usually off-screen: the tools tab simply looked as if
    // most of the tools had gone missing.
    //
    // An inactive branch is wrapped in `TickerMode(enabled: false)` (go_router's
    // `_buildRouteBranchContainer`), which is the only visibility signal available without adding
    // a dependency or plumbing the index down from MainScreen.
    final visible = TickerMode.valuesOf(context).enabled;
    if (_wasVisible && !visible) _clearSearch();
    _wasVisible = visible;
  }

  /// Drops the query and everything that depends on it. Safe to call from
  /// `didChangeDependencies`: a rebuild always follows it, so no setState is needed.
  void _clearSearch() {
    _searchController.clear();
    _debouncer.cancel();
    _query = '';
  }

  @override
  void dispose() {
    _debouncer.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final searching = _query.trim().isNotEmpty;
    // Only when searching: this ran on every build and the result was discarded whenever the
    // box was empty, which is most of the time.
    final results = searching ? ToolRegistry.search(_query, context: context) : const <ToolDef>[];

    // No AnimatedBuilder on FavoriteToolsService here. It used to wrap this whole
    // CustomScrollView, so toggling one star rebuilt the search field, every category grid,
    // the banner ads and all 61 cards. The two things that actually depend on favourites —
    // the favourites row and each card's star — now listen for themselves.
    return SafeArea(
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(L10n.of(context).toolsAllTools,
                            style: const TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.3)),
                        const SizedBox(width: 8),
                        Text(L10n.of(context).toolsCount(ToolRegistry.tools.length),
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: theme.colorScheme.onSurface
                                    .withValues(alpha: 0.5))),
                      ],
                    ),
                  ),
                  // Live credit balance → tap to earn/buy.
                  const CreditBalanceChip(),
                  const SizedBox(width: 4),
                  // Quick access to everything tools have produced.
                  IconButton(
                    icon: const Icon(Icons.folder_special_outlined),
                    tooltip: L10n.of(context).resultsTitle,
                    onPressed: () =>
                        GoRouter.of(context).pushNamed(AppRoutes.resultsRoute.name),
                  ),
                ],
              ),
            ),
          ),
          // A running Play Console sale; collapses to nothing when there is none.
          const SliverToBoxAdapter(child: OfferBanner()),
          // Search box.
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: L10n.of(context).toolsSearchHint,
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: searching
                      ? IconButton(
                          icon: const Icon(Icons.close),
                          tooltip: L10n.of(context).clear,
                          onPressed: () => setState(_clearSearch),
                        )
                      : null,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.surface)),
                ),
                onChanged: (v) => _debouncer.run(() {
                  if (mounted) setState(() => _query = v);
                }),
              ),
            ),
          ),

          if (searching)
            // Flat search results grid.
            _buildToolsGrid(theme, results)
          else ...[
            // Pinned favourites row (hidden when none).
            SliverToBoxAdapter(
              child: AnimatedBuilder(
                animation: FavoriteToolsService(),
                builder: (context, _) => _FavoriteToolsRow(),
              ),
            ),
            // Recently used row — _RecentToolsRow subscribes to RecentToolsService itself, so
            // it no longer needs an AnimatedBuilder here recreating it (and its future).
            SliverToBoxAdapter(child: _RecentToolsRow()),
            // Category sections.
            for (int i = 0; i < ToolCategories.all.length; i++) ...[
              SliverToBoxAdapter(
                child: _CategorySection(category: ToolCategories.all[i]),
              ),
              // A single inline unit: the main screen already docks an anchored banner, and
              // one every two categories stacked several on screen at once.
              if (i == 1)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: BannerAdd(),
                  ),
                ),
            ],
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  // Sliver grid of tool cards (used for search results).
  Widget _buildToolsGrid(ThemeData theme, List<ToolDef> tools) {
    if (tools.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Center(
            child: Text(L10n.of(context).toolsNoneFound,
                style: TextStyle(
                    color:
                        theme.colorScheme.onSurface.withValues(alpha: 0.5))),
          ),
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverGrid(
        // Cells stay card-sized and the count follows the width, rather than three cells
        // growing to a third of a tablet each.
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: _toolCardExtent,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 0.95,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, i) => ToolCard(
              tool: tools[i], accentColor: tools[i].category.color),
          childCount: tools.length,
        ),
      ),
    );
  }
}

/// Size of one cell in the 3-column tool grid ([_CategorySection] and search results: 16px side
/// padding, 10px spacing, 0.95 aspect ratio). The horizontal Favorites / Recently used rows use
/// the same size — they used a fixed 88px card, narrower than the grid, which clipped the
/// credit-cost badge.
Size _toolCellSize(double availableWidth) {
  const spacing = 10.0;
  const sidePadding = 16.0;
  const aspectRatio = 0.95;
  final gridWidth = availableWidth - sidePadding * 2;
  // The same arithmetic SliverGridDelegateWithMaxCrossAxisExtent uses, so a row's cards are
  // exactly the grid's below them at every width. Taking a width rather than a BuildContext is
  // what lets the caller pass the space it actually has — beside a rail or inside a pane that is
  // not the window.
  final columns = (gridWidth / (_toolCardExtent + spacing)).ceil().clamp(1, 1 << 30);
  final width = (gridWidth - spacing * (columns - 1)) / columns;
  return Size(width, width / aspectRatio);
}

/// Horizontal row of the user's pinned favourite tools (hidden when empty).
/// Toggle a favourite by long-pressing any tool card.
class _FavoriteToolsRow extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final tools = FavoriteToolsService()
        .ids
        .map(ToolRegistry.byId)
        .whereType<ToolDef>()
        .toList(growable: false);
    if (tools.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(children: [
            Icon(Icons.star, size: 16, color: AppSemanticColors.of(context).warning),
            const SizedBox(width: 6),
            Text(L10n.of(context).favorites,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ]),
        ),
        LayoutBuilder(builder: (context, constraints) {
          final cell = _toolCellSize(constraints.maxWidth);
          return SizedBox(
            height: cell.height,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: tools.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, i) => SizedBox(
                  width: cell.width,
                  child: ToolCard(tool: tools[i], accentColor: tools[i].category.color)),
            ),
          );
        }),
      ],
    );
  }
}

/// Widest a tool card may get. Both tool grids use it, so the search results and the category
/// sections stay the same size as each other at every width.
const double _toolCardExtent = 130;

/// Horizontal row of the user's recently used tools (hidden when empty).
///
/// Stateful so the future is created once. As a StatelessWidget it built a new one on every
/// build — and its parent rebuilds often — so each rebuild re-read SharedPreferences and the
/// row flashed back to empty while the read was in flight.
class _RecentToolsRow extends StatefulWidget {
  @override
  State<_RecentToolsRow> createState() => _RecentToolsRowState();
}

class _RecentToolsRowState extends State<_RecentToolsRow> {
  late Future<List<String>> _recentIds = RecentToolsService().getRecentToolIds();

  @override
  void initState() {
    super.initState();
    // Re-read when the service says the list changed, rather than on every build.
    RecentToolsService().addListener(_reload);
  }

  @override
  void dispose() {
    RecentToolsService().removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) setState(() => _recentIds = RecentToolsService().getRecentToolIds());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<String>>(
      future: _recentIds,
      builder: (context, snapshot) {
        final ids = snapshot.data ?? const [];
        final tools = ids
            .map(ToolRegistry.byId)
            .whereType<ToolDef>()
            .toList(growable: false);
        if (tools.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(L10n.of(context).toolsRecentlyUsed,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            // Same cell size as the grid below, so cards (and their cost badge) match exactly.
            LayoutBuilder(builder: (context, constraints) {
              final cell = _toolCellSize(constraints.maxWidth);
              return SizedBox(
                height: cell.height,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: tools.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, i) => SizedBox(
                      width: cell.width,
                      child: ToolCard(tool: tools[i], accentColor: tools[i].category.color)),
                ),
              );
            }),
          ],
        );
      },
    );
  }
}

class _CategorySection extends StatelessWidget {
  final ToolCategory category;

  const _CategorySection({required this.category});

  @override
  Widget build(BuildContext context) {
    final tools = ToolRegistry.byCategory(category);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: category.color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(AppRadius.surface),
                ),
                child: Icon(category.icon, color: category.color, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  category.localizedName(context),
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: category.color,
                      // Tracking breaks the joined headline of Devanagari.
                      letterSpacing: LocaleManager().isHindi ? 0 : 0.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          GridView.extent(
            maxCrossAxisExtent: _toolCardExtent,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 0.95,
            children: tools
                .map((tool) =>
                    ToolCard(tool: tool, accentColor: category.color))
                .toList(),
          ),
        ],
      ),
    );
  }
}

/// A single tappable tool card. Launches the tool's file-picker flow.
class ToolCard extends StatelessWidget {
  final ToolDef tool;
  final Color accentColor;

  const ToolCard({super.key, required this.tool, required this.accentColor});

  Future<void> _toggleFavorite(BuildContext context) async {
    final name = tool.localizedName(context);
    final nowFav = await FavoriteToolsService().toggle(tool.id);
    NotificationService.showSnackbar(
      text: nowFav
          ? L10n.current.toolAddedToFavorites(name)
          : L10n.current.toolRemovedFromFavorites(name),
      kind: nowFav ? SnackKind.success : SnackKind.info,
      duration: const Duration(seconds: 2),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Listens for itself: the star is read below, and this used to depend on an AnimatedBuilder
    // wrapping the entire tools screen.
    return AnimatedBuilder(
      animation: FavoriteToolsService(),
      builder: (context, _) => _card(context),
    );
  }

  Widget _card(BuildContext context) {
    final theme = Theme.of(context);
    final isFav = FavoriteToolsService().isFavorite(tool.id);
    final cost = tool.creditCost;
    // One sentence describing the whole card. Without it a screen reader announced the card as a
    // bare icon name, which said nothing about which of 61 tools the user had landed on, and then
    // read the info badge, cost badge and label as three more unexplained nodes.
    return Semantics(
      button: true,
      label: cost > 0
          ? L10n.of(context).a11yToolCard(
              tool.localizedName(context), _spokenDescription(context), cost)
          : L10n.of(context).a11yToolCardFree(
              tool.localizedName(context), _spokenDescription(context)),
      hint: isFav ? L10n.of(context).a11yFavourited : null,
      // The card now describes itself, so its children are excluded rather than announced one by
      // one. Excluding them also removed the star and info buttons and, with no onTap here, left
      // nothing for a screen reader to activate — so the card carries all three as actions.
      excludeSemantics: true,
      onTap: () => tool.openPicker(context),
      onLongPress: () => _toggleFavorite(context),
      customSemanticsActions: {
        CustomSemanticsAction(
            label: isFav ? L10n.of(context).favRemove : L10n.of(context).favAdd): () =>
            _toggleFavorite(context),
        CustomSemanticsAction(label: L10n.of(context).a11yToolInfo): () => _showInfo(context),
      },
      // Material + InkWell rather than a GestureDetector, so a tap shows a ripple instead of
      // looking like nothing happened while the picker opens.
      child: Material(
        color: theme.cardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.surface),
          side: BorderSide(color: theme.dividerColor),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
        onTap: () => tool.openPicker(context),
        // Kept as a shortcut for anyone who already knows it, but no longer the only way in:
        // the star below is the discoverable one.
        onLongPress: () => _toggleFavorite(context),
        child: Padding(
        padding: const EdgeInsets.all(12),
        child: Stack(
          // Center the icon+label block; the star badge is separately positioned.
          alignment: Alignment.center,
          fit: StackFit.expand,
          // The star overhangs the padding so it sits in the corner rather than inset.
          clipBehavior: Clip.none,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(AppRadius.surface),
                  ),
                  child: Icon(tool.icon, color: accentColor, size: 26),
                ),
                const SizedBox(height: 10),
                Text(
                  tool.localizedName(context),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                      height: 1.3),
                ),
              ],
            ),
            // Info affordance (top-left) — reveals what the tool does.
            if (tool.localizedDescription(context).isNotEmpty)
              Positioned(
                top: -2,
                left: -2,
                // A 40x40 target around a 15px glyph. It used to be a 2px padding around the
                // icon — about 19x19, well under the 48dp guidance and partly overhanging the
                // card — repeated on all 61 cards. The glyph stays the same size so the card
                // does not look different; only the hit area grows, and Semantics gives it a
                // name it did not have.
                child: Semantics(
                  button: true,
                  label: L10n.of(context).a11yToolInfo,
                  child: GestureDetector(
                    onTap: () => _showInfo(context),
                    behavior: HitTestBehavior.opaque,
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Center(
                        child: Icon(Icons.info_outline,
                            size: 15,
                            color: theme.colorScheme.onSurface.withValues(alpha: 0.35)),
                      ),
                    ),
                  ),
                ),
              ),
            // Credit-cost badge — shown for paid tools once prices load.
            //
            // Bottom-right, because top-right now belongs to the favourite star. Between a
            // read-only badge and a control the user taps, the easier corner goes to the
            // control; the star also sat next to the label down here, close enough to read as
            // part of the tool's name.
            Positioned(
              bottom: -2,
              right: -2,
              child: AnimatedBuilder(
                animation: CreditService(),
                builder: (context, _) {
                  final cost = tool.creditCost;
                  if (cost <= 0) return const SizedBox.shrink();
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(AppRadius.surface),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.toll, size: 10, color: accentColor),
                        const SizedBox(width: 2),
                        Text('$cost',
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: accentColor)),
                      ],
                    ),
                  );
                },
              ),
            ),
            // Always shown, filled when favourited and a hollow outline when not.
            //
            // It used to appear only once a tool *was* a favourite, and the only way to make one
            // was a long-press — so the feature was invisible to anyone who had not already
            // found it. An outline star advertises both that favourites exist and how to set one.
            Positioned(
              top: -6,
              right: -6,
              child: Semantics(
                button: true,
                label: isFav ? L10n.of(context).favRemove : L10n.of(context).favAdd,
                child: InkResponse(
                  onTap: () => _toggleFavorite(context),
                  radius: 20,
                  // 44px: as close to the 48dp guideline as the ~110px cell allows without
                  // crowding the icon and label.
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                      isFav ? Icons.star : Icons.star_border,
                      size: 16,
                      color: isFav
                          ? AppSemanticColors.of(context).warning
                          : theme.colorScheme.onSurface.withValues(alpha: 0.35),
                    ),
                  ),
                ),
              ),
            ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  /// The description with any trailing full stop removed.
  ///
  /// The label template supplies its own sentence breaks, so a description that already ends in
  /// a stop produced "…and more.. Free." when read aloud.
  String _spokenDescription(BuildContext context) {
    final text = tool.localizedDescription(context).trim();
    return text.endsWith('.') ? text.substring(0, text.length - 1) : text;
  }

  void _showInfo(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(children: [
          Icon(tool.icon, color: accentColor),
          const SizedBox(width: 10),
          Expanded(
              child: Text(tool.localizedName(dialogContext),
                  style: const TextStyle(fontSize: 17))),
        ]),
        content: Text(tool.localizedDescription(dialogContext),
            style: const TextStyle(height: 1.5)),
        actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text(L10n.of(dialogContext).gotIt))],
      ),
    );
  }
}
