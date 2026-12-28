import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:podx/features/money_home/pay_voice_first_logic.dart';
import 'package:podx/features/money_home/pay_voice_first_screen.dart';

/// Payment voice FIRST (owner 2026-12-13): after sign-in the payment voice is set up before the introduction, one
/// spoken step at a time, answered with అవును / సరిచెయ్యి / కాదు only (owner 2026-12-20).
void main() {
  final fresh = <String, Object?>{
    'listenerDeclared': true,
    'listenerAllowed': false,
    'personalEnabled': false,
    'enabled': false,
    'batteryUnrestricted': false,
    'autostartPage': false,
    'maker': 'samsung',
  };
  final healthy = {...fresh, 'listenerAllowed': true, 'personalEnabled': true, 'batteryUnrestricted': true};

  group('steps', () {
    test('not an Android phone (web / iPhone / tests): nothing to set up, never opened', () {
      expect(askodoxPayVoiceSteps({'unavailable': true}), isEmpty);
      expect(askodoxPayVoiceShouldOpen({'unavailable': true}, AskodoxPayVoiceMemory(), DateTime(2026, 12, 13)), isNull);
    });

    test('a fresh phone: on, permission, battery, sound -- in that order', () {
      expect([for (final s in askodoxPayVoiceSteps(fresh)) s.id], ['on', 'access', 'battery', 'sound']);
      expect(askodoxPayVoiceNext(askodoxPayVoiceSteps(fresh), {})?.id, 'on');
    });

    test('Autostart only on makers that have the page; it and the sound test count once the person did them', () {
      final xiaomi = {...fresh, 'autostartPage': true, 'maker': 'xiaomi'};
      expect([for (final s in askodoxPayVoiceSteps(xiaomi)) s.id], ['on', 'access', 'battery', 'autostart', 'sound']);
      final steps = askodoxPayVoiceSteps({...xiaomi, ...healthy, 'autostartPage': true}, confirmed: {'autostart', 'sound'});
      expect(steps.every((s) => s.done), isTrue);
    });

    test('a build without the listener never asks for it; an older app without the battery key never blocks', () {
      final ids = [for (final s in askodoxPayVoiceSteps({...fresh, 'listenerDeclared': false}..remove('batteryUnrestricted'))) s.id];
      expect(ids.contains('access'), isFalse);
      expect(askodoxPayVoiceSteps({...fresh}..remove('batteryUnrestricted')).firstWhere((s) => s.id == 'battery').done, isTrue);
    });

    test('a phone that already speaks a shop\'s payments (owner / staff) counts as on', () {
      expect(askodoxPayVoiceSteps({...fresh, 'enabled': true}).first.done, isTrue);
    });

    test('కాదు puts one step off; the next one comes', () {
      expect(askodoxPayVoiceNext(askodoxPayVoiceSteps(fresh), {'on'})?.id, 'access');
      expect(askodoxPayVoiceNext(askodoxPayVoiceSteps(fresh), {'on', 'access', 'battery', 'sound'}), isNull);
    });
  });

  group('taps: one tap per line, the exact words on the phone', () {
    test('every step, every maker: the first tap is ASKODOX\'s own Yes, the page steps end with Back', () {
      for (final maker in ['samsung', 'Xiaomi', 'redmi', 'POCO', 'vivo', 'iqoo', 'oppo', 'realme', 'OnePlus', 'motorola', '']) {
        for (final step in ['on', 'access', 'battery', 'autostart', 'grey', 'sound']) {
          for (final te in [true, false]) {
            final taps = askodoxPayVoiceTaps(step, maker: maker, te: te);
            expect(taps, isNotEmpty, reason: '$step $maker');
            expect(taps.first, contains(te ? '"అవును"' : '"Yes"'), reason: '$step $maker');
            if (['access', 'battery', 'autostart', 'grey'].contains(step)) {
              expect(taps.any((t) => t.contains('"Back"')), isTrue, reason: '$step $maker');
            }
          }
        }
      }
    });

    test('notification access: Samsung / Android open the app first; Xiaomi, Vivo, Oppo show a switch in the list', () {
      final samsung = askodoxPayVoiceTaps('access', maker: 'samsung', te: false);
      expect(samsung.join('\n'), contains('"Allow notification access"'));
      expect(samsung.join('\n'), contains('"Allow"'));
      final vivo = askodoxPayVoiceTaps('access', maker: 'vivo', te: false);
      expect(vivo.join('\n'), contains('switch beside "ASKODOX"'));
      final xiaomi = askodoxPayVoiceTaps('access', maker: 'Xiaomi', te: true);
      expect(xiaomi.join('\n'), contains('"OK"'));
    });

    test('Android 11+: ASKODOX\'s own page has one switch, so no maker is sent to a list', () {
      for (final maker in ['samsung', 'Xiaomi', 'vivo', 'motorola']) {
        final en = askodoxPayVoiceTaps('access', maker: maker, te: false, direct: true);
        expect(en, hasLength(4), reason: maker);
        expect(en.join('\n'), isNot(contains('in the list')), reason: maker);
        expect(askodoxPayVoiceSpoken('access', maker: maker, te: false, direct: true), contains(en[1]));
      }
    });

    test('battery names each maker\'s own page words', () {
      expect(askodoxPayVoiceTaps('battery', maker: 'samsung', te: false).join(), contains('"Unrestricted"'));
      expect(askodoxPayVoiceTaps('battery', maker: 'redmi', te: false).join(), contains('"No restrictions"'));
      expect(askodoxPayVoiceTaps('battery', maker: 'vivo', te: false).join(), contains('high background power'));
      expect(askodoxPayVoiceTaps('battery', maker: 'realme', te: false).join(), contains('"Allow background activity"'));
      expect(askodoxPayVoiceTaps('battery', maker: 'motorola', te: false).join(), contains('"Don\'t optimise"'));
    });

    test('the spoken line holds the question, why, and every tap numbered', () {
      final line = askodoxPayVoiceSpoken('access', maker: 'samsung', te: true);
      expect(line, startsWith(askodoxPayVoiceTitle('access', te: true)));
      final taps = askodoxPayVoiceTaps('access', maker: 'samsung', te: true);
      for (var i = 0; i < taps.length; i++) {
        expect(line, contains('${i + 1}. ${taps[i]}'));
      }
      expect(askodoxPayVoiceTitle('on', te: true, reason: 'broken'), contains('ఆగిపోయింది'));
    });
  });

  group('when Home opens it', () {
    final now = DateTime(2026, 12, 13, 10);

    test('never finished -> first; finished and healthy -> never', () {
      expect(askodoxPayVoiceShouldOpen(fresh, AskodoxPayVoiceMemory(), now), 'first');
      expect(askodoxPayVoiceShouldOpen(healthy, AskodoxPayVoiceMemory(), now, confirmed: {'sound'}), isNull);
      expect(askodoxPayVoiceShouldOpen(healthy, AskodoxPayVoiceMemory(doneAt: 1), now), isNull,
          reason: 'a finished setup missing only the sound test is not nagged');
    });

    test('finished once, then Android took the permission away -> broken', () {
      expect(askodoxPayVoiceShouldOpen({...healthy, 'listenerAllowed': false}, AskodoxPayVoiceMemory(doneAt: 1), now), 'broken');
      expect(askodoxPayVoiceShouldOpen({...healthy, 'personalEnabled': false}, AskodoxPayVoiceMemory(doneAt: 1), now), 'broken');
    });

    test('at most once a day', () {
      expect(askodoxPayVoiceShouldOpen(fresh, AskodoxPayVoiceMemory(askedDay: '2026-12-13'), now), isNull);
      expect(askodoxPayVoiceShouldOpen(fresh, AskodoxPayVoiceMemory(askedDay: '2026-12-12'), now), 'first');
    });

    test('కాదు: not again for 12 hours; three కాదు in a row: once a week', () {
      int at(DateTime t) => t.millisecondsSinceEpoch;
      expect(askodoxPayVoiceShouldOpen(fresh, AskodoxPayVoiceMemory(stoppedAt: at(now.subtract(const Duration(hours: 3))), stops: 1), now),
          isNull);
      expect(askodoxPayVoiceShouldOpen(fresh, AskodoxPayVoiceMemory(stoppedAt: at(now.subtract(const Duration(hours: 20))), stops: 1), now),
          'first');
      expect(askodoxPayVoiceShouldOpen(fresh, AskodoxPayVoiceMemory(stoppedAt: at(now.subtract(const Duration(days: 3))), stops: 3), now),
          isNull);
      expect(askodoxPayVoiceShouldOpen(fresh, AskodoxPayVoiceMemory(stoppedAt: at(now.subtract(const Duration(days: 8))), stops: 3), now),
          'first');
    });

    test('the phone did not answer: never guess', () {
      expect(askodoxPayVoiceShouldOpen({...fresh, 'error': 'x'}, AskodoxPayVoiceMemory(), now), isNull);
    });

    test('memory survives a round trip', () {
      final m = AskodoxPayVoiceMemory.fromJson(jsonDecode(jsonEncode(
          AskodoxPayVoiceMemory(doneAt: 5, stoppedAt: 6, stops: 2, askedDay: '2026-12-13').toJson())));
      expect([m.doneAt, m.stoppedAt, m.stops, m.askedDay], [5, 6, 2, '2026-12-13']);
      expect(AskodoxPayVoiceMemory.fromJson('junk').doneAt, 0);
    });
  });

  group('screen', () {
    const channel = MethodChannel('com.askodox.app/payment_alerts');
    late Map<String, Object?> status;
    late List<String> calls;
    late Map<String, Object?> lastConfig;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      status = Map.of(fresh);
      calls = [];
      lastConfig = {};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'status':
            return status;
          case 'installedApps':
            return [
              {'package': 'com.phonepe.app', 'label': 'PhonePe'},
              {'package': 'com.example.bank', 'label': 'Example Bank'},
              {'package': 'com.example.game', 'label': 'Fun Game'},
            ];
          case 'configure':
            lastConfig = jsonDecode('${(call.arguments as Map)['config']}') as Map<String, Object?>;
            status = {...status, 'personalEnabled': lastConfig['enabled'] == true};
            return status;
          case 'events':
            return '[]';
        }
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    Widget app() => ProviderScope(
          child: MaterialApp.router(
            routerConfig: GoRouter(initialLocation: '/start', routes: [
              GoRoute(path: '/start', builder: (_, __) => const AskodoxPayVoiceFirstScreen(next: '/next')),
              GoRoute(path: '/next', builder: (_, __) => const Scaffold(body: Text('NEXT PAGE'))),
            ]),
          ),
        );

    testWidgets('one step at a time with Yes / Change / No; Yes switches My phone voice on with this phone\'s money apps',
        (tester) async {
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxPayVoiceFirstYes')), findsOneWidget);
      expect(find.byKey(const Key('askodoxPayVoiceFirstEdit')), findsOneWidget);
      expect(find.byKey(const Key('askodoxPayVoiceFirstStop')), findsOneWidget);
      expect(find.text(askodoxPayVoiceEditLabel('on', te: false)), findsOneWidget);
      expect(find.text('No'), findsOneWidget);
      expect(find.text('Stop'), findsNothing);
      expect(find.text(askodoxPayVoiceTitle('on', te: false)), findsOneWidget);

      await tester.tap(find.byKey(const Key('askodoxPayVoiceFirstYes')));
      await tester.pumpAndSettle();
      expect(lastConfig['enabled'], isTrue);
      final apps = (lastConfig['apps'] as Map).keys;
      expect(apps, containsAll(['com.phonepe.app', 'com.example.bank']));
      expect(apps.contains('com.example.game'), isFalse);
      // the next step comes by itself: notification access, with its taps
      expect(find.text(askodoxPayVoiceTitle('access', te: false)), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxPayVoiceFirstTap-0')), findsOneWidget);

      await tester.tap(find.byKey(const Key('askodoxPayVoiceFirstYes')));
      await tester.pumpAndSettle();
      expect(calls, contains('openListenerSettings'));
      // back from Android settings with the permission given -> moves on to battery
      status = {...status, 'listenerAllowed': true};
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text(askodoxPayVoiceTitle('battery', te: false)), findsOneWidget);
    });

    testWidgets('Change gives the step\'s other way; No goes on to the next page and remembers it', (tester) async {
      status = {...fresh, 'personalEnabled': true};
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text(askodoxPayVoiceTitle('access', te: false)), findsOneWidget);
      // the permission switch will not turn on -> the grey-switch way
      await tester.tap(find.byKey(const Key('askodoxPayVoiceFirstEdit')));
      await tester.pumpAndSettle();
      expect(find.text(askodoxPayVoiceTitle('grey', te: false)), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxPayVoiceFirstYes')));
      await tester.pumpAndSettle();
      expect(calls, contains('openAppDetails'));
      await tester.tap(find.byKey(const Key('askodoxPayVoiceFirstStop')));
      await tester.pumpAndSettle();
      expect(find.text('NEXT PAGE'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      final mem = AskodoxPayVoiceMemory.fromJson(jsonDecode(prefs.getString(askodoxPayVoiceFirstKey)!));
      expect(mem.stops, 1);
      expect(mem.stoppedAt, greaterThan(0));
    });

    testWidgets('sound test: heard -> done screen; the setup is remembered as finished', (tester) async {
      status = {...healthy};
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text(askodoxPayVoiceTitle('sound', te: false)), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxPayVoiceFirstYes')));
      await tester.pumpAndSettle();
      expect(calls, contains('speakTest'));
      expect(find.text('I did not hear it'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxPayVoiceFirstHeardNo')));
      await tester.pumpAndSettle();
      expect(calls, contains('showVolume'));
      await tester.tap(find.byKey(const Key('askodoxPayVoiceFirstYes')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxPayVoiceFirstHeardYes')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxPayVoiceFirstDone')), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(AskodoxPayVoiceMemory.fromJson(jsonDecode(prefs.getString(askodoxPayVoiceFirstKey)!)).doneAt, greaterThan(0));
      expect(prefs.getStringList(askodoxPayVoiceConfirmedKey), contains('sound'));
      await tester.tap(find.byKey(const Key('askodoxPayVoiceFirstContinue')));
      await tester.pumpAndSettle();
      expect(find.text('NEXT PAGE'), findsOneWidget);
    });

    testWidgets('not an Android phone: goes straight on', (tester) async {
      status = {'unavailable': true};
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('NEXT PAGE'), findsOneWidget);
    });
  });
}
