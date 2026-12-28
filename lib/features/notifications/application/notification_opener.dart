import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/navigation/notification_target.dart';
import '../../../core/navigation/open_route.dart';
import '../../../core/navigation/said_words.dart';
import '../../../services/push_registration.dart';
import 'askodox_notifications.dart';

/// ONE place that opens the page of a tapped notification, for the whole app (owner 2026-12-22). It used to live in the
/// Home shell and listen to the signed-in session's own push object: on a page without the shell, or after the session was
/// renewed, a tap opened nothing.
class AskodoxNotificationOpener extends ConsumerStatefulWidget {
  const AskodoxNotificationOpener({super.key, required this.router, required this.child});

  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<AskodoxNotificationOpener> createState() => _AskodoxNotificationOpenerState();
}

class _AskodoxNotificationOpenerState extends ConsumerState<AskodoxNotificationOpener> with WidgetsBindingObserver {
  StreamSubscription<AskodoxPushMessage>? _opened;
  final List<String> _seen = [];

  /// The page opened last, and when: a session change at start builds a new router, which begins at Home.
  String? _last;
  DateTime _lastAt = DateTime(2000);

  /// Tapped while the person was still signing in: opened when the app itself is reached.
  String? _waiting;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.router.routerDelegate.addListener(_flush);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_fromPhone());
      unawaited(_fromPush());
    });
  }

  @override
  void didUpdateWidget(AskodoxNotificationOpener old) {
    super.didUpdateWidget(old);
    if (identical(old.router, widget.router)) return;
    old.router.routerDelegate.removeListener(_flush);
    widget.router.routerDelegate.addListener(_flush);
    if (_last != null && DateTime.now().difference(_lastAt) < const Duration(seconds: 15)) {
      final now = old.router.routerDelegate.currentConfiguration;
      if (now.isNotEmpty && now.last.matchedLocation == Uri.parse(_last!).path) _waiting ??= _last;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _flush());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.router.routerDelegate.removeListener(_flush);
    unawaited(_opened?.cancel());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_fromPhone());
  }

  /// Notifications this phone showed by itself (payments, updates, a push while the app was open).
  Future<void> _fromPhone() async {
    final route = await ref.read(askodoxDeviceNotificationsProvider).consumeLaunchRoute();
    // Any app on the phone can hand over an address: a message's words need this phone's own mark.
    if (route != null) await askodoxTakeMarkedMessage(route);
    if (mounted) _open(askodoxNotificationTarget(route: route));
  }

  /// Notifications Android showed for a push while the app was in the background or closed.
  Future<void> _fromPush() async {
    try {
      final backend = ref.read(askodoxPushBackendProvider);
      if (!await backend.init() || !mounted) return;
      _opened = backend.openedMessages.listen(_take);
      final first = await backend.initialMessage();
      if (first != null) _take(first);
    } catch (_) {
      // Push is best effort; the app never depends on it.
    }
  }

  void _take(AskodoxPushMessage m) {
    if (!mounted) return;
    final id = m.id ?? '';
    if (id.isNotEmpty) {
      if (_seen.contains(id)) return;
      _seen.add(id);
      if (_seen.length > 50) _seen.removeAt(0);
    }
    _open(askodoxNotificationTarget(route: m.route, title: m.title, body: m.body));
  }

  void _open(String? target) {
    if (target == null) return;
    _waiting = target;
    _flush();
  }

  void _flush() {
    final target = _waiting;
    if (target == null || !mounted) return;
    final now = widget.router.routerDelegate.currentConfiguration;
    if (now.isEmpty || now.uri.path.startsWith('/onboarding') || now.uri.path.startsWith('/auth')) return;
    _waiting = null;
    _last = target;
    _lastAt = DateTime.now();
    // Android may have started the app on this very page already (its launch intent carries the route).
    if (now.uri.toString() == target) return;
    final beingBuilt = now.uri.path == '/soon';
    // Never navigate from inside the router's own change.
    scheduleMicrotask(() {
      if (!mounted) return;
      if (beingBuilt) widget.router.go('/'); // never leave the 🚧 page under the message
      askodoxOpenRouteOn(widget.router, target);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
