import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Android back on a page that has nothing under it went straight out of the app (owner phone 2026-12-02:
/// Settings / Profile and many other pages opened with `go`, so back closed ASKODOX and only "+" brought it
/// back). Now: pop when there is a page under this one, else go Home; only Home (and sign-in) closes the app.
class AskodoxBackGoesHome extends RootBackButtonDispatcher {
  AskodoxBackGoesHome(this.router);

  final GoRouter router;

  static final Expando<AskodoxBackGoesHome> _byRouter = Expando<AskodoxBackGoesHome>();

  /// One dispatcher per router, so a rebuild never registers a second one.
  static AskodoxBackGoesHome of(GoRouter router) => _byRouter[router] ??= AskodoxBackGoesHome(router);

  @override
  Future<bool> didPopRoute() async {
    if (router.canPop()) return super.didPopRoute();
    final path = router.routerDelegate.currentConfiguration.uri.path;
    if (askodoxBackClosesApp(path)) return super.didPopRoute();
    router.go('/');
    return true;
  }
}

/// Home and the sign-in pages are the only places where back may close the app.
bool askodoxBackClosesApp(String path) =>
    path.isEmpty || path == '/' || path.startsWith('/onboarding') || path.startsWith('/auth');
