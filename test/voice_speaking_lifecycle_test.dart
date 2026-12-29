import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/providers/app_settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('one app voice: a choice made earlier is not restored after recreation (owner 2026-11-23)', () async {
    SharedPreferences.setMockInitialValues({});

    final first = ProviderContainer();
    first
        .read(appSettingsProvider.notifier)
        .setVoicePreference(VoicePreference.male);
    await Future<void>.delayed(Duration.zero);
    first.dispose();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    second.read(appSettingsProvider);
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }

    expect(
      second.read(appSettingsProvider).voicePreference,
      VoicePreference.automatic,
    );
  });
}
