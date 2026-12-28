import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_live/live_look.dart';
import 'package:podx/features/camera_live/live_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the live camera caught: on this phone only, a week long (the consent line says so).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory base;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    base = Directory.systemTemp.createTempSync('moments');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.askodox.app/device'), (call) async => call.method == 'noBackupDir' ? '${base.path}/no_backup' : null);
  });
  tearDown(() => base.deleteSync(recursive: true));

  test('the pictures stand in the folder Android never copies to a cloud; a week later they are gone', () async {
    const store = AskodoxLiveMomentStore();
    final day = DateTime(2026, 12, 28, 10);
    final kept = await store.add('b1', AskodoxLiveMoment(day, '1.850 కిలో', '1.850 kg', order: 'బరువు', grams: 1850), Uint8List.fromList([1, 2]));
    final file = (await store.picture(kept))!;
    expect(file.path, startsWith('${base.path}/no_backup/askodox_live_moments/'));
    final read = (await store.load('b1', day.add(const Duration(days: 6)))).single;
    expect((read.grams, read.picture, read.order), (1850, kept.picture, 'బరువు'));
    await store.tidy(day.add(const Duration(days: 6)));
    expect(file.existsSync(), isTrue);
    await store.tidy(day.add(const Duration(days: 8)));
    expect(file.existsSync(), isFalse);
    expect(await store.load('b1', day.add(const Duration(days: 8))), isEmpty);
  });

  test('a weighing written down during a call goes again with its picture; everything else stays', () async {
    const store = AskodoxLiveMomentStore();
    final day = DateTime(2026, 12, 28, 10);
    await store.add('b1', AskodoxLiveMoment(day, 'తెరిచారు', 'Opened'), null);
    final kept = await store.add('b1', AskodoxLiveMoment(day, '1.200 కిలో', '1.200 kg', grams: 1200), Uint8List.fromList([1]));
    final file = (await store.picture(kept))!;
    await store.remove('b1', day);
    expect(file.existsSync(), isFalse);
    expect([for (final m in await store.load('b1', day)) m.en], ['Opened']);
  });

  test('a time is read without doubt', () {
    String te(int h) => askodoxLiveWhen(DateTime(2026, 12, 28, h, 5), true);
    expect([te(7), te(13), te(17), te(21), te(2)], ['ఉదయం 7:05', 'మధ్యాహ్నం 1:05', 'సాయంత్రం 5:05', 'రాత్రి 9:05', 'రాత్రి 2:05']);
    expect(askodoxLiveWhen(DateTime(2026, 12, 28, 0, 5), false), '12:05 AM');
  });
}
