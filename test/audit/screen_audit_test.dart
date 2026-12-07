@Tags(['screen-audit'])
@Timeout(Duration(minutes: 3))
library;

// SCREEN AUDITOR (owner 2026-12-05, after the "4 AI employees" reel: the Auditor checks every page for us).
// Opens EVERY screen route of the real app (real router, real Ask layer, real theme, real fonts) on a small and a
// normal phone, in Telugu and English, and writes what is wrong on each page:
//   crash / error      the page threw while building
//   overflow           text or a row ran out of its box (the yellow-black stripes)
//   small_tap          a button smaller than 48 x 48 (androidTapTargetGuideline)
//   no_label           a button with no name for the screen reader (labeledTapTargetGuideline)
//   low_contrast       text too faint on its background (textContrastGuideline, phone Telugu pass only)
//   overlap            two buttons partly on top of each other (one hides the other)
//   offscreen          a button partly outside the screen
// EYE checks (owner 2026-12-07: "every page must be read by the eye; the cloud must know where things are wrong"):
//   no_eye_bar         the bottom bar (+, eye, mic, send) is missing on a page where it belongs
//   no_help            the page has no screen help: the eye cannot say what the page is for
//   box_no_name        a typing box with no label / hint: the eye cannot say what to write, the Ask bar cannot fill it
//   bar_covers         one of the page's own buttons sits under the bottom bar (cannot be tapped)
// The server is a fake that answers empty data, so pages show their first / empty state.
// Runs ONLY in .github/workflows/screen-audit.yml (tag skipped in dart_test.yaml); the report goes to
// build/screen_audit/report.json and the workflow summary.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/app.dart';
import 'package:podx/config/router/app_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/flags/askodox_release_phase.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/guide/eye_bar.dart' show askodoxEyeBarShownOn;
import 'package:podx/features/guide/in_app_guide.dart' show askodoxGuideIsPrivate;
import 'package:podx/features/guide/screen_help.dart' show askodoxEyeHelpFor;
import 'package:shared_preferences/shared_preferences.dart';

/// Answers every call with empty data of the type the caller asked for; uploads get a fake link.
class _EmptyApi implements ApiClient {
  Future<ApiResult<T>> _empty<T>() async {
    final map = <String, Object?>{};
    if (map is T) return ApiSuccess<T>(map as T);
    final list = <Object?>[];
    if (list is T) return ApiSuccess<T>(list as T);
    return ApiError<T>(const ApiFailure(ApiFailureType.network, message: 'audit: no server'));
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _empty<T>();
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _empty<T>();
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _empty<T>();
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _empty<T>();
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _empty<T>();
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) async =>
      ApiSuccess(Uri.parse('https://example.invalid/$fileName'));
}

/// Every screen route (not a redirect) as a full path pattern (same walk as test/features/guide/screen_help_test.dart).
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

/// A real address for a pattern: every :param = "demo".
String _location(String pattern) => pattern.replaceAll(RegExp(r':[A-Za-z_]+'), 'demo');

class _Pass {
  const _Pass(this.id, this.width, this.height, this.lang, {this.contrast = false});
  final String id;
  final double width;
  final double height;
  final String lang;
  final bool contrast;
}

const _passes = [
  _Pass('phone_te', 360, 780, 'te', contrast: true),
  _Pass('small_te', 320, 640, 'te'),
  _Pass('phone_en', 360, 780, 'en'),
];

final _report = <Map<String, Object?>>[];

Future<void> _loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  var any = false;
  for (final path in files) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    any = true;
  }
  if (any) await loader.load();
}

Future<void> _loadFonts() async {
  // The app's own fonts (pubspec) + Roboto / Material icons from the Flutter SDK, so text is measured like a phone.
  await _loadFont('NotoSansTelugu',
      ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
  await _loadFont('NotoSansDevanagari',
      ['assets/fonts/noto/NotoSansDevanagari-Regular.ttf', 'assets/fonts/noto/NotoSansDevanagari-Bold.ttf']);
  final root = Platform.environment['FLUTTER_ROOT'] ?? '';
  final material = '$root/bin/cache/artifacts/material_fonts';
  await _loadFont('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf']);
  await _loadFont('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
}

/// Global, logical-pixel rect of every tappable node that is on screen.
List<(Rect, String)> _tappables(WidgetTester tester) {
  final out = <(Rect, String)>[];
  for (final view in tester.binding.renderViews) {
    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root == null) continue;
    final dpr = view.flutterView.devicePixelRatio;
    void visit(SemanticsNode node, Matrix4 parent) {
      final transform = parent.clone();
      if (node.transform != null) transform.multiply(node.transform!);
      final data = node.getSemanticsData();
      final hidden = data.flagsCollection.isHidden;
      if (!hidden && !node.isMergedIntoParent && data.hasAction(SemanticsAction.tap)) {
        final r = MatrixUtils.transformRect(transform, node.rect);
        final rect = Rect.fromLTRB(r.left / dpr, r.top / dpr, r.right / dpr, r.bottom / dpr);
        final label = [data.label, data.tooltip, data.value].where((s) => s.trim().isNotEmpty).join(' / ');
        if (rect.width > 1 && rect.height > 1) out.add((rect, label.isEmpty ? '(no name)' : label));
      }
      node.visitChildren((child) {
        visit(child, transform);
        return true;
      });
    }

    visit(root, Matrix4.identity());
  }
  return out;
}

String _short(String text, [int max = 300]) {
  final one = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length > max ? '${one.substring(0, max)}…' : one;
}

List<Map<String, Object?>> _layoutProblems(List<(Rect, String)> buttons, Size screen) {
  final out = <Map<String, Object?>>[];
  for (final (r, name) in buttons) {
    if (r.left < -1 || r.right > screen.width + 1) {
      out.add({'kind': 'offscreen', 'what': _short(name, 80), 'rect': _rect(r), 'at': r});
    }
  }
  for (var i = 0; i < buttons.length; i++) {
    for (var j = i + 1; j < buttons.length; j++) {
      final (a, an) = buttons[i];
      final (b, bn) = buttons[j];
      final inter = a.intersect(b);
      if (inter.width <= 2 || inter.height <= 2) continue;
      final small = math.min(a.width * a.height, b.width * b.height);
      final shared = inter.width * inter.height;
      if (small <= 0 || shared / small >= 0.95) continue; // one inside the other = a button on a card, not a clash
      out.add({'kind': 'overlap', 'what': '${_short(an, 60)}  ✕  ${_short(bn, 60)}', 'rect': _rect(inter), 'at': inter});
    }
  }
  return out;
}

/// Where in OUR code it happened: the widget Flutter names, else the first app frame of the stack.
String _where(FlutterErrorDetails details) {
  final full = details.toString();
  final widget = RegExp(r'The relevant error-causing widget was:\s*\n\s*(.+)').firstMatch(full);
  if (widget != null) return _short(widget.group(1)!.replaceAll(RegExp(r'file:///\S*?/lib/'), 'lib/'), 160);
  for (final line in '${details.stack ?? ''}'.split('\n')) {
    if (line.contains('package:podx/')) return _short(line.replaceAll(RegExp(r'^#\d+\s+'), ''), 160);
  }
  return '?';
}

/// Which widget is at [r] (hit test at its centre): the nearest string key, then the widget types.
String _who(WidgetTester tester, Rect r) {
  try {
    final result = HitTestResult();
    tester.binding.hitTestInView(result, r.center, tester.view.viewId);
    for (final entry in result.path) {
      final target = entry.target;
      if (target is! RenderObject) continue;
      final creator = target.debugCreator;
      if (creator is! DebugCreator) continue;
      String? key;
      final own = creator.element.widget.key;
      if (own is ValueKey<String>) key = own.value;
      final types = <String>[creator.element.widget.runtimeType.toString()];
      if (key == null) {
        creator.element.visitAncestorElements((e) {
          final k = e.widget.key;
          if (k is ValueKey<String>) {
            key = k.value;
            return false;
          }
          if (types.length < 4) types.add(e.widget.runtimeType.toString());
          return true;
        });
      }
      return [if (key != null) 'key $key', types.join(' < ')].join(' | ');
    }
  } catch (_) {}
  return '?';
}

/// Typing boxes of the page in front that have no label / hint (the eye and the Ask bar cannot name them).
List<Rect> _unnamedBoxes(WidgetTester tester) {
  final out = <Rect>[];
  for (final element in find.byType(EditableText).evaluate()) {
    final box = element.widget as EditableText;
    if (box.obscureText || box.readOnly) continue;
    final route = ModalRoute.of(element);
    if (route == null || !route.isCurrent) continue; // the bottom bar's own box, a page behind
    var inBar = false;
    var hidden = false;
    element.visitAncestorElements((above) {
      final w = above.widget;
      if (w.key == const Key('askodoxEyeBar') || w.key == const Key('askodoxAskSheet')) inBar = true;
      if (w is Offstage && w.offstage) hidden = true;
      return !inBar && !hidden;
    });
    if (inBar || hidden) continue;
    final d = element.findAncestorWidgetOfExactType<InputDecorator>()?.decoration;
    final label = d?.label;
    final named = [d?.labelText, label is Text ? label.data : null, d?.hintText, d?.helperText]
        .any((t) => (t ?? '').trim().isNotEmpty);
    if (named) continue;
    final render = element.renderObject;
    if (render is RenderBox && render.hasSize && render.attached) {
      out.add(render.localToGlobal(Offset.zero) & render.size);
    }
  }
  return out;
}

final _rectRe = RegExp(r'Rect\.fromLTRB\(([-\d.]+), ([-\d.]+), ([-\d.]+), ([-\d.]+)\)');

String _rect(Rect r) =>
    '${r.left.round()},${r.top.round()} ${r.width.round()}x${r.height.round()}';

Future<void> _frames(WidgetTester tester, int n) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final container = ProviderContainer();
  final patterns = _screenPaths(container.read(appRouterProvider).configuration.routes)
      .toSet()
      .where((p) => askodoxPhase2 || askodoxRouteShownNow(p))
      .toList()
    ..sort();
  container.dispose();
  final only = Platform.environment['AUDIT_ONLY'] ?? ''; // e.g. "/pos" to audit part of the app

  setUpAll(() async {
    await _loadFonts();
    askodoxApplyOwnerUi(); // the real app: one Ask button on every page
  });

  tearDownAll(() {
    final dir = Directory('build/screen_audit')..createSync(recursive: true);
    File('${dir.path}/report.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert({
      'routes': patterns.length,
      'passes': [for (final p in _passes) p.id],
      'results': _report,
    }));
  });

  for (final pass in _passes) {
    for (final pattern in patterns) {
      if (only.isNotEmpty && !pattern.startsWith(only)) continue;
      testWidgets('${pass.id} $pattern', (tester) async {
        final problems = <Map<String, Object?>>[];
        final errors = <String>[];
        final semantics = tester.ensureSemantics();
        final previous = FlutterError.onError;
        FlutterError.onError = (details) {
          final text = details.exceptionAsString();
          final where = _where(details);
          // A duplicate key names itself only further down the message: keep those lines.
          final keys = text.contains('GlobalKey')
              ? RegExp(r'\[[^\]\n]*(?:GlobalKey|#)[^\]\n]*\]').allMatches(text).map((m) => m.group(0)).toSet().join(' ')
              : '';
          errors.add(text.contains('overflowed')
              ? 'overflow: ${_short(text, 120)} @ $where'
              : '${_short(text, 160)}${keys.isEmpty ? '' : ' keys: ${_short(keys, 240)}'} @ $where');
          previous?.call(details); // the test binding keeps its own record (drained below with takeException)
        };
        try {
          tester.view.physicalSize = Size(pass.width * 3, pass.height * 3);
          tester.view.devicePixelRatio = 3;
          SharedPreferences.setMockInitialValues({
            'askodox.onboarding.complete': true,
            'askodox.auth.token': 'audit-token',
            'askodox.profile.mobile': '919999999999',
            'askodox.profile.name': 'Audit',
            'askodox.locale': pass.lang,
          });
          AskodoxStartupHint.onboardingComplete = true;
          await tester.pumpWidget(ProviderScope(
            overrides: [
              apiClientProvider.overrideWithValue(_EmptyApi()),
              localStoreProvider.overrideWithValue(MemoryLocalStore()),
            ],
            child: const PodxApp(),
          ));
          await _frames(tester, 10);
          final router =
              ProviderScope.containerOf(tester.element(find.byType(PodxApp))).read(appRouterProvider);
          router.go(_location(pattern));
          await _frames(tester, 24); // ~1.2 s: first data, first animations
          final landed = router.routerDelegate.currentConfiguration.uri.path;
          if (landed != _location(pattern)) {
            problems.add({'kind': 'redirected', 'what': 'went to $landed'});
          }
          // EYE checks: the bar where it belongs, the page's help, named boxes, nothing hidden under the bar.
          final privatePage = askodoxGuideIsPrivate(landed);
          if (!privatePage && landed == _location(pattern)) {
            if (askodoxEyeHelpFor(pattern) == null) {
              problems.add({'kind': 'no_help', 'what': 'no screen help: the eye cannot say what this page is for'});
            }
            final bar = find.byKey(const Key('askodoxEyeBar'));
            final wantBar = askodoxEyeBarShownOn(pattern, landed);
            if (wantBar && bar.evaluate().isEmpty) {
              problems.add({'kind': 'no_eye_bar', 'what': 'bottom bar (+ / eye / mic / send) missing'});
            }
            if (bar.evaluate().isNotEmpty) {
              final barRect = tester.getRect(bar.first);
              for (final (r, name) in _tappables(tester)) {
                if (barRect.contains(r.center) || r.bottom <= barRect.top + 2) continue; // the bar's own / above it
                // A node as big as the screen is a page / overlay layer (the bar's own box reports one), not a button.
                if (r.width * r.height >= 0.8 * pass.width * pass.height) continue;
                final inter = r.intersect(barRect);
                if (inter.height > 4 && inter.width > 4) {
                  problems.add({'kind': 'bar_covers', 'what': '${_short(name, 60)} under the bar', 'rect': _rect(r),
                      'who': _who(tester, r)});
                }
              }
            }
            for (final r in _unnamedBoxes(tester)) {
              problems.add({'kind': 'box_no_name', 'what': 'typing box without a label / hint', 'rect': _rect(r),
                  'who': _who(tester, r)});
            }
          }
          for (final p in _layoutProblems(_tappables(tester), Size(pass.width, pass.height))) {
            problems.add({...p, 'who': p['at'] is Rect ? _who(tester, p['at']! as Rect) : '?'}..remove('at'));
          }
          final checks = <(String, AccessibilityGuideline)>[
            ('small_tap', androidTapTargetGuideline),
            ('no_label', labeledTapTargetGuideline),
            if (pass.contrast) ('low_contrast', textContrastGuideline),
          ];
          for (final (kind, guideline) in checks) {
            try {
              final result = await guideline.evaluate(tester);
              if (!result.passed) {
                for (final line in (result.reason ?? '').split('\n').where((l) => l.trim().isNotEmpty).take(12)) {
                  if (line.startsWith('See also') || line.startsWith('The computed colors')) continue;
                  final m = _rectRe.firstMatch(line);
                  final at = m == null
                      ? ''
                      : ' @ ${_who(tester, Rect.fromLTRB(double.parse(m.group(1)!), double.parse(m.group(2)!), double.parse(m.group(3)!), double.parse(m.group(4)!)))}';
                  problems.add({'kind': kind, 'what': '${_short(line, 200)}$at'});
                }
              }
            } catch (error) {
              problems.add({'kind': 'check_failed', 'what': '$kind: ${_short('$error', 160)}'});
            }
          }
        } catch (error) {
          errors.add('audit: ${_short('$error')}');
        } finally {
          FlutterError.onError = previous;
        }
        for (var e = tester.takeException(); e != null; e = tester.takeException()) {} // already in errors
        for (final e in errors) {
          final kind = e.startsWith('overflow:')
              ? 'overflow'
              : (e.contains('MissingPluginException') ? 'platform' : 'error');
          problems.add({'kind': kind, 'what': e});
        }
        _report.add({'pass': pass.id, 'route': pattern, 'problems': problems});
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
        for (var e = tester.takeException(); e != null; e = tester.takeException()) {} // leaving the page is not audited
        semantics.dispose();
        tester.view.reset();
      });
    }
  }
}
