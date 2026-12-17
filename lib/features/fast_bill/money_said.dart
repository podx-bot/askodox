import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/app_settings_provider.dart';
import '../../core/ui/ui_switches.dart' show askodoxMoneySaidOn;
import '../../services/reply_speech_service.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeechTurn;
import '../pos/data/pos_payment_alerts.dart';
import '../pos/data/pos_repository.dart';

/// Owner 2026-12-17 ("when cash is received it must SAY cash received, and online the same"): the money the cashier just
/// took, said once in the app's own voice, in the language of the screen. Cash is the cashier's own word. Online money is
/// said as an online payment, never as "came": only the bank / app message proves that, and the payment voice says it.
String askodoxMoneySaidLine(int paise, {required bool cash, required String language}) {
  final rupees = paise % 100 == 0 ? '${paise ~/ 100}' : (paise / 100).toStringAsFixed(2);
  final line = (cash ? _cash : _online)[language] ?? (cash ? _cash : _online)['en']!;
  return line.replaceFirst('#', rupees);
}

const _cash = {
  'en': 'Cash received, # rupees',
  'te': '# రూపాయలు క్యాష్ వచ్చింది',
  'hi': '# रुपये कैश मिले',
  'ta': '# ரூபாய் ரொக்கம் வந்தது',
  'kn': '# ರೂಪಾಯಿ ನಗದು ಬಂದಿದೆ',
  'ml': '# രൂപ ക്യാഷ് കിട്ടി',
  'mr': '# रुपये रोख मिळाले',
  'bn': '# টাকা নগদ পাওয়া গেছে',
  'gu': '# રૂપિયા રોકડા મળ્યા',
  'pa': '# ਰੁਪਏ ਨਕਦ ਮਿਲੇ',
  'or': '# ଟଙ୍କା ନଗଦ ମିଳିଲା',
  'ur': '# روپے نقد ملے',
};

const _online = {
  'en': 'Online payment, # rupees',
  'te': 'ఆన్‌లైన్ పేమెంట్, # రూపాయలు',
  'hi': 'ऑनलाइन पेमेंट, # रुपये',
  'ta': 'ஆன்லைன் பேமெண்ட், # ரூபாய்',
  'kn': 'ಆನ್‌ಲೈನ್ ಪೇಮೆಂಟ್, # ರೂಪಾಯಿ',
  'ml': 'ഓൺലൈൻ പേയ്‌മെന്റ്, # രൂപ',
  'mr': 'ऑनलाइन पेमेंट, # रुपये',
  'bn': 'অনলাইন পেমেন্ট, # টাকা',
  'gu': 'ઓનલાઇન પેમેન્ટ, # રૂપિયા',
  'pa': 'ਔਨਲਾਈਨ ਪੇਮੈਂਟ, # ਰੁਪਏ',
  'or': 'ଅନଲାଇନ ପେମେଣ୍ଟ, # ଟଙ୍କା',
  'ur': 'آن لائن پیمنٹ, # روپے',
};

/// Cash and online parts of a payments list ([{method, amount_paise}]).
(int, int) askodoxMoneyParts(Iterable<AskodoxJson> payments) {
  var cash = 0, online = 0;
  for (final p in payments) {
    final paise = askodoxPosInt(p['amount_paise']);
    if ('${p['method']}' == 'cash') {
      cash += paise;
    } else {
      online += paise;
    }
  }
  return (cash, online);
}

/// This phone already heard the bank / app message of this very money in the last [within].
bool askodoxAlreadyHeard(Iterable<Map<dynamic, dynamic>> events, int paise, int nowMs, {Duration within = const Duration(minutes: 5)}) =>
    events.any((e) =>
        e['excluded'] != true &&
        e['test'] != true &&
        (e['direction'] == null || e['direction'] == 'in') &&
        askodoxPosInt(e['amount_paise']) == paise &&
        e['at_ms'] is num &&
        nowMs - (e['at_ms'] as num).toInt() < within.inMilliseconds &&
        nowMs - (e['at_ms'] as num).toInt() > -60000);

/// Money taken at the counter: said at once. Never waited for, never stops a bill.
typedef AskodoxMoneySaid = void Function({int cash, int online});

final askodoxMoneySaidProvider = Provider<AskodoxMoneySaid>((ref) => ({int cash = 0, int online = 0}) {
      if (!askodoxMoneySaidOn || cash + online <= 0) return;
      unawaited(_say(ref, cash, online).catchError((_) {}));
    });

/// Another line of the counter in the same voice ("Raju is taking it"), in the language of the screen. It waits until the
/// money just taken has been said.
typedef AskodoxCounterSay = void Function(String Function(String language) line);

final askodoxCounterSayProvider = Provider<AskodoxCounterSay>((ref) => (line) {
      if (!askodoxMoneySaidOn) return;
      unawaited(() async {
        final wait = const Duration(milliseconds: 3500) - DateTime.now().difference(_lastSaid);
        if (wait > Duration.zero) await Future<void>.delayed(wait);
        if (await ref.read(askodoxPaymentAlertsBridgeProvider).soundOn() == false) return;
        final language = _language(ref);
        await _speak(line(language), language, ++askodoxGuideSpeechTurn);
      }()
          .catchError((_) {}));
    });

String _language(Ref ref) => ref.read(appSettingsProvider).locale?.languageCode ?? PlatformDispatcher.instance.locale.languageCode;

DateTime _lastSaid = DateTime.fromMillisecondsSinceEpoch(0);

/// The last amounts said: the same price again needs no net and no wait (one app run).
final _kept = <String, Uint8List>{};

Future<void> _say(Ref ref, int cash, int online) async {
  // One voice at a time with the guide's lines: the newest is heard, X / Cancel silences it too.
  final turn = ++askodoxGuideSpeechTurn;
  _lastSaid = DateTime.now();
  final language = _language(ref);
  final phone = ref.read(askodoxPaymentAlertsBridgeProvider);
  if (await phone.soundOn() == false) return; // the person turned every payment sound off
  if (online > 0 && askodoxAlreadyHeard(await phone.localEvents(), online, DateTime.now().millisecondsSinceEpoch)) online = 0;
  final text = [
    if (cash > 0) askodoxMoneySaidLine(cash, cash: true, language: language),
    if (online > 0) askodoxMoneySaidLine(online, cash: false, language: language),
  ].join('. ');
  await _speak(text, language, turn);
}

Future<void> _speak(String text, String language, int turn) async {
  if (text.isEmpty) return;
  final audio = _kept['$language|$text'] ??
      await const ReplySpeechService().sarvamAudio(text, locale: language, timeout: const Duration(seconds: 6));
  if (audio == null || turn != askodoxGuideSpeechTurn) return;
  if (_kept.length > 80) _kept.remove(_kept.keys.first);
  _kept['$language|$text'] = audio;
  _lastSaid = DateTime.now();
  await const MethodChannel('com.askodox.app/device').invokeMethod<bool>('playReplyAudio', {'bytes': audio, 'languageCode': language});
}
