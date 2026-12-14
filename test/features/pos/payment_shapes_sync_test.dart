import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/payment_shapes_sync.dart';
import 'package:podx/features/pos/data/pos_payment_alerts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api implements ApiClient {
  _Api({this.taken, this.shared = const []});
  final List<String>? taken;
  final List<Map<String, String>> shared;
  final posts = <Object?>[];
  int gets = 0;

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    posts.add(body);
    final sent = ((body as Map)['shapes'] as List).cast<Map>();
    return ApiSuccess<T>(<String, Object?>{'taken': taken ?? [for (final s in sent) '${s['s']}|${s['k']}']} as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    gets++;
    return ApiSuccess<T>(<String, Object?>{'shapes': shared} as T);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('$invocation');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('askodox.test/payment_alerts_shapes');
  late List<MethodCall> calls;
  late List<Map<String, String>> waiting;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    waiting = [
      {'s': 'HDFCBK', 'k': 'your a/c is credited ₹# by from', 'c': 'in'},
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'pendingShapes' => jsonEncode(waiting),
        'clearShapes' => 0,
        'setSharedKinds' => (jsonDecode(call.arguments['shapes'] as String) as List).length,
        _ => null,
      };
    });
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  test('learned shapes are sent, then forgotten; agreed shapes reach the phone once per 6 hours', () async {
    final api = _Api(shared: [
      {'s': 'SBIINB', 'k': 'your a/c is debited ₹# by', 'c': 'out'},
    ]);
    final bridge = AskodoxPaymentAlertsBridge(channel);
    final now = DateTime(2026, 12, 15, 9);
    await askodoxSyncPaymentShapes(api, bridge, now: now);
    expect(api.posts, hasLength(1));
    final cleared = calls.firstWhere((c) => c.method == 'clearShapes');
    expect(cleared.arguments['keys'], ['HDFCBK|your a/c is credited ₹# by from']);
    final set = calls.firstWhere((c) => c.method == 'setSharedKinds');
    expect(jsonDecode(set.arguments['shapes'] as String), [
      {'s': 'SBIINB', 'k': 'your a/c is debited ₹# by', 'c': 'out'},
    ]);
    waiting = [];
    await askodoxSyncPaymentShapes(api, bridge, now: now.add(const Duration(hours: 1)));
    expect(api.gets, 1, reason: 'fetched at most every 6 hours');
    expect(api.posts, hasLength(1), reason: 'nothing waiting = nothing sent');
    await askodoxSyncPaymentShapes(api, bridge, now: now.add(const Duration(hours: 7)));
    expect(api.gets, 2);
  });

  test('an older app without the native part does nothing', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      throw MissingPluginException();
    });
    final api = _Api();
    await askodoxSyncPaymentShapes(api, AskodoxPaymentAlertsBridge(channel));
    expect(api.posts, isEmpty);
    expect(api.gets, 0);
  });
}
