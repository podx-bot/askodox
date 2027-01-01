import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/providers/app_settings_provider.dart';
import 'package:podx/features/home/domain/conversation_language.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('script detection works for every supported script, not only Telugu', () {
    expect(askodoxScriptLanguage('నాకు TV కావాలి'), 'te');
    expect(askodoxScriptLanguage('मुझे टीवी चाहिए'), 'hi');
    expect(askodoxScriptLanguage('எனக்கு டிவி வேண்டும்'), 'ta');
    expect(askodoxScriptLanguage('ನನಗೆ ಟಿವಿ ಬೇಕು'), 'kn');
    expect(askodoxScriptLanguage('എനിക്ക് ടിവി വേണം'), 'ml');
    expect(askodoxScriptLanguage('আমার টিভি চাই'), 'bn');
    expect(askodoxScriptLanguage('ମୋତେ ଟିଭି ଦରକାର'), 'or');
    expect(askodoxScriptLanguage('I want a TV'), isNull);
  });

  test('sticky: short Latin replies keep the language; a real English sentence or an explicit ask switches', () {
    String next(String current, String msg) => askodoxNextConversationLanguage(current: current, message: msg);
    expect(next('te', 'yes'), 'te');
    expect(next('te', 'show me'), 'te');
    expect(next('te', '43 inch Samsung'), 'te');
    expect(next('te', 'I would like to see cheaper options please'), 'en');
    expect(next('te', 'reply in English'), 'en');
    expect(next('en', 'telugu lo cheppu'), 'te');
    expect(next('en', 'हिंदी में बताओ'), 'hi');
  });

  test('labels exist for every app language and fall back to English for others', () {
    for (final lang in ['en', 'te', 'hi', 'or']) {
      for (final key in ['found', 'no_local', 'online', 'refer', 'join', 'send_request', 'details', 'open', 'compare']) {
        expect(askodoxChatLabel(key, lang), isNot(key), reason: '$lang/$key');
      }
    }
    expect(askodoxChatLabel('found', 'te', count: 3), contains('3'));
    expect(askodoxChatLabel('open', 'ta'), 'Open');
  });

  test('the conversation language survives an app restart', () async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer();
    await c.read(askodoxConversationLanguageProvider.notifier).observe('నాకు TV కావాలి');
    expect(c.read(askodoxReplyLanguageProvider), 'te');
    c.dispose();
    final restarted = ProviderContainer();
    addTearDown(restarted.dispose);
    restarted.read(askodoxConversationLanguageProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(restarted.read(askodoxReplyLanguageProvider), 'te');
  });

  test('Section 15: short replies never reset the language; romanized Indian languages are recognised', () {
    for (final short in ['yes', 'ok', 'go', '?', '? ', 'Sony', '43 inch', 'show me', 'order it']) {
      expect(askodoxNextConversationLanguage(current: 'te', message: short), 'te', reason: short);
      expect(askodoxNextConversationLanguage(current: 'hi', message: short), 'hi', reason: short);
    }
    expect(askodoxNextConversationLanguage(current: 'en', message: 'naku 43 inch TV kavali ekkada dorukutundi'), 'te');
    expect(askodoxNextConversationLanguage(current: 'en', message: 'mujhe AC service chahiye kahan milega'), 'hi');
    expect(askodoxNextConversationLanguage(current: 'te', message: '? telugu lo'), 'te');
    expect(askodoxNextConversationLanguage(current: 'te', message: 'Can you please show me the cheapest options nearby'), 'en',
        reason: 'a real English sentence still switches');
    expect(askodoxNextConversationLanguage(current: 'en', message: 'I need a good AC mechanic near me today'), 'en',
        reason: 'plain English is never mistaken for a romanized language');
    expect(askodoxRomanizedLanguage('kya'), isNull, reason: 'one marker is not enough');
  });
  test('what the server heard is the chat\'s language, also for words no table knows; an older version\'s lock is gone', () async {
    SharedPreferences.setMockInitialValues({
      'askodox.conversation.language.lock.v1': 'en',
      'askodox.conversation.language.v1': 'en',
    });
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(appSettingsProvider.notifier).setLocale(const Locale('en'));
    final notifier = c.read(askodoxConversationLanguageProvider.notifier);
    await notifier.observe('frize konali'); // owner 2027-01-01: answered in English, for no table has the word
    expect(c.read(askodoxReplyLanguageProvider), 'en', reason: 'only the first guess');
    await notifier.heard('te');
    expect(c.read(askodoxReplyLanguageProvider), 'te');
    await notifier.observe('dep frezee');
    expect(c.read(askodoxReplyLanguageProvider), 'te', reason: 'a product name keeps it');
    await notifier.heard('');
    expect(c.read(askodoxReplyLanguageProvider), 'te');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('askodox.conversation.language.lock.v1'), isFalse);
    expect(prefs.getString('askodox.conversation.language.v1'), 'te');
  });

  test('Tenglish request is treated as explicit Telugu-family conversation preference', () {
    expect(askodoxExplicitLanguageSwitch('tenglish lo matladandi'), 'te');
    expect(askodoxExplicitLanguageSwitch('telugu english mix lo cheppu'), 'te');
  });

  test('the language picked for the screens never ties the answers', () async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final notifier = c.read(askodoxConversationLanguageProvider.notifier);
    await notifier.observe('నాకు TV కావాలి');
    c.read(appSettingsProvider.notifier).setLocale(const Locale('en'));
    notifier.screensChanged();
    expect(c.read(askodoxReplyLanguageProvider), 'en', reason: 'nothing said since');
    await notifier.observe('నాకు TV కావాలి');
    expect(c.read(askodoxReplyLanguageProvider), 'te', reason: 'they speak Telugu, the buttons are English');
    await notifier.observe('I would like to see the cheapest options available near me');
    expect(c.read(askodoxReplyLanguageProvider), 'en');
  });

  test('APK 1316: Telugu speech gets Telugu replies even when the app UI language is English (no lock)', () async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(appSettingsProvider.notifier).setLocale(const Locale('en'));
    expect(c.read(askodoxReplyLanguageProvider), 'en', reason: 'nothing said yet: the UI language');
    final notifier = c.read(askodoxConversationLanguageProvider.notifier);
    await notifier.observe('నాకు పుల్కా తినాలని ఉంది, దగ్గరలో ఎవరైనా అమ్ముతున్నారా?');
    expect(c.read(askodoxReplyLanguageProvider), 'te');
    await notifier.observe('Postpaid bill');
    expect(c.read(askodoxReplyLanguageProvider), 'te', reason: 'a short Latin answer keeps the language');
    await notifier.observe('Can you please show me the cheapest options nearby');
    expect(c.read(askodoxReplyLanguageProvider), 'en', reason: 'a real English sentence switches');
    await notifier.observe('నాకు బిల్ పేమెంట్ చేయాలి');
    expect(c.read(askodoxReplyLanguageProvider), 'te', reason: 'and back with the next words');
  });

  test('phone test 2026-12-15: a Telugu app + an English question = everything in English, then Telugu again', () async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(appSettingsProvider.notifier).setLocale(const Locale('te'));
    final notifier = c.read(askodoxConversationLanguageProvider.notifier);
    await notifier.observe('show me pressure cooker under 1500 rupees');
    expect(c.read(askodoxReplyLanguageProvider), 'en', reason: 'the stored language starts as en: it must still count');
    await notifier.observe('ok');
    expect(c.read(askodoxReplyLanguageProvider), 'en', reason: 'a short word keeps the language');
    await notifier.observe('వీటిలో ఏది మంచిది?');
    expect(c.read(askodoxReplyLanguageProvider), 'te');
  });

  test('an answer keeps the language of its own question', () {
    const english = 'show me pressure cooker under 1500 rupees';
    expect(askodoxAnswerLanguage([english], current: 'te'), 'en');
    expect(askodoxAnswerLanguage([english, 'ok'], current: 'te'), 'en', reason: 'a short word follows the question before it');
    expect(askodoxAnswerLanguage([english, 'వీటిలో ఏది మంచిది?'], current: 'en'), 'te');
    expect(askodoxAnswerLanguage(['mujhe AC chahiye'], current: 'te'), 'hi');
    expect(askodoxAnswerLanguage(['500'], current: 'te'), 'te', reason: 'nothing shown: the language in use');
  });
}
