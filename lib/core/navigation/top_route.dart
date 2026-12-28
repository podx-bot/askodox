import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// The page the person really SEES (owner 2026-12-08: "what you show is one thing, what you say is another").
///
/// go_router's `currentConfiguration.fullPath` and `.uri` skip pages opened with `context.push`: on the menu page
/// pushed from the My Business side page they still said `/mode`, so the eye explained the side page while the
/// menu was on screen. This walks into the pushed pages (also inside a shell) and returns the top one.
RouteMatchList askodoxTopRouteList(RouteMatchList config) => _pushedIn(config.matches) ?? config;

RouteMatchList? _pushedIn(List<RouteMatchBase> matches) {
  if (matches.isEmpty) return null;
  final last = matches.last;
  if (last is ImperativeRouteMatch) {
    return last.matches.isError ? null : askodoxTopRouteList(last.matches);
  }
  if (last is ShellRouteMatch) return _pushedIn(last.matches);
  return null;
}

/// Something lies over the pages the router knows: a sheet, a dialog, a page opened by hand (`Navigator.push`).
bool askodoxCovered(NavigatorState? nav) {
  Route<dynamic>? top;
  nav?.popUntil((route) {
    top = route;
    return true; // only looks, closes nothing
  });
  return top != null && top!.settings is! Page;
}

/// (route pattern, real path) of the page in front, e.g. ('/desk/:id/menu', '/desk/b1/menu'). ('', '') when none.
(String, String) askodoxTopRoute(GoRouter? router) {
  final config = router?.routerDelegate.currentConfiguration;
  if (config == null || config.isEmpty) return ('', '');
  final top = askodoxTopRouteList(config);
  return (top.fullPath, top.uri.path);
}
