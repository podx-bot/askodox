import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/auth/domain/opening_words.dart';
import 'package:podx/features/auth/domain/opening_words_more.dart';

void main() {
  test('every line of the opening pages stands in seven languages (owner 2027-01-02: "OTP, languages, all of it")', () {
    for (final entry in askodoxOpeningMore.entries) {
      expect(entry.value.keys.toSet(), askodoxOpeningWords.keys.toSet(), reason: entry.key);
      for (final line in entry.value.entries) {
        expect(line.value.trim(), isNotEmpty, reason: '${entry.key} ${line.key}');
        // A sentence left in English would be read by nobody who chose this language ("OTP", "ASKODOX", "SMS" are names).
        final latin = line.value.replaceAll(RegExp(r'ASKODOX|OTP|SMS|WhatsApp|Google'), '');
        expect(RegExp(r'[A-Za-z]{3,}').hasMatch(latin), isFalse, reason: '${entry.key} ${line.key}: ${line.value}');
      }
    }
  });

  test('the app_words files hold these lines too: the rest of the app says them without asking a model', () {
    for (final language in askodoxOpeningMore.keys) {
      final kept = (jsonDecode(File('backend/app/assets/app_words/$language.json').readAsStringSync()) as Map).cast<String, dynamic>();
      for (final key in askodoxOpeningWords.keys) {
        final english = askodoxOpeningWords[key]!.$1;
        expect(kept[english], isNotNull, reason: '$language: $english');
      }
    }
  });

  test('a language without its own list gets the English line, never an empty one', () {
    expect(askodoxOpeningWord('begin', 'en'), 'Let us begin');
    expect(askodoxOpeningWord('begin', 'te'), 'మొదలుపెడదాం');
    expect(askodoxOpeningWord('resendIn', 'te'), contains('{0}'));
    expect(askodoxOpeningWord('begin', 'hi'), 'शुरू करें');
    expect(askodoxOpeningWord('begin', 'ur'), isNotEmpty);
    expect(askodoxGoOnIn('bn', 'বাংলা'), contains('বাংলা'));
  });

  test('the name inside what was said, and only that', () {
    expect(askodoxNameFromSaid('నా పేరు రవి కుమార్.'), 'రవి కుమార్');
    expect(askodoxNameFromSaid('నా పేరు లక్ష్మి అండి'), 'లక్ష్మి');
    expect(askodoxNameFromSaid('My name is Asha K.'), 'Asha K');
    expect(askodoxNameFromSaid('मेरा नाम राजेश कुमार है।'), 'राजेश कुमार');
    expect(askodoxNameFromSaid('ரவி'), 'ரவி');
    expect(askodoxNameFromSaid('Ravi'), 'Ravi');
    expect(askodoxNameFromSaid('  . '), isEmpty);
    expect(askodoxNameFromSaid('a b c d e f g h').split(' '), hasLength(5), reason: 'a whole speech is no name');
  });

  test('no word a person must not meet: stop', () {
    for (final pair in askodoxOpeningWords.values) {
      expect(pair.$2.contains('ఆ' 'పు'), isFalse);
    }
  });
}
