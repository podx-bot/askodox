import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/net/shop_changes_watch.dart';

/// A fake server: each ask takes the next scripted answer (a map, null = error, 'stop' = 401/404).
class _Server {
  _Server(this.answers);
  final List<Object?> answers;
  final asks = <(int, String)>[];

  Future<Map<String, Object?>?> ask(String biz, int since, String boot) async {
    asks.add((since, boot));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (answers.isEmpty) {
      await Future<void>.delayed(const Duration(hours: 1)); // holds like a long wait
      return null;
    }
    final next = answers.removeAt(0);
    if (next == 'stop') throw const AskodoxShopWatchStop();
    return next as Map<String, Object?>?;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => AskodoxShopWatch.live = true);
  tearDown(() => AskodoxShopWatch.live = false);

  AskodoxShopWatch watch(_Server server, List<int> loads) => AskodoxShopWatch(
        businessId: 'b1',
        ask: server.ask,
        onChange: () async => loads.add(loads.length + 1),
        settle: const Duration(milliseconds: 20),
        minGap: const Duration(milliseconds: 30),
        random: Random(1),
      );

  test('off until main() turns it on: the page polls exactly as before', () async {
    AskodoxShopWatch.live = false;
    final server = _Server([]);
    final w = watch(server, [])..start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(server.asks, isEmpty);
    expect(w.healthy, isFalse);
    expect(w.pollDue(), isTrue);
    expect(w.pollDue(), isTrue);
    w.stop();
  });

  test('the first answer only records; a newer version reloads once; then the timer relaxes', () async {
    final server = _Server([
      {'boot': 'A', 'v': 5},
      {'boot': 'A', 'v': 5},
      {'boot': 'A', 'v': 7},
    ]);
    final loads = <int>[];
    final w = watch(server, loads)..start();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(loads, [1], reason: 'one reload for the change to v7, none for the first answer');
    expect(server.asks.first, (-1, ''));
    expect(server.asks[1], (5, 'A'));
    expect(server.asks.last, (7, 'A'));
    expect(w.healthy, isTrue);
    w.markLoaded();
    expect(w.pollDue(), isFalse, reason: 'healthy: no 6 s poll, only the 15 s safety load');
    w.stop();
    expect(w.pollDue(), isTrue);
  });

  test('a server restart (new boot) reloads, spread over a few seconds at most', () async {
    final server = _Server([
      {'boot': 'A', 'v': 9},
      {'boot': 'B', 'v': 0},
    ]);
    final loads = <int>[];
    final w = AskodoxShopWatch(
        businessId: 'b1',
        ask: server.ask,
        onChange: () async => loads.add(1),
        settle: const Duration(milliseconds: 20),
        minGap: const Duration(milliseconds: 30),
        random: _Zero());
    w.start();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(loads, [1]);
    expect(server.asks.last, (0, 'B'));
    w.stop();
  });

  test('errors make it unhealthy so the page polls as before; 401 / 404 stops asking', () async {
    final server = _Server([null]);
    final w = watch(server, [])..start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(w.healthy, isFalse);
    expect(w.pollDue(), isTrue);
    expect(w.pollDue(), isTrue, reason: 'unhealthy: every tick of the old timer loads');
    w.stop();

    final stopped = _Server(['stop']);
    final w2 = watch(stopped, [])..start();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(stopped.asks, hasLength(1));
    expect(w2.healthy, isFalse);
    w2.stop();
  });

  test('a burst of changes and a push for this shop reload once each burst, one at a time', () async {
    final server = _Server([
      {'boot': 'A', 'v': 1},
    ]);
    var running = 0;
    var most = 0;
    var loads = 0;
    final w = AskodoxShopWatch(
        businessId: 'b1',
        ask: server.ask,
        settle: const Duration(milliseconds: 20),
        minGap: const Duration(milliseconds: 30),
        onChange: () async {
          running++;
          most = max(most, running);
          loads++;
          await Future<void>.delayed(const Duration(milliseconds: 60));
          running--;
        });
    w.start();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    AskodoxShopWatch.pushed('/desk/b1');
    AskodoxShopWatch.pushed('/desk/b1');
    AskodoxShopWatch.pushed('/desk/other'); // another shop: ignored
    AskodoxShopWatch.pushed('/orders'); // not a shop route: ignored
    await Future<void>.delayed(const Duration(milliseconds: 40));
    AskodoxShopWatch.pushed('/desk/b1?tab=new'); // arrives while reloading
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(loads, 2);
    expect(most, 1, reason: 'never two reloads at once');
    w.stop();
  });

  testWidgets('in the background nothing loads; coming back reloads once', (tester) async {
    final server = _Server([
      {'boot': 'A', 'v': 1},
    ]);
    final loads = <int>[];
    late AskodoxShopWatch w;
    await tester.runAsync(() async {
      w = watch(server, loads)..start();
      await Future<void>.delayed(const Duration(milliseconds: 60));
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(w.healthy, isFalse);
    expect(w.pollDue(), isFalse);
    await tester.runAsync(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    expect(loads, [1]);
    w.stop();
  });
}

class _Zero implements Random {
  @override
  int nextInt(int max) => 0;
  @override
  double nextDouble() => 0;
  @override
  bool nextBool() => false;
}
