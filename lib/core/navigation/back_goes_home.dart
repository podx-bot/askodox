import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Android back on a page that has nothing under it went straight out of the app (owner phone 2026-12-02:
/// Settings / Profile and many other pages opened with `go`, so back closed ASKODOX and only "+" brought it
/// back). Now: pop when there is a page under this one, else go Home; only Home (and sign-in) closes the app,
/// and a chat open on Home is closed first ([homeChat]).
///
/// Owner phone 2026-12-22, again: new Androids (predictive back) do not even ask the app when Flutter said "nothing to
/// pop" -- the phone closes it by itself. So the phone is told who handles back after EVERY page change and every
/// dialog / sheet ([askodoxAppHandlesBack]); [navigation] is `MaterialApp.onNavigationNotification`.
class AskodoxBackGoesHome extends RootBackButtonDispatcher {
  AskodoxBackGoesHome(this.router) {
    router.routerDelegate.addListener(_moved);
    homeChat.addListener(tellPhone);
  }

  /// Home tells here how to leave the chat that is open on it (null = no chat open).
  /// Owner 2026-12-22: Back inside a chat closed the whole app; now it closes the chat first.
  static final ValueNotifier<VoidCallback?> homeChat = ValueNotifier<VoidCallback?>(null);

  /// The page the person came to the chat from (Settings -> "Tell a problem"): Back on Home opens it again.
  String? _cameFrom;

  /// Call just before the `go('/')` that carries a page's words into the chat.
  void leavingForChat() {
    final now = router.routerDelegate.currentConfiguration;
    final page = now.isEmpty ? '' : now.last.matchedLocation;
    _cameFrom = page.isEmpty || page == '/' ? null : page;
    tellPhone();
  }

  void _moved() {
    final now = router.routerDelegate.currentConfiguration;
    if (now.isNotEmpty && now.last.matchedLocation != '/') _cameFrom = null; // somewhere else now
    tellPhone();
  }

  bool get _leavesChat => _path == '/' && (_cameFrom != null || homeChat.value != null);

  final GoRouter router;

  static final Expando<AskodoxBackGoesHome> _byRouter = Expando<AskodoxBackGoesHome>();

  /// One dispatcher per router, so a rebuild never registers a second one.
  static AskodoxBackGoesHome of(GoRouter router) => _byRouter[router] ??= AskodoxBackGoesHome(router);

  /// What a navigator last said (a dialog, a sheet, a page under this one, a PopScope). The last word is not enough: a
  /// dialog closed over a sheet says "nothing to pop" while the sheet still stands, so the router is asked too.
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
    SystemNavigator.setFrameworkHandlesBack(askodoxAppHandlesBack(_path, canPop: _canPop || _leavesChat || router.canPop()));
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
    if (_leavesChat) {
      final from = _cameFrom;
      _cameFrom = null;
      if (from != null) {
        unawaited(router.push(from));
      } else {
        homeChat.value?.call();
      }
      return true;
    }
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
