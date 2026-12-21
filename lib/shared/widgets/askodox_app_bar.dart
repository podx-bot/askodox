import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui/ui_switches.dart';
import '../../features/guide/in_app_guide.dart';
import 'askodox_brand.dart';
import 'askodox_logo.dart';

/// THE top bar of every ASKODOX page (owner 2026-12-09: "the small logo on EVERY page's top bar, from ONE place, so
/// new pages get it by themselves"). It is a plain [AppBar]; only the title is wrapped by [AskodoxBarTitle], which
/// adds the logo tile in front of the page title, or turns a title that starts with the brand name ("ASKODOX
/// వీడియోలు") into the lockup + the rest of the words. Pages never build a bare `AppBar(` (guard:
/// test/shared/brand_lockup_guard_test.dart). Switch: [askodoxBrandInTopBarsOn].
class AskodoxAppBar extends AppBar {
  AskodoxAppBar({
    super.key,
    Widget? title,
    super.leading,
    super.automaticallyImplyLeading,
    super.actions,
    super.bottom,
    super.elevation,
    super.scrolledUnderElevation,
    super.surfaceTintColor,
    super.backgroundColor,
    super.foregroundColor,
    super.centerTitle,
    super.titleSpacing,
    super.toolbarHeight,
    super.titleTextStyle,
    bool brandTile = true,
  }) : super(title: AskodoxBarTitle(title: title, brandTile: brandTile));
}

/// Pages that never get the logo: private pages (sign-in, OTP, payment -- the guide's private list) and live
/// camera / face screens (the picture is the page). Paper (QR posters, bills, PDFs, print) never uses a top bar.
final List<RegExp> askodoxNoBrandRoutes = [
  RegExp(r'^/biz/[^/]+/(staff|op)/(kiosk|checkin)'),
  RegExp(r'^/me/creator-camera'),
  RegExp(r'^/me/camera-ai'),
  RegExp(r'^/pos/[^/]+/camera-ai'),
  RegExp(r'^/pos/[^/]+/camera-study'),
  RegExp(r'^/pos/[^/]+/unload-live'),
  RegExp(r'^/shop-scan'),
  RegExp(r'^/devices/live'),
  RegExp(r'^/tools/(measure-photo|inspect)'),
  RegExp(r'^/face-talk'),
];

bool askodoxBrandHiddenOn(String location) {
  final path = Uri.tryParse(location)?.path ?? location;
  return askodoxGuideIsPrivate(path) || askodoxNoBrandRoutes.any((r) => r.hasMatch(path));
}

/// The words after the brand when a title starts with it ("ASKODOX వీడియోలు" -> "వీడియోలు"); null otherwise.
String? askodoxTitleAfterBrand(String text) {
  final m = RegExp(r'^\s*ASKODOX\b\s*[:·•-]?\s*').firstMatch(text);
  if (m == null) return null;
  return text.substring(m.end);
}

class AskodoxBarTitle extends StatelessWidget {
  const AskodoxBarTitle({super.key, this.title, this.brandTile = true});

  final Widget? title;

  /// False where the bar already draws the ASKODOX logo itself (the Home header: ☰ + the wordmark). Owner phone
  /// 2026-12-09: a second logo tile in front of the ☰ looked ugly -- one logo beside the three lines, never two.
  final bool brandTile;

  String _location(BuildContext context) {
    try {
      return GoRouterState.of(context).uri.toString();
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = title;
    if (!brandTile || !askodoxBrandInTopBarsOn || askodoxBrandHiddenOn(_location(context))) {
      return page ?? const SizedBox.shrink();
    }
    final style = DefaultTextStyle.of(context).style;
    final onDark = (style.color ?? Theme.of(context).colorScheme.onSurface).computeLuminance() > 0.5;
    final size = (style.fontSize ?? 20) * 1.1;

    Widget? named;
    if (page is Text && page.data != null) {
      final rest = askodoxTitleAfterBrand(page.data!);
      if (rest != null) {
        named = Row(mainAxisSize: MainAxisSize.min, children: [
          AskodoxBrand(size: size, onDark: onDark),
          if (rest.isNotEmpty) ...[
            const SizedBox(width: 8),
            Flexible(child: Text(rest, style: page.style, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ]);
      }
    }
    final row = named ??
        Row(mainAxisSize: MainAxisSize.min, children: [
          ClipRRect(
            key: const Key('askodoxBarLogo'),
            borderRadius: BorderRadius.circular(size * 0.24),
            child: AskodoxLogo(size: size),
          ),
          if (page != null) ...[
            const SizedBox(width: 8),
            Flexible(
              child: DefaultTextStyle.merge(maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, child: page),
            ),
          ],
        ]);
    return Semantics(container: true, child: row);
  }
}
