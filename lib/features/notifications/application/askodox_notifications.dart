import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/api_client.dart';
import '../../../core/navigation/notification_target.dart';
import '../../../core/navigation/said_words.dart';
import '../../../core/providers/backend_providers.dart';
import '../../growth/application/leads_feed.dart';
import '../../opportunities/data/opportunities_repository.dart';
import '../../orders/data/order_repository.dart';

/// What the user may choose to receive (advanced; all ON by default).
/// `offers` = notifications shops / people send (paid notices, owner 2026-11-24); switching it off stops them.
enum AskodoxUpdateKind { requests, replies, leads, opportunities, notices, offers }

/// Notifications: ON by default; routine ASKODOX updates are SILENT (no
/// sound/vibration). One switch for everyone, per-kind choices only under
/// "Choose what I receive". Persisted on the device.
class AskodoxNotificationSettings {
  const AskodoxNotificationSettings({this.enabled = true, this.muted = const {}});

  final bool enabled;
  final Set<AskodoxUpdateKind> muted;

  bool allows(AskodoxUpdateKind kind) => enabled && !muted.contains(kind);

  AskodoxNotificationSettings copyWith({bool? enabled, Set<AskodoxUpdateKind>? muted}) =>
      AskodoxNotificationSettings(enabled: enabled ?? this.enabled, muted: muted ?? this.muted);

  Map<String, Object?> toJson() => {'enabled': enabled, 'muted': [for (final k in muted) k.name]};

  static AskodoxNotificationSettings fromJson(Map<String, Object?> json) => AskodoxNotificationSettings(
        enabled: json['enabled'] != false,
        muted: {
          for (final name in (json['muted'] as List? ?? const []))
            for (final kind in AskodoxUpdateKind.values)
              if (kind.name == name) kind,
        },
      );
}

class AskodoxNotificationSettingsController extends StateNotifier<AskodoxNotificationSettings> {
  AskodoxNotificationSettingsController({this.sync}) : super(const AskodoxNotificationSettings()) {
    _ready = _load();
  }

  /// Sends the switches to the backend so background pushes obey them too
  /// (best effort; signed-in users only).
  final Future<void> Function(AskodoxNotificationSettings settings)? sync;

  static const _key = 'askodox.notifications.v1';
  late final Future<void> _ready;
  Future<void> get ready => _ready;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null && mounted) {
        state = AskodoxNotificationSettings.fromJson(Map<String, Object?>.from(jsonDecode(raw) as Map));
      }
    } catch (_) {
      // Unreadable settings fall back to the defaults (ON, silent).
    }
  }

  Future<void> setEnabled(bool enabled) => _save(state.copyWith(enabled: enabled));

  Future<void> setKind(AskodoxUpdateKind kind, bool on) =>
      _save(state.copyWith(muted: on ? ({...state.muted}..remove(kind)) : {...state.muted, kind}));

  Future<void> _save(AskodoxNotificationSettings next) async {
    state = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(next.toJson()));
    try {
      await sync?.call(next);
    } catch (_) {
      // Offline: the device copy still applies; the next change syncs.
    }
  }
}

final askodoxNotificationSettingsProvider =
    StateNotifierProvider<AskodoxNotificationSettingsController, AskodoxNotificationSettings>(
  (ref) => AskodoxNotificationSettingsController(sync: (settings) async {
    final session = ref.read(authSessionProvider);
    if (session.user == null) return;
    await ref.read(apiClientProvider).put<Map<String, Object?>>('/api/me/notification-settings',
        body: settings.toJson(), options: ApiRequestOptions(authToken: session.tokenPlaceholder));
  }),
);

/// The Android side (MainActivity): OS permission, settings deep link, the
/// silent "ASKODOX updates" channel, and the route of a tapped notification.
class AskodoxDeviceNotifications {
  const AskodoxDeviceNotifications([this._channel = const MethodChannel('com.askodox.app/device')]);

  final MethodChannel _channel;

  Future<bool?> _call(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<bool>(method, args);
    } catch (_) {
      return null; // not Android / not available: callers treat as unknown
    }
  }

  /// null = unknown (not on a phone); false = the user turned them off in
  /// Android settings (ASKODOX cannot force them on).
  Future<bool?> enabledInSystem() => _call('notificationsEnabled');
  Future<bool?> requestPermission() => _call('requestNotificationPermission');
  Future<void> openSystemSettings() => _call('openNotificationSettings');
  Future<void> openAppSettings() => _call('openAppSettings');

  Future<bool> show({required int id, required String title, required String body, String? route}) async =>
      await _call('showNotification', {
        'id': id, 'title': title, 'body': body, //
        'route': await askodoxMarkedMessage(askodoxNotificationTarget(route: route, title: title, body: body)), 'important': false,
      }) ??
      false;

  Future<String?> consumeLaunchRoute() async {
    try {
      return await _channel.invokeMethod<String>('consumeLaunchRoute');
    } catch (_) {
      return null;
    }
  }
}

final askodoxDeviceNotificationsProvider = Provider<AskodoxDeviceNotifications>((ref) => const AskodoxDeviceNotifications());

/// One real update for the user (never demo data): a request they sent, a
/// request sent to them, or a customer lead for their service.
class AskodoxUpdate {
  const AskodoxUpdate({
    required this.key,
    required this.kind,
    required this.title,
    required this.status,
    required this.route,
    this.source = 'inbox',
    this.at,
  });

  /// Which of the four lists it came from (`mine`, `incoming`, `leads`, `inbox`).
  final String source;
  final String key;
  final AskodoxUpdateKind kind;
  final String title;

  /// Plain words ("Waiting for the seller", "Accepted").
  final String status;
  final String route;
  final DateTime? at;
}

String askodoxOrderStatusWords(String raw, {required bool mine}) => switch (raw.toUpperCase()) {
      'PLACED' => mine ? 'Waiting for the seller to accept' : 'New request -- accept or decline',
      'ACCEPTED' => 'Accepted',
      'REJECTED' => 'Declined',
      'FULFILLED' => 'Completed',
      'CANCELLED' => 'Cancelled',
      'DISPUTED' => 'Problem reported',
      'CLOSED' => 'Closed',
      final other => other.replaceAll('_', ' ').toLowerCase(),
    };

/// Real updates from the user's own requests, incoming requests, leads and
/// the server inbox (demand opportunities for sellers, in-app notices) --
/// ONE list for every role. Guests have none (identity is needed).
///
/// [leadsWithin] = how old the customer requests may be (Home shows the same ones, leads_feed.dart).
Future<List<AskodoxUpdate>> askodoxLoadUpdates(Ref ref, {Duration leadsWithin = Duration.zero}) async =>
    (await askodoxLookAtUpdates(ref, leadsWithin: leadsWithin)).items;

/// The same, and which lists really answered: "nothing there" and "no answer" are two things.
Future<({List<AskodoxUpdate> items, Set<String> answered})> askodoxLookAtUpdates(Ref ref, {Duration leadsWithin = Duration.zero}) async {
  if (ref.read(authSessionProvider).user == null) return (items: const <AskodoxUpdate>[], answered: const <String>{});
  final orders = ref.read(orderRepositoryProvider);
  final answered = <String>{};
  Future<List<T>> ask<T>(String source, Future<List<T>> Function() list) async {
    try {
      final came = await list();
      answered.add(source);
      return came;
    } catch (_) {
      return <T>[];
    }
  }

  final (mine, incoming, leads, inbox) = await (
    ask('mine', () => orders.myOrders(limit: 30)),
    ask('incoming', () => orders.incomingOrders(limit: 30)),
    ask('leads', () => ref.read(askodoxLeadsFeedProvider.notifier).load(within: leadsWithin)),
    ask('inbox', () => ref.read(opportunitiesRepositoryProvider).inbox()),
  ).wait;
  final items = <AskodoxUpdate>[
    for (final order in mine)
      AskodoxUpdate(
        key: 'order:${order.id}',
        source: 'mine',
        kind: AskodoxUpdateKind.requests,
        title: order.productTitle,
        status: askodoxOrderStatusWords(order.status, mine: true),
        route: '/orders/mine',
        at: order.updatedAt ?? order.createdAt,
      ),
    for (final order in incoming)
      AskodoxUpdate(
        key: 'incoming:${order.id}',
        source: 'incoming',
        kind: AskodoxUpdateKind.replies,
        title: order.productTitle,
        status: askodoxOrderStatusWords(order.status, mine: false),
        route: '/orders/incoming',
        at: order.updatedAt ?? order.createdAt,
      ),
    for (final lead in leads)
      AskodoxUpdate(
        key: 'lead:${lead.requestId}',
        source: 'leads',
        kind: AskodoxUpdateKind.leads,
        title: lead.message,
        status: lead.responded ? 'You replied' : 'A customer needs this -- tap to reply',
        route: '/',
      ),
    for (final entry in inbox)
      AskodoxUpdate(
        key: entry.key,
        kind: entry.kind == 'opportunity' ? AskodoxUpdateKind.opportunities : AskodoxUpdateKind.notices,
        title: entry.title,
        status: entry.status,
        route: entry.route,
        at: entry.at,
      ),
  ]..sort((a, b) => (b.at ?? DateTime(0)).compareTo(a.at ?? DateTime(0)));
  // Without the session's own key nothing was really asked.
  return (items: items, answered: ref.read(askodoxSignedApiProvider).signedIn ? answered : const <String>{});
}

final askodoxUpdatesProvider = FutureProvider.autoDispose<List<AskodoxUpdate>>((ref) {
  ref.watch(authSessionProvider);
  return askodoxLoadUpdates(ref);
});

/// While the app is open (and each time it comes back), new or changed
/// updates are shown as SILENT notifications -- once each, persisted, and
/// only as the user's settings and Android permission allow.
class AskodoxUpdateNotifier {
  AskodoxUpdateNotifier(this._ref);

  final Ref _ref;
  static const _seenKey = 'askodox.updates.seen.v1';

  /// The lists whose first real answer was taken as the start. Kept beside the seen ones, under a name no update can have.
  static const _baseKey = '#base';
  static const _sources = {'mine', 'incoming', 'leads', 'inbox'};

  Future<int> check() async {
    final settings = _ref.read(askodoxNotificationSettingsProvider);
    if (!settings.enabled) {
      // No notifications: only Home still shows the requests.
      if (_ref.read(askodoxSignedApiProvider).signedIn) {
        try {
          await _ref.read(askodoxLeadsFeedProvider.notifier).load(within: askodoxLeadsWithin);
        } catch (_) {} // no answer: Home keeps what it shows
      }
      return 0;
    }
    final look = await askodoxLookAtUpdates(_ref, leadsWithin: askodoxLeadsWithin);
    if (look.answered.isEmpty) return 0; // nobody signed in, or no net: this look says nothing about what is old
    final updates = look.items;
    final prefs = await SharedPreferences.getInstance();
    final seen = Map<String, String>.from(jsonDecode(prefs.getString(_seenKey) ?? '{}') as Map);
    // A list is new here until it has answered once; its old items are only written down, never shown as a burst (full audit
    // 2026-12-28: a first look without net was taken as "there was nothing"). A phone from before that has seen something knows all.
    final base = seen.containsKey(_baseKey) ? {...seen[_baseKey]!.split(',')} : (seen.isEmpty ? <String>{} : {..._sources});
    var shown = 0;
    for (final update in updates) {
      final previous = seen[update.key];
      seen[update.key] = update.status;
      // The first answer of a list only records the current state (no flood of old items).
      if (!base.contains(update.source) || previous == update.status || !settings.allows(update.kind)) continue;
      final ok = await _ref.read(askodoxDeviceNotificationsProvider).show(
            id: update.key.hashCode & 0x7fffffff,
            title: update.title,
            body: update.status,
            route: update.route,
          );
      if (ok) shown++;
    }
    seen[_baseKey] = ({...base, ...look.answered}.toList()..sort()).join(',');
    await prefs.setString(_seenKey, jsonEncode(seen));
    return shown;
  }
}

final askodoxUpdateNotifierProvider = Provider<AskodoxUpdateNotifier>((ref) => AskodoxUpdateNotifier(ref));
