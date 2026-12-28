// Shop updates (audit 2026-12-28): the page asked for ten pictures inside one answer and showed nothing until all had come, at
// every opening. The list comes alone now; a picture is opened by its post when it comes into view and kept on the phone.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/config/environment.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/storage/own_files.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/shops/presentation/shop_post_screens.dart';
import 'package:podx/shared/widgets/net_picture.dart';

final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

class _Server extends MockApiClient {
  _Server({required this.old});
  final bool old;
  Object? pictures;

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    pictures = options.query['pictures'];
    return ApiSuccess<T>({
      'posts': [
        for (var i = 0; i < 10; i++)
          {'id': 'spost_$i', 'business_id': 'b$i', 'caption': 'Offer $i', 'credit': 'Shop $i · ASKODOX',
            'image_base64': old ? base64Encode(_png) : ''},
      ],
    } as T);
  }
}

void main() {
  final asked = <String>[];
  final real = AskodoxPictures.fetch;
  late Directory phone;

  setUp(() {
    asked.clear();
    phone = Directory.systemTemp.createTempSync('askodox-feed');
    askodoxFilesForTest = phone;
    AskodoxPictures.kept.forgetFolder();
    AskodoxPictures.fetch = (uri, headers) async {
      asked.add('${uri.path} ${headers?['Authorization']}');
      return Uint8List.fromList(_png);
    };
  });
  tearDown(() {
    AskodoxPictures.fetch = real;
    askodoxFilesForTest = null;
    AskodoxPictures.kept.forgetFolder();
    phone.deleteSync(recursive: true);
  });

  Future<void> open(WidgetTester tester, _Server server) async {
    PaintingBinding.instance.imageCache.clear();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(AppConfig.fromEnvironment({'BACKEND_PROVIDER': 'rest', 'API_BASE_URL': 'https://api.test'})),
        askodoxSignedApiProvider.overrideWithValue(SignedApiClient(server, 'tok')),
        askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(server, authToken: 'tok')),
      ],
      child: const MaterialApp(home: AskodoxShopFeedScreen()),
    ));
    await tester.pump();
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  testWidgets('only what is seen is opened, with the sign-in; the next opening needs no net', (tester) async {
    final server = _Server(old: false);
    await open(tester, server);
    expect(server.pictures, 0);
    expect(find.text('Offer 0'), findsOneWidget);
    expect(asked.first, '/api/shop-posts/spost_0/image Bearer tok');
    expect(asked.length, lessThan(6), reason: 'the ones far down wait until they are looked at');
    final first = asked.length;
    await tester.drag(find.byType(ListView), const Offset(0, -9000));
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(asked.length, greaterThan(first));
    asked.clear();
    await open(tester, server);
    expect(asked, isEmpty, reason: 'kept on the phone');
    expect(tester.takeException(), isNull);
  });

  testWidgets('an older server that sends the pictures inside: they are drawn from there', (tester) async {
    await open(tester, _Server(old: true));
    expect(find.text('Offer 0'), findsOneWidget);
    expect(find.byKey(const Key('askodoxFeedPicture-spost_0')), findsNothing);
    expect(asked, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
