import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// True when [location], after the router's own redirects, opens a page of the bottom-bar shell (Home, Money, the
/// side page, Updates, Profile) -- e.g. `/updates`, `/profile`, or a hidden page the router sends to `/`.
///
/// Such a location must be opened with `go`, never `push`: pushed on top of an inner page, go_router adds a SECOND
/// copy of the shell page with the SAME page key (`ShellRouteMatch.pageKey` is the shell route's hash). The root
/// Navigator then fails its duplicate-page-key check while updating, and every later rebuild shows the red
/// "A GlobalKey was used multiple times inside one widget's child list ... [root] ... HeroControllerScope" box
/// (demo-world phone sweep 2026-12-20; in release the two shells fight over the same GlobalKeys).
bool askodoxLandsInShell(GoRouter router, BuildContext context, String location) {
  try {
    final config = router.configuration;
    final found = config.findMatch(Uri.parse(location));
    final FutureOr<RouteMatchList> redirected = config.redirect(context, found, redirectHistory: <RouteMatchList>[]);
    final list = redirected is RouteMatchList ? redirected : found;
    return !list.isError && list.matches.isNotEmpty && list.matches.first is ShellRouteMatch;
  } catch (_) {
    return false;
  }
}

/// Opens a route that came from outside the page in hand (a tapped notification, a launch intent, a push): a
/// bottom-bar page is opened with `go` (like tapping its tab), any other page is pushed so back returns here.
void askodoxOpenRoute(BuildContext context, String location) => askodoxOpenRouteOn(GoRouter.of(context), location);

/// The same for code above the pages (the notification opener), which has the router but no page context.
void askodoxOpenRouteOn(GoRouter router, String location) {
  final context = router.routerDelegate.navigatorKey.currentContext;
  if (location == '/' || (context != null && askodoxLandsInShell(router, context, location))) {
    router.go(location);
  } else {
    unawaited(router.push(location));
  }
}
