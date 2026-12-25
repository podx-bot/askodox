import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/shopkeeper_talk/demo_talk_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';


Map<String, Object?> paper(String state) => {
  'state': state, 'name': 'శ్రీ సాయి హాస్పిటల్', 'kind': 'హాస్పిటల్', 'place': 'మెయిన్ రోడ్, బస్ స్టాండ్ దగ్గర, ఉయ్యూరు', 'hours': '', 'customer_called': 'పేషెంట్',
  'people': [
    {'name': 'డాక్టర్ రమేష్', 'what': 'ఎముకల డాక్టర్', 'days': '', 'hours': 'ఉదయం 9 - 1, సాయంత్రం 5 - 8', 'minutes': 10, 'fee': 300, 'room': '', 'note': ''},
    {'name': 'డాక్టర్ లక్ష్మి', 'what': 'స్త్రీ రోగాల డాక్టర్', 'days': '', 'hours': 'ఉదయం 10 - 1', 'minutes': 10, 'fee': 400, 'room': '', 'note': ''},
    {'name': 'డాక్టర్ అనిల్', 'what': 'పిల్లల డాక్టర్', 'days': '', 'hours': 'సాయంత్రం 5 - 8', 'minutes': 10, 'fee': 300, 'room': '', 'note': ''},
  ],
  'things': <Object?>[], 'delivery_fee': -1,
  'facts': [{'label': 'ఎమర్జెన్సీ', 'value': '24 గంటలు'}, {'label': 'ఆరోగ్యశ్రీ', 'value': 'ఉంది'}],
  'troubles': [{'trouble': 'ఉదయం ఓపీ దగ్గర రద్దీ', 'help': 'ఇంటి నుంచే ఓపీ నంబర్'}],
  'answers': <Object?>[], 'wishes': <Object?>[], 'open': ['ఏ రోజులు, సెలవు ఎప్పుడు'],
};

class _Api extends MockApiClient {
  int n = 0;
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    if (path.contains('shopkeeper')) return ApiSuccess<T>({'talk_id': 's', 'shop': 'శ్రీ సాయి హాస్పిటల్', 'goods': const <Object?>[], 'reply': (body! as Map)['enter'] == true ? 'శుభ సాయంత్రం, శ్రీ సాయి హాస్పిటల్‌కి స్వాగతం. మీకు ఏ విషయంలో సహాయం కావాలో చెప్పండి.' : 'అవునండి, పిల్లల డాక్టర్ అనిల్ గారు ఉన్నారు. సాయంత్రం 5 నుంచి రాత్రి 8 వరకు చూస్తారు. ఫీజు ₹300.'} as T);
    final replies = ['శుభ సాయంత్రం! ASKODOX కి స్వాగతం. మీరు ఎవరు, ఏ వ్యాపారం నడుపుతున్నారు?',
      'ఓపీ దగ్గర రద్దీ తగ్గడానికి, డాక్టర్ వచ్చారా అని పేషెంట్లు ఫోన్ చేసి అడగకుండా ఉండటానికి ASKODOX సహాయపడుతుంది. మీ దగ్గర ఏ డాక్టర్లు ఉన్నారు? బోర్డు ఉంటే ఫోటో చూపించండి.',
      'ఇవన్నీ సరిగ్గా ఉన్నాయా చూసి అవును అనండి.', 'చాలా సంతోషం! ఇక మీ పేషెంట్లు ఇంటి నుంచే ఓపీ నంబర్ తీసుకోవచ్చు. మీరే పేషెంట్‌గా వచ్చి చూస్తారా?'];
    final i = n++;
    return ApiSuccess<T>({'talk_id': 'j', 'reply': replies[i], 'go': false, 'paper': i == 2 ? paper('open') : i == 3 ? paper('done') : null, 'file': i == 0 ? const <String, Object?>{} : paper('talk')} as T);
  }
}

void main() {
  testWidgets('look', (tester) async {
    Future<ByteData> read(String p) async => ByteData.sublistView(await File(p).readAsBytes());
    await tester.runAsync(() async {
      final root = Platform.environment['FLUTTER_ROOT']!;
      final te = [read('assets/look-Regular.ttf'), read('assets/look-Bold.ttf')];
      final ro = [read('$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf'), read('$root/bin/cache/artifacts/material_fonts/Roboto-Bold.ttf')];
      for (final (name, files) in [('NotoSansTelugu', te), ('Roboto', ro), ('NotoSansTamil', ro), ('NotoSansArabic', [read('assets/look-dejavu.ttf')])]) {
        final l = FontLoader(name);
        for (final f in files) {
          l.addFont(f);
        }
        await l.load();
      }
      await (FontLoader('MaterialIcons')..addFont(read('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'))).load();
    });
    void out(String name, List<int> bytes) {
      final all = base64Encode(gzip.encode(bytes));
      for (var i = 0, n = 0; i < all.length; i += 900, n++) {
        // ignore: avoid_print
        print('PAPER|$name|$n|${all.substring(i, i + 900 > all.length ? all.length : i + 900)}');
      }
    }

    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(720, 1560);
    tester.view.devicePixelRatio = 2;
    final key = GlobalKey();
    Future<void> show(Widget page) async {
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          askodoxSignedApiProvider.overrideWithValue(SignedApiClient(_Api(), 't')),
        ],
        child: RepaintBoundary(
            key: key,
            child: MaterialApp(
                debugShowCheckedModeBanner: false,
                locale: const Locale('te'),
                supportedLocales: const [Locale('te'), Locale('en')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                theme: askodoxLookTheme(),
                home: page)),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> shot(String name) async {
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 1.5);
        out(name, (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });
    }

    await show(const AskodoxDemoTalkScreen(join: true));
    Future<void> say(String box, String send, String words) async {
      await tester.enterText(find.byKey(Key(box)), words);
      await tester.tap(find.byKey(Key(send)));
      await tester.pumpAndSettle();
    }
    await say('askodoxJoinBox', 'askodoxJoinSend', 'నేను హాస్పిటల్ మేనేజ్‌మెంట్ నుంచి వచ్చాను, మా హాస్పిటల్ జాయిన్ చేయాలి');
    await shot('join1.png');
    await say('askodoxJoinBox', 'askodoxJoinSend', 'ఇంకేం లేదు, పూర్తి చేయండి');
    await tester.ensureVisible(find.byKey(const Key('askodoxJoinPaper')));
    await tester.pumpAndSettle();
    await shot('join2.png');
    await tester.ensureVisible(find.byKey(const Key('askodoxJoinYes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxJoinYes')));
    await tester.pumpAndSettle();
    await shot('join3.png');
    await tester.ensureVisible(find.byKey(const Key('askodoxJoinGoIn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxJoinGoIn')));
    await tester.pumpAndSettle();
    await say('askodoxTalkBox', 'askodoxTalkSend', 'మా బాబుకి జ్వరం, పిల్లల డాక్టర్ ఉన్నారా?');
    await shot('join4.png');
    tester.view.reset();
  });
}
