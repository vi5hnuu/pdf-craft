import 'package:flutter/material.dart';
import 'package:pdf_craft/utils/responsive.dart';
import 'package:pdf_craft/widgets/banner_add.dart';

/// Centres a tool screen's content and caps its width on anything wider than a phone.
///
/// Wraps the whole `Scaffold` body, sticky action bar included, so the bar stays under the column
/// it belongs to instead of stretching away from it.
///
/// Measures its own constraints rather than the window: a [NavigationRail] takes about 80dp, so an
/// 840dp window leaves ~760dp here, and asking `MediaQuery` would decide for space this does not
/// occupy.
class ToolPane extends StatelessWidget {
  final Widget child;

  /// Whether this screen's content is a page canvas rather than a column of controls.
  ///
  /// [kMaxToolContentWidth] is a readability limit for form fields: a line of input wider than
  /// about 720dp is harder to scan, not easier. A page being annotated, cropped or laid out with
  /// form fields is the opposite — it wants every pixel available, and capping it rendered a
  /// 720dp page on a 1280dp tablet with ~280dp of dead margin on each side. The flag lives here
  /// rather than in a second widget so there is one place that decides.
  final bool canvas;

  /// Whether an anchored banner sits under the screen. On by default for control screens, which
  /// is where users spend their time in a tool; off for canvases, where a banner by the page
  /// invites accidental taps mid-drawing, and for screens holding personal details.
  final bool showAd;

  const ToolPane({super.key, required this.child, this.canvas = false, bool? showAd})
      : showAd = showAd ?? !canvas;

  @override
  Widget build(BuildContext context) {
    final content = canvas ? child : _capped(child);
    if (!showAd) return content;
    // One banner per tool screen, decided here rather than placed by each screen. Anchored under
    // the action bar with a gap, never between a control and its button; hidden (kept loaded)
    // while the keyboard is up so it neither squeezes the form nor sits under a typing thumb.
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Column(children: [
      Expanded(child: MediaQuery.removePadding(context: context, removeBottom: true, child: content)),
      Visibility(
        visible: !keyboardUp,
        maintainState: true,
        child: const SafeArea(
          top: false,
          child: Padding(padding: EdgeInsets.only(top: 8), child: BannerAdd(reserveSpace: true)),
        ),
      ),
    ]);
  }

  Widget _capped(Widget child) => LayoutBuilder(
        builder: (context, constraints) {
          if (windowSizeFor(constraints.maxWidth) == WindowSize.compact) return child;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kMaxToolContentWidth),
              child: child,
            ),
          );
        },
      );
}
