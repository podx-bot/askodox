import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Outside apps that carry a shop's parcel (owner 2026-12-17: "ask about the delivery apps they have on their phone").
/// Data: a new app = one row. [label] finds an app by its name on the phone when its package name is not known for sure.
/// Food ordering apps (Zomato, Swiggy) are not here: they do not carry another shop's parcel.
class AskodoxDeliveryApp {
  const AskodoxDeliveryApp(this.id, this.name, {this.package = '', this.label = ''});
  final String id, name, package, label;

  AskodoxDeliveryApp at(String package) => AskodoxDeliveryApp(id, name, package: package, label: label);
}

const askodoxDeliveryAppsKnown = [
  AskodoxDeliveryApp('rapido', 'Rapido', package: 'com.rapido.passenger'),
  AskodoxDeliveryApp('porter', 'Porter', package: 'com.theporter.android.customerapp'),
  AskodoxDeliveryApp('uber', 'Uber', package: 'com.ubercab'),
  AskodoxDeliveryApp('borzo', 'Borzo', label: 'borzo'),
];

/// The known delivery apps among the apps on the phone ([{label, package}]).
List<AskodoxDeliveryApp> askodoxDeliveryAppsOn(List<Map<String, String>> phone) => [
      for (final app in askodoxDeliveryAppsKnown)
        for (final p in phone
            .where((p) => app.package.isNotEmpty ? p['package'] == app.package : (p['label'] ?? '').trim().toLowerCase() == app.label)
            .take(1))
          app.at(p['package'] ?? ''),
    ];

const askodoxDeliveryAppsPrefsKey = 'askodox.delivery.apps.v1';

/// What is offered when none of the shop's own people is free.
class AskodoxDeliveryApps {
  const AskodoxDeliveryApps({this.found, this.last = '', this.stopInstall = false});

  /// The delivery apps on this phone; null = the phone did not say.
  final List<AskodoxDeliveryApp>? found;

  /// The app the last parcel was really booked in: offered first.
  final String last;

  /// "Stop" to the install question.
  final bool stopInstall;

  /// None of them is on the phone, for sure.
  bool get none => found != null && found!.isEmpty;

  /// The apps to open, the last one used first.
  List<AskodoxDeliveryApp> get open {
    final all = found ?? askodoxDeliveryAppsKnown.take(2).toList();
    return [...all.where((a) => a.id == last), ...all.where((a) => a.id != last)];
  }

  /// The one app to ask about: not yet refused for this order. Null = nothing to ask.
  AskodoxDeliveryApp? ask([Set<String> refused = const {}]) {
    if (none) return stopInstall || refused.contains('install') ? null : askodoxDeliveryAppsKnown.first;
    return open.where((a) => !refused.contains(a.id)).firstOrNull;
  }
}

/// The apps on the phone ([{label, package}]); null = not known (not Android, an older app, an error).
final askodoxPhoneAppsProvider = Provider<Future<List<Map<String, String>>?> Function()>((_) => () async {
      try {
        final raw = await const MethodChannel('com.askodox.app/phone_os').invokeMethod<List<Object?>>('launcherApps');
        if (raw == null || raw.isEmpty) return null;
        return [
          for (final a in raw)
            if (a is Map) {'label': '${a['label'] ?? ''}', 'package': '${a['package'] ?? ''}'},
        ];
      } catch (_) {
        return null;
      }
    });

class AskodoxDeliveryAppsNotifier extends StateNotifier<AskodoxDeliveryApps> {
  AskodoxDeliveryAppsNotifier(this._phone) : super(const AskodoxDeliveryApps()) {
    look();
  }
  final Future<List<Map<String, String>>?> Function() _phone;

  /// Look again (the page came back: an app may have been installed).
  Future<void> look() async {
    final phone = await _phone();
    var last = state.last;
    var stop = state.stopInstall;
    try {
      final kept = jsonDecode((await SharedPreferences.getInstance()).getString(askodoxDeliveryAppsPrefsKey) ?? '{}');
      if (kept is Map) {
        last = '${kept['last'] ?? last}';
        stop = kept['stop'] == true || stop;
      }
    } catch (_) {}
    if (mounted) {
      state = AskodoxDeliveryApps(found: phone == null ? null : askodoxDeliveryAppsOn(phone), last: last, stopInstall: stop);
    }
  }

  void booked(String id) => _keep(AskodoxDeliveryApps(found: state.found, last: id, stopInstall: state.stopInstall));

  void stopInstall() => _keep(AskodoxDeliveryApps(found: state.found, last: state.last, stopInstall: true));

  Future<void> _keep(AskodoxDeliveryApps next) async {
    state = next;
    try {
      await (await SharedPreferences.getInstance())
          .setString(askodoxDeliveryAppsPrefsKey, jsonEncode({'last': next.last, 'stop': next.stopInstall}));
    } catch (_) {}
  }
}

final askodoxDeliveryAppsProvider = StateNotifierProvider<AskodoxDeliveryAppsNotifier, AskodoxDeliveryApps>(
    (ref) => AskodoxDeliveryAppsNotifier(ref.read(askodoxPhoneAppsProvider)));
