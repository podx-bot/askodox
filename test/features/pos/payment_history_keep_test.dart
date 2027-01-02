import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/auth/sign_out.dart';
import 'package:podx/features/pos/data/payment_history_keep.dart';
import 'package:podx/features/pos/data/pos_payment_alerts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-16: the payment history must not vanish with a sign-out -- and nobody else may see it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.askodox.app/payment_alerts');
  const a = 'phone-919876543210';
  const b = 'phone-919876543211';
  var rows = <Map<String, Object?>>[];
  var cleared = 0;
  var personal = <String, Object?>{};
  var shop = <String, Object?>{};
  final bridge = AskodoxPaymentAlertsBridge();

  Map<String, Object?> row(String id, int at) =>
      {'local_id': id, 'at_ms': at, 'amount_paise': 100, 'direction': 'in', 'payer': 'Asha'};
  Future<List<String>> shown() async => [for (final e in await bridge.localEvents()) '${e['local_id']}'];
  Future<void> signOut(SharedPreferences p, String id) async {
    await askodoxPayAlertsSignedOut(p, id);
    await askodoxStashAccountData(p, id);
    await pumpEventQueue();
  }

  Future<void> signIn(SharedPreferences p, String id) async {
    await askodoxRestoreAccountData(p, id);
    await askodoxPayAlertsSignedIn(p, id, baseUrl: 'https://x.test', token: 'new-$id');
    await pumpEventQueue();
  }

  setUp(() {
    rows = [row('1', 10), row('2', 20)];
    cleared = 0;
    personal = {'enabled': true};
    shop = {};
    SharedPreferences.setMockInitialValues({
      askodoxMyPhoneAlertsKey:
          jsonEncode({'enabled': true, 'apps': {'com.phonepe.app': 'PhonePe'}, 'setup_done': true, 'accounts': {'1234': 'Savings'}}),
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments is Map ? Map<String, Object?>.from(call.arguments as Map) : const <String, Object?>{};
      switch (call.method) {
        case 'events':
          return jsonEncode(rows);
        case 'clear':
          cleared++;
          rows = [];
          personal = {};
          shop = {};
          return true;
        case 'deleteEvents':
          rows = [];
          return 0;
        case 'configure':
          final cfg = Map<String, Object?>.from(jsonDecode('${args['config']}') as Map);
          args['scope'] == 'personal' ? personal = cfg : shop = cfg;
          return <String, Object?>{};
      }
      return null;
    });
  });
  tearDown(() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  test('sign out and in with the same number: nothing is lost, the voice comes back', () async {
    final p = await SharedPreferences.getInstance();
    await bridge.configure({'enabled': true, 'business_id': 'shop1', 'token': 'old'});
    expect(p.getString(askodoxPayShopConfigKey), isNot(contains('old')), reason: 'the sign-in token is never kept');
    await signOut(p, a);
    expect(cleared, 0);
    expect(personal['enabled'], isFalse, reason: 'signed out = not read, not spoken');
    expect(shop['enabled'], isFalse);
    expect(await shown(), isEmpty, reason: 'signed out = not shown');
    await signIn(p, a);
    expect(await shown(), ['1', '2']);
    expect(personal['enabled'], isTrue);
    expect(personal['token'], 'new-$a');
    expect(personal['account_names'], {'1234': 'Savings'});
    expect(shop['business_id'], 'shop1');
    expect(shop['token'], 'new-$a');
  });

  test('another number never sees the rows; they return to their own person', () async {
    final p = await SharedPreferences.getInstance();
    await signOut(p, a);
    await signIn(p, b);
    expect(await shown(), isEmpty);
    expect((await AskodoxMyPhoneAlerts.load()).accounts, isEmpty, reason: 'nor the account names');
    expect(personal['enabled'], isNot(true));
    rows = [row('9', 30)];
    await signOut(p, b);
    await signIn(p, a);
    expect(await shown(), ['1', '2']);
    rows = [row('3', 40)];
    expect(await shown(), ['1', '2', '3'], reason: 'put-away rows and new ones, oldest first');
    await bridge.deleteEvents(['1']);
    expect(await shown(), ['2']);
    await bridge.deleteEvents();
    expect(await shown(), isEmpty);
    await signOut(p, a);
    await signIn(p, b);
    expect(await shown(), ['9']);
  });

  test('session over on the server: the voice goes on, but another number still never sees the rows', () async {
    final p = await SharedPreferences.getInstance();
    await askodoxPayAlertsSessionOver(p, a);
    await askodoxStashAccountData(p, a);
    expect(personal['enabled'], isTrue);
    await signIn(p, b);
    expect(await shown(), isEmpty);
  });

  // Owner 2027-01-02: said in the chat = changed, also where the page of it was never opened.
  test('"say the payments in Hindi": this phone speaks it, and the shop it listens for', () async {
    await bridge.configure({'enabled': true, 'business_id': 'shop1', 'language': 'te', 'token': 'old'});
    final changes = askodoxPaymentVoiceSaid.value;
    await askodoxSayPaymentsIn('hi', bridge, shop: 'shop2', token: 't');
    expect((personal['language'], shop['language']), ('hi', 'te'), reason: 'another shop was changed, not the one this phone listens for');
    await askodoxSayPaymentsIn('kn', bridge, shop: 'shop1', token: 't');
    expect((personal['language'], shop['language'], shop['token'], shop['enabled']), ('kn', 'kn', 't', true));
    await askodoxSayPaymentsIn('as', bridge, shop: 'shop1');
    expect(shop['language'], 'kn', reason: 'no voice speaks it');
    expect(askodoxPaymentVoiceSaid.value, changes + 2);
    final mine = await AskodoxMyPhoneAlerts.load();
    expect((mine.language, mine.languageSaid), ('kn', true));
    expect(mine.apps, {'com.phonepe.app': 'PhonePe'});
    // Said before the voice was ever set up: the first setup keeps it.
    SharedPreferences.setMockInitialValues({});
    await askodoxSayPaymentsIn('ta', bridge);
    await askodoxSwitchOnMyPhoneVoice(bridge, language: 'te');
    expect(personal['language'], 'ta');
  });

  test('account deleted: everything goes', () async {
    final p = await SharedPreferences.getInstance();
    await askodoxPayAlertsForget(p);
    await pumpEventQueue();
    expect(cleared, 1);
    expect(p.containsKey(askodoxMyPhoneAlertsKey), isFalse);
  });
}
