import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Android back on a page that has nothing under it went straight out of the app (owner phone 2026-12-02:
/// Settings / Profile and many other pages opened with `go`, so back closed ASKODOX and only "+" brought it
/// back). Now: pop when there is a page under this one, else go Home; only Home (and sign-in) closes the app.
///
/// Owner phone 2026-12-22, again: new Androids (predictive back) do not even ask the app when Flutter said "nothing to
/// pop" -- the phone closes it by itself. So the phone is told who handles back after EVERY page change and every
/// dialog / sheet ([askodoxAppHandlesBack]); [navigation] is `MaterialApp.onNavigationNotification`.
class AskodoxBackGoesHome extends RootBackButtonDispatcher {
  AskodoxBackGoesHome(this.router) {
    router.routerDelegate.addListener(tellPhone);
  }

  final GoRouter router;

  static final Expando<AskodoxBackGoesHome> _byRouter = Expando<AskodoxBackGoesHome>();

  /// One dispatcher per router, so a rebuild never registers a second one.
  static AskodoxBackGoesHome of(GoRouter router) => _byRouter[router] ??= AskodoxBackGoesHome(router);

  /// What the page's own navigator last said (a dialog, a sheet, a page under this one, a PopScope).
  bool _canPop = false;

  String get _path => router.routerDelegate.currentConfiguration.uri.path;

  bool navigation(NavigationNotification notification) {
    _canPop = notification.canHandlePop;
    tellPhone();
    return true;
  }

  void tellPhone() {
    final life = WidgetsBinding.instance.lifecycleState;
    if (life == null || life == AppLifecycleState.detached) return; // the engine is not ready yet
    SystemNavigator.setFrameworkHandlesBack(askodoxAppHandlesBack(_path, canPop: _canPop));
  }

  /// Back from another app: a page opened while the engine was not ready is told now.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) tellPhone();
  }

  @override
  Future<bool> didPopRoute() async {
    if (router.canPop()) return super.didPopRoute();
    if (askodoxBackClosesApp(_path)) return super.didPopRoute();
    router.go('/');
    return true;
  }
}

/// Home and the sign-in pages are the only places where back may close the app.
bool askodoxBackClosesApp(String path) =>
    path.isEmpty || path == '/' || path.startsWith('/onboarding') || path.startsWith('/auth');

/// Whether the phone must hand its Back to ASKODOX: always, except on Home / sign-in with nothing open over it.
bool askodoxAppHandlesBack(String path, {required bool canPop}) => canPop || !askodoxBackClosesApp(path);
