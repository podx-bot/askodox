// DEMO WORLD (owner 2026-12-19): writes every screen route of the app (same walk as test/audit/screen_audit_test.dart)
// to build/demo_world/routes.json, so the phone test (tool/demo_world/phone_sweep.py) opens every page on each
// emulator. Writes a file only; checks that the list is not empty.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/config/router/app_router.dart';
import 'package:podx/core/flags/askodox_release_phase.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<String> _screenPaths(List<RouteBase> routes, [String parent = '']) {
  final out = <String>[];
  for (final r in routes) {
    if (r is GoRoute) {
      final full = r.path.startsWith('/') ? r.path : '${parent == '/' ? '' : parent}/${r.path}';
      if (r.builder != null || r.pageBuilder != null) out.add(full);
      out.addAll(_screenPaths(r.routes, full));
    } else if (r is ShellRouteBase) {
      out.addAll(_screenPaths(r.routes, parent));
    }
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  test('every screen route is listed for the demo-world phone test', () {
    final container = ProviderContainer();
    final all = _screenPaths(container.read(appRouterProvider).configuration.routes).toSet().toList()..sort();
    container.dispose();
    final shown = all.where((p) => askodoxPhase2 || askodoxRouteShownNow(p)).toList();
    final dir = Directory('build/demo_world')..createSync(recursive: true);
    File('${dir.path}/routes.json')
        .writeAsStringSync(const JsonEncoder.withIndent(' ').convert({'all': all, 'shown_now': shown}));
    expect(all, isNotEmpty);
  });
}
