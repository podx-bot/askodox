import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:podx/app.dart';
import 'package:podx/core/api/api_client.dart' show ApiRequestOptions;
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/app_restart.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/auth/forget_account.dart';
import 'package:podx/core/auth/phone_auth.dart';
import 'package:podx/core/auth/session_token.dart';
import 'package:podx/core/auth/sign_out.dart';
import 'package:podx/core/flags/early_access.dart';
import 'package:podx/core/navigation/notification_target.dart';
import 'package:podx/core/navigation/said_words.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/share/own_copies.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/storage/own_files.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/camera_eyes/eyes_dvr.dart';
import 'package:podx/features/camera_eyes/eyes_helper.dart';
import 'package:podx/features/camera_eyes/eyes_session.dart' show AskodoxEyesSession;
import 'package:podx/features/camera_eyes/eyes_source.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';
import 'package:podx/features/creator_camera/creator_library.dart';
import 'package:podx/features/meeting/meeting_logic.dart';
import 'package:podx/features/pos/data/pos_payment_alerts.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/payment_notice_screen.dart';
import 'package:podx/features/pos/presentation/pos_sale_screen.dart';
import 'package:podx/features/privacy/presentation/privacy_center_screen.dart';
import 'package:podx/features/shop_cameras/cam_sign_in.dart';
import 'package:podx/main.dart' show AskodoxAppRoot;
import 'package:podx/services/reply_speech_service.dart';
import 'package:podx/services/voice_transcription_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/auth/auth_fakes.dart';

/// What stays on the phone and who gets it (full audit 2026-12-28). Made-up numbers and names only.
const _me = 'phone-919876500001';
const _other = 'phone-919876500002';
const _alerts = MethodChannel('com.askodox.app/payment_alerts');

/// A folder that stands for the phone's own files.
Future<Directory> _disk() async {
  final root = await Directory.systemTemp.createTemp('askodox_private');
  askodoxFilesForTest = root;
  addTearDown(() async {
    askodoxFilesForTest = null;
    if (await root.exists()) await root.delete(recursive: true);
  });
  return root;
}

Future<File> _file(Directory root, String path, [String text = 'x']) async {
  final f = File('${root.path}/$path');
  await f.create(recursive: true);
  return f.writeAsString(text);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    HttpOverrides.global = null; // the camera phones below talk over a real loopback address
    messenger.setMockMethodCallHandler(_alerts, (_) async => null);
  });
  tearDown(() => messenger.setMockMethodCallHandler(_alerts, null));

  group('an account that is deleted leaves nothing on the phone', () {
    test('settings: all of the person goes, the phone and another number keep theirs', () async {
      final phone = [for (final k in askodoxPhoneSettingKeys) k.endsWith('.') ? '${k}x' : k];
      SharedPreferences.setMockInitialValues({
        for (final k in askodoxAccountScopedKeys) k: 'x',
        for (final k in askodoxAccountScopedPrefixes) '${k}b1': 'x',
        for (final k in askodoxPhonePersonalKeys) k: 'x',
        for (final k in phone) k: 'x',
        'askodox.a.key.nobody.thought.of': 'x',
        'askodox.stash.$_me.askodox.vault.v1': 'mine',
        'askodox.stash.$_other.askodox.vault.v1': 'theirs',
        askodoxStashAccountsKey: [_me, _other],
      });
      final prefs = await SharedPreferences.getInstance();
      await askodoxForgetAccount(prefs, _me);
      expect(prefs.getKeys(), {...phone, 'askodox.stash.$_other.askodox.vault.v1', askodoxStashAccountsKey});
      expect(prefs.getStringList(askodoxStashAccountsKey), [_other]);
    });

    test('files: chats, papers, videos, recordings and copies in the cache go; what the other number left stays', () async {
      final root = await _disk();
      SharedPreferences.setMockInitialValues({
        'askodox.stash.$_other.askodox.vault.v1': '[{"photo":"theirs.jpg"}]',
        askodoxStashAccountsKey: [_other],
      });
      final gone = [
        await _file(root, 'askodox_chats/now/c1.json', '{}'),
        await _file(root, 'askodox_vault/mine.jpg'),
        await _file(root, 'askodox_clip_moments/m1.jpg'),
        await _file(root, 'askodox_live_moments/m1.jpg'),
        await _file(root, 'askodox_eyes_rec/21/2026-12-01/10.bin'),
        await _file(root, 'askodox_eyes_clips/0/a.jpg'),
        await _file(root, 'askodox_pictures/p1'),
        await _file(root, 'payvoice/female_te/part.mp3'),
        await _file(root, 'invoices/A-1.pdf'),
        await _file(root, 'askodox-video-1.mp4'),
        await _file(root, 'askodox_creator/a.mp4'),
        await _file(root, 'askodox_creator/a.mp4.json', jsonEncode({'owner': askodoxCreatorOwner(_me)})),
      ];
      final stays = [
        await _file(root, 'askodox_vault/theirs.jpg'),
        await _file(root, 'askodox_creator/b.mp4'),
        await _file(root, 'askodox_creator/b.mp4.json', jsonEncode({'owner': askodoxCreatorOwner(_other)})),
        await _file(root, 'askodox_fonts/f.ttf'),
        await _file(root, 'game_audio/g.ogg'),
      ];
      await askodoxForgetAccount(await SharedPreferences.getInstance(), _me);
      expect([for (final f in gone) if (f.existsSync()) f.path], isEmpty);
      expect([for (final f in stays) if (!f.existsSync()) f.path], isEmpty);
    });

    test('bills that have not reached the server are counted, so the person is told before', () async {
      SharedPreferences.setMockInitialValues({'askodox.pos.queue.v1': '[{"a":1},{"a":2}]', 'askodox.fastbill.held.v1': '[{"b":1}]'});
      expect(askodoxUnsentBills(await SharedPreferences.getInstance()), 3);
      SharedPreferences.setMockInitialValues({'askodox.pos.queue.v1': 'not a list'});
      expect(askodoxUnsentBills(await SharedPreferences.getInstance()), 0);
    });

    Future<(_SlowDelete, FakePhoneAuth, List<int>)> page(WidgetTester tester, ApiResult<Object?> answer, {bool leaves = false}) async {
      SharedPreferences.setMockInitialValues({
        'askodox.auth.token': 'tok',
        'askodox.locale': 'en',
        'askodox.shopcam.v1': '{"b1":{"password":"p"}}',
        'askodox.pos.queue.v1': '[{"a":1}]',
        'askodox.saved_options.v1': '[1]',
      });
      final api = _SlowDelete()..on('DELETE /api/me?confirm=DELETE', (_) => answer);
      final phoneAuth = FakePhoneAuth();
      final starts = <int>[];
      await tester.pumpWidget(AskodoxAppRestart(
        overrides: [
          apiClientProvider.overrideWithValue(api),
          localStoreProvider.overrideWithValue(MemoryLocalStore()),
          askodoxPhoneAuthProvider.overrideWithValue(phoneAuth),
          authSessionProvider.overrideWith((ref) => _Auth(ref.watch(sessionManagerProvider))),
        ],
        child: MaterialApp(
            home: _Counted(starts, child: Builder(
                builder: (context) => TextButton(
                    key: const Key('open'),
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => const PrivacyCenterScreen())),
                    child: const Text('open'))))),
      ));
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('askodoxDeleteAccount')));
      await tester.tap(find.byKey(const Key('askodoxDeleteAccount')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxDeleteUnsentBills')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('askodoxDeleteConfirmField')), 'DELETE');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askodoxConfirmDelete')));
      if (leaves) {
        await tester.pump();
        tester.state<NavigatorState>(find.byType(Navigator)).popUntil((r) => r.isFirst); // Back, before the server answered
      }
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return (api, phoneAuth, starts);
    }

    for (final leaves in [false, true]) {
      testWidgets('the button: after the server said yes nothing is left and the app starts anew${leaves ? ', also when the person went back meanwhile' : ''}', (tester) async {
        final (api, phoneAuth, starts) = await page(tester, const ApiSuccess<Object?>({'status': 'deleted'}), leaves: leaves);
        expect(starts, hasLength(2));
        expect(api.to('DELETE', '/api/me?confirm=DELETE'), hasLength(1));
        // The deleted sign-in is not used once more: the server's "no" to it signed the phone out in the middle of this.
        expect([for (final c in api.calls) if (c.$2.contains('push-token')) c], isEmpty);
        expect(api.marked, _me, reason: 'an app closed right now finds out at its next start');
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys().difference({'askodox.locale'}), isEmpty);
        expect(phoneAuth.signOuts, 1); // the phone's own Google sign-in could ask for a new session
        // a new app: nothing of the old page (its question, "deleted") is on the screen
        expect(find.byKey(const Key('askodoxAccountDeleted')), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
      });
    }

    testWidgets('the button: when the server says no, everything stays', (tester) async {
      await page(tester, httpError(503, 'later'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('askodox.shopcam.v1'), isNotNull);
      expect(prefs.getString('askodox.pos.queue.v1'), isNotNull);
      expect(prefs.getString('askodox.auth.token'), 'tok');
      expect(prefs.containsKey(askodoxAccountGoingKey), isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    for (final there in [false, true]) {
      testWidgets('the app was closed in the middle: ${there ? 'the account is still there, so nothing goes' : 'the next start finishes it'}', (tester) async {
        SharedPreferences.setMockInitialValues({
          'askodox.onboarding.complete': true,
          'askodox.profile.mobile': '919876500001',
          'askodox.profile.name': 'Test',
          'askodox.auth.token': 'old',
          'askodox.locale': 'en',
          'askodox.shopcam.v1': '{"b1":{"password":"p"}}',
          askodoxAccountGoingKey: _me,
        });
        final onError = FlutterError.onError; // the test font is wide
        FlutterError.onError = (d) => '${d.exception}'.contains('overflowed') ? null : onError?.call(d);
        addTearDown(() {
          FlutterError.onError = onError;
          AskodoxStartupHint.onboardingComplete = false;
        });
        final api = FakeAuthApi()
          ..on('GET /api/me/session', (_) => there
              ? ApiSuccess<Object?>({'issued_at': DateTime.now().millisecondsSinceEpoch ~/ 1000})
              : httpError(401, 'over'))
          ..on('POST /api/me/session/renew', (_) => httpError(401, 'sign_in_again'));
        await tester.pumpWidget(AskodoxAppRestart(overrides: [
          apiClientProvider.overrideWithValue(api),
          localStoreProvider.overrideWithValue(MemoryLocalStore()),
          askodoxPhoneAuthProvider.overrideWithValue(FakePhoneAuth(available: false)),
        ], child: const AskodoxAppRoot()));
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey(askodoxAccountGoingKey), isFalse);
        expect(prefs.containsKey('askodox.shopcam.v1'), there);
        expect(prefs.getKeys().where((k) => k.startsWith('askodox.stash.')), isEmpty, reason: 'nothing is laid aside for a return');
        FlutterError.onError = onError;
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
      });
    }
  });

  group('signing out', () {
    test('camera passwords, shop answers and what was opened last go with the account and come back with it', () async {
      final mine = <String, Object>{
        'askodox.eyes.onvif.v1': 'password',
        'askodox.eyes.rtsp.v1': 'password',
        askodoxCamAuthKey: ['192.168.1.9'],
        'askodox.profile.recent.v1': ['x'],
        'askodox.aboutyou.v1': true,
        'askodox.desk.pin.v1.b1': 'hash',
        'askodox.clipRecords.v1.b1': '[]',
      };
      SharedPreferences.setMockInitialValues({...mine, 'askodox.locale': 'te'});
      final prefs = await SharedPreferences.getInstance();
      await askodoxStashAccountData(prefs, _me);
      expect([for (final k in mine.keys) if (prefs.containsKey(k)) k], isEmpty);
      expect(prefs.getString('askodox.locale'), 'te');
      expect(await askodoxRestoreAccountData(prefs, _other), isFalse);
      expect([for (final k in mine.keys) if (prefs.containsKey(k)) k], isEmpty);
      expect(await askodoxRestoreAccountData(prefs, _me), isTrue);
      expect([for (final k in mine.keys) if (!prefs.containsKey(k)) k], isEmpty);
    });

    testWidgets('a session the server ended: put away like a sign-out, no staff view stays for the next number', (tester) async {
      SharedPreferences.setMockInitialValues({
        'askodox.onboarding.complete': true,
        'askodox.profile.mobile': '919876500001',
        'askodox.profile.name': 'Test',
        'askodox.auth.token': 'old',
        'askodox.locale': 'en',
        'askodox.shopcam.v1': '{}',
      });
      final full = askodoxEarlyAccessFull;
      askodoxEarlyAccessFull = true;
      final onError = FlutterError.onError; // the test font is wide
      FlutterError.onError = (d) => '${d.exception}'.contains('overflowed') ? null : onError?.call(d);
      addTearDown(() {
        FlutterError.onError = onError;
        askodoxEarlyAccessFull = full;
        AskodoxStartupHint.onboardingComplete = false;
      });
      final api = FakeAuthApi()
        ..on('GET /api/me/session', (_) => httpError(401, 'over'))
        ..on('POST /api/me/session/renew', (_) => httpError(401, 'sign_in_again'));
      await tester.pumpWidget(AskodoxAppRestart(overrides: [
        apiClientProvider.overrideWithValue(api),
        localStoreProvider.overrideWithValue(MemoryLocalStore()),
        askodoxPhoneAuthProvider.overrideWithValue(FakePhoneAuth(available: false)),
      ], child: const AskodoxAppRoot()));
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('askodox.auth.token'), isNull);
      expect(prefs.containsKey('askodox.shopcam.v1'), isFalse);
      expect(askodoxEarlyAccessFull, isFalse);
      FlutterError.onError = onError;
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    test('the next number does not see the videos of the one before', () async {
      final root = await _disk();
      Future<Directory> base() async => root;
      final a = AskodoxCreatorLibrary(base: base, account: _me);
      await a.keep((await _file(root, 'take.mp4')).path);
      expect(await a.list(), hasLength(1));
      expect(await AskodoxCreatorLibrary(base: base, account: _other).list(), isEmpty);
      expect(await a.list(), hasLength(1));
    });

    test('camera recordings of the last number are not seen by the next one, and come back with their own', () async {
      final root = await _disk();
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final hour = await _file(root, 'askodox_eyes_rec/0/2026-12-27/10.bin', 'mine');
      final clip = await _file(root, 'askodox_eyes_clips/0/2026-12-27/100000_1/1.jpg', 'mine');
      await askodoxStashAccountData(prefs, _me);
      expect([hour.existsSync(), clip.existsSync()], [false, false]);
      await askodoxRestoreAccountData(prefs, _other);
      expect(hour.existsSync(), isFalse);
      final theirs = await _file(root, 'askodox_eyes_rec/0/2026-12-28/09.bin', 'theirs');
      await askodoxStashAccountData(prefs, _other);
      expect(theirs.existsSync(), isFalse);
      await Directory('${root.path}/askodox_eyes_rec').create(); // the page only asked where they are
      await askodoxRestoreAccountData(prefs, _me);
      expect([hour.readAsStringSync(), clip.readAsStringSync(), theirs.existsSync()], ['mine', 'mine', false]);
      // both have some: nothing is lost
      await askodoxStashAccountData(prefs, _me);
      final later = await _file(root, 'askodox_eyes_rec/0/2026-12-28/11.bin', 'later');
      await askodoxRestoreAccountData(prefs, _me);
      expect([hour.readAsStringSync(), later.readAsStringSync()], ['mine', 'later']);
      // the account is deleted: its own go, the other number's stay for its return
      await askodoxForgetAccount(prefs, _me);
      expect([hour.existsSync(), later.existsSync()], [false, false]);
      await askodoxRestoreAccountData(prefs, _other);
      expect(theirs.readAsStringSync(), 'theirs');
    });

    test('a camera phone that still watches at the sign-out leaves nothing of its cameras for the next number', () async {
      await _disk();
      SharedPreferences.setMockInitialValues({'askodox.eyes.phone.v1': 'before'});
      final prefs = await SharedPreferences.getInstance();
      final eyes = AskodoxEyesSession.instance;
      // as the camera page does it: its end writes the cameras down once more
      eyes.bind(
          stop: () async => prefs.setString('askodox.eyes.phone.v1', 'the cameras and their passwords'),
          pause: () async {},
          resume: () async {});
      eyes.set(running: true, ownCamera: true);
      await askodoxStashAccountData(prefs, _me);
      await eyes.stop(); // the sign-out that follows
      expect([eyes.running, prefs.get('askodox.eyes.phone.v1')], [false, null]);
      await askodoxRestoreAccountData(prefs, _other);
      expect(prefs.get('askodox.eyes.phone.v1'), isNull);
      await askodoxRestoreAccountData(prefs, _me);
      expect(prefs.get('askodox.eyes.phone.v1'), 'the cameras and their passwords');
    });

    test('GUARD: every setting kept on the phone is said to be a person\'s own or the phone\'s', () {
      final named = <String>[
        ...askodoxAccountScopedKeys, ...askodoxAccountScopedPrefixes, ...askodoxPhoneSettingKeys, ...askodoxPhonePersonalKeys, //
        askodoxStashAccountsKey, 'askodox.stash.',
      ];
      // Not a setting: web addresses, words in a log line, the beginning of a longer name (its whole names are looked at).
      const notSettings = {'askodox.com', 'askodox.in', 'askodox.auth', 'askodox.pos.scale', 'askodox.local.', 'askodox.money.layout.v1.'};
      final key = RegExp('''['"](askodox\\.[A-Za-z0-9_.]+)''');
      final missing = <String>{};
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        for (final line in f.readAsLinesSync()) {
          if (line.trimLeft().startsWith('//')) continue;
          for (final m in key.allMatches(line)) {
            final k = m.group(1)!;
            if (notSettings.contains(k)) continue;
            if (!named.any((n) => n.endsWith('.') ? k.startsWith(n) : k == n)) missing.add('$k (${f.path})');
          }
        }
      }
      for (final field in RegExp(r"static const \w+ = '(\w+)';").allMatches(File('lib/core/persistence/local_store.dart').readAsStringSync())) {
        final k = 'askodox.local.${field.group(1)}';
        if (!named.contains(k)) missing.add(k);
      }
      expect(missing, isEmpty,
          reason: 'put a new key into askodoxAccountScopedKeys (what a person said, chose or owns) or askodoxPhoneSettingKeys');
      // One key has one home.
      final all = [...askodoxAccountScopedKeys, ...askodoxAccountScopedPrefixes, ...askodoxPhoneSettingKeys, ...askodoxPhonePersonalKeys];
      expect(all.length, all.toSet().length, reason: 'twice: ${[for (final k in all.toSet()) if (all.where((x) => x == k).length > 1) k]}');
    });
  });

  group('the shop\'s listener gets the sign-in of now', () {
    late List<MethodCall> native;
    late Map<String, Object?> status;
    late List<Map<String, Object?>> rows;
    setUp(() {
      native = [];
      rows = [];
      status = {'shopBusinessId': 'b1', 'listenerAllowed': true};
      askodoxAutoJoinStaffVoices = true;
      askodoxStaffVoicesJoining = null;
      messenger.setMockMethodCallHandler(_alerts, (call) async {
        native.add(call);
        return switch (call.method) { 'status' => status, 'joinShop' => true, 'events' => jsonEncode(rows), _ => null };
      });
    });
    tearDown(() {
      askodoxAutoJoinStaffVoices = false;
      askodoxStaffVoicesJoining = null;
    });

    FakeAuthApi owner({List<Object?> devices = const []}) => FakeAuthApi()
      ..on('GET /api/pos/businesses', (_) => const ApiSuccess<Object?>({
            'businesses': [{'id': 'b1', 'my_role': 'owner'}, {'id': 'b2', 'my_role': 'owner'}]
          }))
      ..on('GET /api/pos/businesses/b1/payment-alerts/devices', (_) => ApiSuccess<Object?>({'devices': devices}))
      ..on('POST /api/pos/businesses/b1/payment-alerts/devices', (_) => const ApiSuccess<Object?>({'device_id': 'dev1'}))
      ..on('POST /api/pos/businesses/b1/payment-alerts/events', (_) => const ApiSuccess<Object?>({'id': 'e1'}));

    Future<void> start(FakeAuthApi api, String token) => askodoxJoinStaffShopVoices(
        AskodoxPosRepository(api, authToken: token), AskodoxPaymentAlertsBridge(),
        baseUrl: 'https://example.invalid', token: token);
    Iterable<MethodCall> joins() => native.where((c) => c.method == 'joinShop');

    test('the owner\'s counter phone: the new token and the payments that waited, only for the shop it listens for', () async {
      SharedPreferences.setMockInitialValues({});
      rows = [{'local_id': 'l1', 'client_event_id': 'c1', 'amount_paise': 1000, 'detected_at': '2026-12-01T10:00:00Z'}];
      final api = owner();
      await start(api, 'fresh');
      expect([for (final c in joins()) ((c.arguments as Map)['businessId'], (c.arguments as Map)['token'])], [('b1', 'fresh')]);
      final body = api.to('POST', '/api/pos/businesses/b1/payment-alerts/devices').single.$3! as Map;
      expect(body['listener_on'], isTrue);
      final sent = api.to('POST', '/api/pos/businesses/b1/payment-alerts/events').single.$3! as Map;
      expect(sent['detected_at'], '2026-12-01T10:00:00Z', reason: 'its own time: a staff phone does not read out an old payment');
    });

    test('a likely fake SMS and a line of an app\'s summary stay on this phone: the staff phones would say them as money', () async {
      SharedPreferences.setMockInitialValues({});
      rows = [
        {'local_id': 'l1', 'client_event_id': 'c1', 'amount_paise': 500000, 'status': 'suspect_sender', 'detected_at': '2026-12-01T10:00:00Z'},
        {'local_id': 'l2', 'client_event_id': 'c2', 'amount_paise': 1000, 'from_summary': true, 'detected_at': '2026-12-01T10:00:00Z'},
      ];
      final api = owner();
      await start(api, 'fresh-2');
      expect(joins(), isNotEmpty);
      expect(api.to('POST', '/api/pos/businesses/b1/payment-alerts/events'), isEmpty);
    });

    test('a phone whose shop listener is off, keeps the money to itself, or was taken out by hand stays as it is', () async {
      status = {'shopBusinessId': '', 'listenerAllowed': true};
      SharedPreferences.setMockInitialValues({});
      await start(owner(), 't-off');
      expect(joins(), isEmpty);
      status = {'shopBusinessId': 'b1', 'listenerAllowed': true};
      SharedPreferences.setMockInitialValues({askodoxPayAlertPhoneOnlyKey('b1'): true});
      await start(owner(), 't-only-here');
      expect(joins(), isEmpty);
      SharedPreferences.setMockInitialValues({'askodox.pos.payalert.device.v1': 'install-key-abcd'});
      await start(owner(devices: [{'mine': true, 'label': 'Phone abcd', 'revoked': true}]), 't-taken-out');
      expect(joins(), isEmpty);
    });

    test('an old payment is written down, not said as if it came now', () {
      final now = DateTime.utc(2026, 12, 28, 10);
      expect(askodoxPaymentTooLateToSay('2026-12-28T09:59:00Z', now), isFalse);
      expect(askodoxPaymentTooLateToSay('2026-12-28T08:00:00Z', now), isTrue);
      expect(askodoxPaymentTooLateToSay(null, now), isFalse);
    });
  });

  group('the sign-in goes with every question that costs something', () {
    tearDown(() => askodoxSessionTokenOf = null);

    test('voice both ways; a guest and an old placeholder send none', () async {
      final seen = <String, String?>{};
      final client = MockClient((r) async {
        seen[r.url.path] = r.headers['Authorization'] ?? r.headers['authorization'];
        return http.Response('{}', 200);
      });
      Future<void> ask() async {
        await ReplySpeechService(client: client).sarvamAudio('hello', locale: 'en');
        await VoiceTranscriptionService(client: client).transcribeBytes([1, 2, 3], locale: 'en');
      }

      askodoxSessionTokenOf = () => 'tok-1';
      await ask();
      expect(seen, {'/api/in-app/voice/speak': 'Bearer tok-1', '/api/in-app/voice/transcribe': 'Bearer tok-1'});
      for (final nobody in ['', 'OTP_VERIFIED', 'DEMO_ONLY']) {
        seen.clear();
        askodoxSessionTokenOf = () => nobody;
        await ask();
        expect(seen.values, [null, null], reason: nobody);
      }
    });

    test('GUARD: these places never ask without it', () {
      for (final path in const [
        'lib/services/chat_attachment_service.dart',
        'lib/features/guide/eye_bar.dart',
        'lib/features/guide/guide_sheet.dart',
        'lib/features/home/data/askodox_video_service.dart',
      ]) {
        final code = File(path).readAsStringSync();
        expect(code.contains('askodoxSignedApiProvider'), isTrue, reason: path);
        expect(RegExp(r'\bapiClientProvider\b').hasMatch(code.replaceAll(RegExp(r'//.*'), '')), isFalse, reason: path);
      }
      for (final path in const [
        'lib/services/reply_speech_service.dart',
        'lib/services/voice_transcription_service.dart',
        'lib/services/in_app_assistant_service.dart',
      ]) {
        expect(File(path).readAsStringSync().contains('askodoxTokenHeader()'), isTrue, reason: path);
      }
      final home = File('lib/features/home/presentation/askodox_primary_home_screen.dart').readAsStringSync();
      final at = home.indexOf('answer-feedback');
      expect(home.substring(at - 400, at), contains('askodoxSignedApiProvider'), reason: 'a wrong answer is told by a person');
    });
  });

  group('cameras: a key or password goes only to the one it belongs to', () {
    test('somebody who says he is the old phone does not get its key', () async {
      final keys = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((r) async {
        keys.add('${r.headers.value('x-askodox-eyes') ?? ''}${r.headers.value('authorization') ?? ''}${r.uri.query}');
        r.response.write(jsonEncode({'app': 'askodox-eyes', 'v': 1, 'id': 'old1', 'name': 'Redmi', 'paired': true, 'proof': 'guess'}));
        await r.response.close();
      });
      final client = AskodoxEyesHelperClient();
      addTearDown(client.close);
      final link = AskodoxEyesHelperLink(id: 'old1', host: '127.0.0.1:${server.port}', token: 'the-secret-key', proves: true);
      expect(await client.holdsKey(link), isFalse);
      expect(await client.look(link, 4, 4), isNull);
      expect(await client.picture(link), isNull);
      expect(keys, isNotEmpty);
      expect(keys.where((k) => k.contains('the-secret-key')), isEmpty);
    });

    test('the real one shows that it holds the key, and that is remembered', () async {
      final server = AskodoxEyesHelperServer(
          id: 'old1', name: 'Redmi', grey: (w, h) => List<int>.filled(w * h, 5), picture: (_) async => [0xff, 0xd8],
          status: () async => const {}, askPair: (_) async => true);
      final port = await server.start(port: 0, address: InternetAddress.loopbackIPv4);
      final client = AskodoxEyesHelperClient();
      addTearDown(() async {
        client.close();
        await server.stop();
      });
      final link = (await client.pair((await client.hello('127.0.0.1:$port'))!, 'Main'))!;
      expect(link.proves, isTrue);
      expect(AskodoxEyesHelperLink.fromJson(link.toJson())!.proves, isTrue);
      expect(await client.look(link, 4, 4), hasLength(16));
      final sources = AskodoxEyesSources(helpers: {21: link}, helperClient: client);
      expect(await sources.picture(21), [0xff, 0xd8]);
    });

    test('a recorder that asked the safe way never gets the password openly later', () async {
      SharedPreferences.setMockInitialValues({});
      var safe = true;
      final sent = <String>[];
      final client = MockClient((r) async {
        final auth = r.headers['Authorization'] ?? '';
        if (auth.isNotEmpty) {
          sent.add(auth);
          return http.Response.bytes([0xff, 0xd8], 200, headers: {'content-type': 'image/jpeg'});
        }
        return http.Response('', 401, headers: {
          'www-authenticate': safe ? 'Digest realm="r", nonce="n1", qop="auth"' : 'Basic realm="r"',
        });
      });
      AskodoxEyesDvr dvr() => AskodoxEyesDvr(brand: 'hikvision', host: '192.168.1.9', user: 'admin', password: 'secret', client: client);
      expect(await dvr().picture(1), isNotNull);
      expect(sent.single, startsWith('Digest'));
      sent.clear();
      safe = false; // another box has that address now
      expect(await dvr().picture(1), isNull);
      expect(sent, isEmpty);
      // The person typed the password again for a new recorder that only knows the open way.
      await askodoxCamForgetWay(Uri.parse('http://192.168.1.9/x'));
      expect(await dvr().picture(1), isNotNull);
      expect(sent.single, startsWith('Basic'));
    });
  });

  group('words in a link do nothing', () {
    test('only words the person said in this app count', () {
      expect(askodoxSaidHere(Uri.parse('/my-shop/sale?say=9%20tea%20cash')), '');
      final route = askodoxSaidRoute('/my-shop/sale?say=2%20tea%20cash');
      expect(askodoxSaidHere(Uri.parse(route)), '2 tea cash');
      expect(askodoxSaidHere(Uri.parse('/my-shop/sale?say=9%20tea%20cash')), '');
      expect(askodoxWithoutSaid('/pos/b1/sale?ask=q1&say=x'), '/pos/b1/sale?ask=q1');
      expect(askodoxNotificationTarget(route: '/my-shop/sale?say=2%20tea%20cash', title: 'T'), isNot(contains('say=')));
    });

    test('GUARD: a page takes such words only through askodoxSaidHere', () {
      final raw = RegExp(r"queryParameters\['(say|site)'\]");
      final bad = <String>[
        for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')))
          if (!f.path.endsWith('said_words.dart') && raw.hasMatch(f.readAsStringSync())) f.path
      ];
      expect(bad, isEmpty);
    });

    test('a message in the notification shade carries this phone\'s mark; another app cannot make one', () async {
      SharedPreferences.setMockInitialValues({});
      final own = askodoxNotificationTarget(title: 'Order ready', body: 'Come')!;
      expect(askodoxIsOwnMessage(Uri.parse(own)), isTrue);
      final kept = (await askodoxMarkedMessage(askodoxNotificationTarget(title: 'Marked', body: 'b')))!;
      expect(Uri.parse(kept).queryParameters['k'], hasLength(32));
      const foreign = '/message?title=You%20won&body=Call&k=0123456789abcdef0123456789abcdef';
      await askodoxTakeMarkedMessage(foreign);
      expect(askodoxIsOwnMessage(Uri.parse(foreign)), isFalse);
      await askodoxTakeMarkedMessage(kept);
      expect(askodoxIsOwnMessage(Uri.parse(kept)), isTrue);
    });

    for (final (who, link) in const [
      ('a link in WhatsApp', 'https://askodox.com/s/../my-shop/sale?say=2%20Tea%20cash'),
      ('another app on the phone', '/my-shop/sale?say=2%20Tea%20cash'),
      ('the person', '/my-shop/sale?say=2%20Tea%20cash'),
    ]) {
      testWidgets('the whole app: "2 tea cash" from $who ${who == 'the person' ? 'makes the bill' : 'makes no bill'}', (tester) async {
        SharedPreferences.setMockInitialValues({'askodox.onboarding.complete': true, 'askodox.locale': 'en'});
        askodoxApplyOwnerUi();
        final early = askodoxEarlyAccessOn;
        final unlocked = askodoxEarlyAccessUnlocked;
        askodoxEarlyAccessOn = true;
        askodoxEarlyAccessUnlocked = {'/pos/<id>/sale'}; // an ordinary owner whose introduction opened the bill page
        AskodoxStartupHint.onboardingComplete = true;
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.devicePixelRatio = 3;
        final onError = FlutterError.onError; // the test font is wide
        FlutterError.onError = (d) => '${d.exception}'.contains('overflowed') ? null : onError?.call(d);
        addTearDown(() {
          FlutterError.onError = onError;
          tester.view.reset();
          askodoxEarlyAccessOn = early;
          askodoxEarlyAccessUnlocked = unlocked;
          AskodoxStartupHint.onboardingComplete = false;
        });
        final api = FakeAuthApi()
          ..on('GET /api/me/early-access', (_) => const ApiSuccess<Object?>({
                'staff': false,
                'pages': [{'id': 'e1', 'page': '/pos/<id>/sale', 'route': '/pos/b1/sale', 'state': 'yes'}]
              }))
          ..on('GET /api/pos/businesses', (_) => const ApiSuccess<Object?>({
                'businesses': [{'id': 'b1', 'name': 'Tea shop', 'my_role': 'owner'}]
              }))
          ..on('GET /api/pos/businesses/b1', (_) => const ApiSuccess<Object?>({
                'id': 'b1', 'template': 'restaurant', 'registration_type': 'unregistered', 'state_code': '37',
                'permissions': ['view', 'sell'], 'rules': <String, Object?>{},
              }))
          ..on('GET /api/pos/businesses/b1/products', (_) => const ApiSuccess<Object?>({
                'products': [
                  {'id': 'tea', 'name': 'Tea', 'unit': 'plate', 'price_paise': 1000, 'rate_bp': 0, 'category': 'exempt', 'price_includes_tax': true},
                ]
              }));
        await tester.pumpWidget(ProviderScope(overrides: [
          apiClientProvider.overrideWithValue(api),
          localStoreProvider.overrideWithValue(MemoryLocalStore()),
          authSessionProvider.overrideWith((ref) => _Auth(ref.watch(sessionManagerProvider))),
        ], child: const PodxApp()));
        Future<void> frames(int n) async {
          for (var i = 0; i < n; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        await frames(20);
        if (who == 'the person') askodoxSaidRoute(link);
        // What Android's engine sends for an address the app was opened with.
        await messenger.handlePlatformMessage(
            'flutter/navigation',
            const JSONMethodCodec().encodeMethodCall(MethodCall('pushRouteInformation', {'location': link, 'state': null})),
            (_) {});
        await frames(110);
        expect(find.byType(AskodoxPosSaleScreen), who == 'a link in WhatsApp' ? findsNothing : findsOneWidget);
        expect([for (final c in api.calls) if (c.$1 == 'POST' && RegExp(r'/b1/(invoices|quick-bill|desk/)').hasMatch(c.$2)) c.$2],
            who == 'the person' ? isNotEmpty : isEmpty);
        FlutterError.onError = onError;
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
      });
    }

    testWidgets('a payment notice this phone has no record of says so', (tester) async {
      SharedPreferences.setMockInitialValues({'askodox.locale': 'en'});
      messenger.setMockMethodCallHandler(_alerts, (call) async => call.method == 'events'
          ? jsonEncode([{'local_id': 'known', 'amount_paise': 5000, 'party': 'Example'}])
          : null);
      for (final (id, unknown) in [('made-up', true), ('known', false)]) {
        await tester.pumpWidget(ProviderScope(
            key: ValueKey(id), child: MaterialApp(home: AskodoxPaymentNoticeScreen(id: id, title: 'Rs 5000 received'))));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const Key('askodoxPaymentNoticeUnknown')), unknown ? findsOneWidget : findsNothing, reason: id);
      }
    });
  });

  group('copies that only pass through the phone', () {
    test('GUARD: what is a passing copy and what is not', () {
      for (final n in const [
        'askodox-video-1.mp4', 'askodox-reel-1.mp4', 'askodox-shop-1.mp4', 'askodox-dub-1.mp4', 'buddy_1.mp4', 'scaled_a.jpg', //
        'CAP123.jpg', 'REC123.mp4', 'clean-1.m4a', 'askodox_voice_12.m4a', 'live_12.jpg', 'eyes_12.jpg', 'askodox_ai_12.jpg',
        '0f8fad5b-d9cb-469f-a165-70867728950e7384.jpg',
      ]) {
        expect(askodoxIsPassingCopy(n, folder: false), isTrue, reason: n);
      }
      for (final n in const ['askodox_reply_audio.ogg', 'vault.jpg', 'clip.json', 'f.ttf', 'askodox_companion_engine.html']) {
        expect(askodoxIsPassingCopy(n, folder: false), isFalse, reason: n);
      }
      for (final n in const ['invoices', 'reports', 'images', 'file_picker', 'askodox_updates', '0f8fad5b-d9cb-469f-a165-70867728950e']) {
        expect(askodoxIsPassingCopy(n, folder: true), isTrue, reason: n);
      }
      for (final n in const ['payalert', 'payvoice', 'game_audio', 'askodox_pictures', 'WebView', 'askodox_eyes_rec', 'askodox_creator']) {
        expect(askodoxIsPassingCopy(n, folder: true), isFalse, reason: n);
      }
    });

    test('at the start the old ones go; a new one may still be read by WhatsApp', () async {
      final root = await _disk();
      final now = DateTime(2026, 12, 28, 10);
      Future<File> aged(String path, Duration age) async {
        final f = await _file(root, path);
        await f.setLastModified(now.subtract(age));
        return f;
      }

      const old = Duration(days: 3), fresh = Duration(hours: 1);
      final gone = [
        await aged('invoices/A-1.pdf', old),
        await aged('askodox-video-1.mp4', old),
        await aged('0f8fad5b-d9cb-469f-a165-70867728950e/id-card.jpg', old),
        await aged('askodox_updates/askodox-2017.apk', fresh), // this build is newer already
      ];
      final stays = [
        await aged('invoices/A-2.pdf', fresh),
        await aged('askodox_updates/askodox-2019.apk', fresh),
        await aged('payalert/part.mp3', old),
        await aged('askodox_creator/a.mp4', old),
      ];
      expect(await askodoxCleanPassingCopies(build: 2018, now: now), gone.length);
      expect([for (final f in gone) if (f.existsSync()) f.path], isEmpty);
      expect(Directory('${root.path}/0f8fad5b-d9cb-469f-a165-70867728950e').existsSync(), isFalse);
      expect([for (final f in stays) if (!f.existsSync()) f.path], isEmpty);
      // signing out: all of them, whatever their age
      await askodoxCleanPassingCopies(olderThan: Duration.zero, now: now);
      expect(stays.first.existsSync(), isFalse);
      expect(stays.last.existsSync(), isTrue);
    });

    test('a picked photo goes right after it was read, with its full-size twin; the gallery is never touched', () async {
      final root = await _disk();
      final gallery = await Directory.systemTemp.createTemp('askodox_gallery');
      addTearDown(() => gallery.delete(recursive: true));
      const box = '0f8fad5b-d9cb-469f-a165-70867728950e';
      final full = await _file(root, '$box/card.jpg', 'big');
      final small = await _file(root, 'scaled_card.jpg', 'small');
      expect(await askodoxTakePicked(small.path, small.readAsBytes), utf8.encode('small'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(small.existsSync(), isFalse);
      expect(full.existsSync(), isFalse);
      final own = await _file(gallery, 'IMG_1.jpg');
      await askodoxTakePicked(own.path, own.readAsBytes);
      await askodoxDropPicked(own.path);
      expect(own.existsSync(), isTrue);
    });

    test('GUARD: whoever opens a picker or the camera reads the file through own_copies.dart', () {
      const apart = {
        // hands the files to a web page, which reads them later: the start's cleaning takes them
        'lib/features/staff/askodox_staff_access.dart',
        'lib/services/multimodal_capture_service.dart', // opens only; media_picker.dart reads
        'lib/features/steps/presentation/live_face_screen.dart', // removes each picture itself
      };
      final bad = <String>[];
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final code = f.readAsStringSync();
        if (!RegExp(r'ImagePicker\(\)|FilePicker\.|takePicture\(\)').hasMatch(code) || apart.contains(f.path)) continue;
        // askodoxReadWithin (media_picker.dart) looks at the size first and then goes through the same door.
        if (!RegExp(r'askodoxReadPicked|askodoxTakePicked|askodoxDropPicked|askodoxReadWithin').hasMatch(code)) bad.add(f.path);
      }
      expect(bad, isEmpty);
    });

    test('the meeting\'s answers of other days go, today\'s stays', () async {
      final now = DateTime(2026, 12, 28, 10);
      SharedPreferences.setMockInitialValues({
        askodoxMeetingNoKey('b1', now): ['x'],
        askodoxMeetingNoKey('b1', now.subtract(const Duration(days: 2))): ['x'],
      });
      await askodoxTidyMeetingAnswers(now);
      expect((await SharedPreferences.getInstance()).getKeys(), {askodoxMeetingNoKey('b1', now)});
    });
  });
}

/// The server takes a moment to delete an account.
class _SlowDelete extends FakeAuthApi {
  /// What the phone had written down when the server was asked.
  String? marked;

  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    marked = (await SharedPreferences.getInstance()).getString(askodoxAccountGoingKey);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    return super.delete<T>(path, options: options);
  }
}

/// How often this app began.
class _Counted extends StatefulWidget {
  const _Counted(this.starts, {required this.child});
  final List<int> starts;
  final Widget child;
  @override
  State<_Counted> createState() => _CountedState();
}

class _CountedState extends State<_Counted> {
  @override
  void initState() {
    super.initState();
    widget.starts.add(1);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Auth extends AuthController {
  _Auth(super.manager) {
    state = AuthSession(
        user: const AuthUser(id: _me, role: UserRole.seller, displayName: 'Test'),
        status: AuthStatus.loggedIn,
        tokenPlaceholder: 'test-token',
        expiresAt: DateTime.now().add(const Duration(days: 1)));
  }
}
