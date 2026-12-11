import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:podx/config/localization/askodox_language_catalog.dart';
import 'package:podx/config/theme/askodox_font_loader.dart';
import 'package:podx/config/theme/askodox_fonts.dart';

Uint8List _font(int seed) => Uint8List.fromList([0, 1, 0, 0, ...List.filled(2000, seed)]);

void main() {
  test('bundled families are in pubspec with both weights; downloaded ones are on the backend and NOT bundled', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect({...askodoxBundledFontFamilies, ...askodoxDownloadedFontFamilies}, askodoxFontFallback.toSet());
    for (final family in askodoxBundledFontFamilies) {
      expect(pubspec, contains('- family: $family'), reason: family);
      for (final w in ['Regular', 'Bold']) {
        expect(pubspec, contains('assets/fonts/noto/$family-$w.ttf'), reason: '$family $w');
        expect(File('assets/fonts/noto/$family-$w.ttf').existsSync(), isTrue, reason: '$family $w file');
      }
    }
    for (final family in askodoxDownloadedFontFamilies) {
      expect(pubspec, isNot(contains(family)), reason: '$family must not ride in the Play bundle');
      for (final w in ['Regular', 'Bold']) {
        expect(File('backend/app/assets/app_files/$family-$w.ttf').existsSync(), isTrue, reason: '$family $w on backend');
      }
    }
    final backendList = File('backend/app/api/routes/app_files.py').readAsStringSync();
    for (final family in askodoxDownloadedFontFamilies) {
      expect(backendList, contains('"$family"'), reason: 'backend serves $family');
    }
  });

  test('every app language is drawn by a bundled font, a downloaded family, or Latin', () {
    const bundledOrLatin = {'en', 'te', 'hi', 'mr', 'ne', 'sa', 'kok', 'mai', 'doi', 'brx', 'sat', 'mni'};
    for (final language in AskodoxLanguageCatalog.all) {
      final family = askodoxFontFamilyForLanguage(language.code);
      expect(family != null || bundledOrLatin.contains(language.code), isTrue, reason: language.code);
      if (family != null) expect(askodoxDownloadedFontFamilies, contains(family));
    }
  });

  group('loader', () {
    late Directory dir;
    late List<String> asked;
    late List<String> registered;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('askodox_fonts');
      asked = [];
      registered = [];
    });
    tearDown(() => dir.deleteSync(recursive: true));

    AskodoxFontLoader loader({int status = 200, Uint8List? body, bool web = false}) => AskodoxFontLoader(
          client: () => MockClient((request) async {
            asked.add(request.url.pathSegments.last);
            return http.Response.bytes(body ?? _font(asked.length), status);
          }),
          folder: () async => web ? null : dir,
          register: (family, fonts) async => registered.add('$family:${fonts.length}'),
          web: web,
          enabled: true,
          fetchDelay: Duration.zero,
        );

    test('Tamil app: Tamil fetched once (both weights), kept, and read from disk next time with no network', () async {
      await loader().start(languageCode: 'ta', deviceLanguages: const ['en']);
      expect(asked, ['NotoSansTamil-Regular.ttf', 'NotoSansTamil-Bold.ttf']);
      expect(registered, ['NotoSansTamil:2']);
      expect(File('${dir.path}/NotoSansTamil-Bold.ttf').existsSync(), isTrue);
      expect(dir.listSync().where((f) => f.path.endsWith('.part')), isEmpty);

      asked.clear();
      registered.clear();
      await loader().start(languageCode: 'ta', deviceLanguages: const ['en']);
      expect(asked, isEmpty, reason: 'kept on the phone');
      expect(registered, ['NotoSansTamil:2']);
    });

    test('Telugu / English need nothing; choosing Kannada later fetches Kannada only', () async {
      final l = loader();
      await l.start(languageCode: 'te', deviceLanguages: const ['en', 'hi']);
      expect(asked, isEmpty);
      await l.ensureForLanguage('kn');
      await l.ensureForLanguage('kn');
      expect(asked, ['NotoSansKannada-Regular.ttf', 'NotoSansKannada-Bold.ttf']);
      expect(l.loaded, {'NotoSansKannada'});
    });

    test('a server error or a page that is not a font is never kept or registered', () async {
      await loader(status: 500).ensure('NotoSansGujarati');
      await loader(body: Uint8List.fromList(List.filled(4000, 60))).ensure('NotoSansGujarati');
      expect(registered, isEmpty);
      expect(dir.listSync(), isEmpty);
    });

    test('web keeps no files and fetches all eight', () async {
      await loader(web: true).start(languageCode: 'te');
      expect(registered.length, 8);
      expect(dir.listSync(), isEmpty);
    });

    test('names outside the list are ignored; switched off in tests by default', () async {
      expect(await loader().ensure('NotoSansTelugu'), isFalse);
      expect(await AskodoxFontLoader(register: (_, __) async => registered.add('x')).ensure('NotoSansTamil'), isFalse);
      expect(asked, isEmpty);
    });
  });
}
