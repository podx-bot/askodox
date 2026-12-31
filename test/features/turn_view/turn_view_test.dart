import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/file_upload.dart';
import 'package:podx/features/turn_view/turn_view.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/media_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repo extends AskodoxPosRepository {
  _Repo() : super(MockApiClient(), authToken: 'tok');
  String standing = '';
  final did = <String>[];
  final answers = <AskodoxJson>[];
  bool old = false;

  @override
  Future<String> itemTurn(String biz, String id) async => old ? throw const AskodoxPosException('not_found') : standing;
  @override
  Future<AskodoxJson> itemTurnMake(String biz, String id, AskodoxUpload video) async {
    did.add('make');
    return answers.removeAt(0);
  }

  @override
  Future<AskodoxJson> itemTurnKeep(String biz, String id, String turn) async {
    did.add('keep $turn');
    return {'turn': turn};
  }

  @override
  Future<AskodoxJson> itemTurnDrop(String biz, String id, String turn) async {
    did.add('drop $turn');
    return {'turn': ''};
  }
}

class _Videos implements AskodoxMediaPicker {
  final asked = <String>[];
  @override
  Future<List<ChatAttachment>> pick(String source) async {
    asked.add(source);
    return [ChatAttachment(name: 'round.mp4', bytes: Uint8List.fromList([1, 2, 3]))];
  }
}

void main() {
  late _Repo repo;
  late _Videos videos;
  void Function(String)? page;

  Future<void> pump(WidgetTester tester, Widget child, {double width = 320}) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (_) async => null);
    videos = _Videos();
    await tester.binding.setSurfaceSize(Size(width, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(repo),
      askodoxMediaPickerProvider.overrideWithValue(videos),
      askodoxTurnCanvasProvider.overrideWithValue((turn, onEvent) {
        page = onEvent;
        return Center(child: Text('turning $turn'));
      }),
    ], child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)))));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  setUp(() => repo = _Repo());
  const row = AskodoxTurnRow(businessId: 'b1', product: {'id': 'p1', 'name': 'Laptop table'});

  testWidgets('filmed, looked at, filmed again, then his yes puts it on the item', (tester) async {
    repo.answers.addAll([
      {'turn': '', 'problem': 'short'},
      {'turn': 'a1', 'closed': false, 'problem': ''},
      {'turn': 'a2', 'closed': true, 'problem': ''},
    ]);
    await pump(tester, row);
    await tap(tester, 'askodoxTurnFilm');
    expect(find.textContaining('10 seconds'), findsOneWidget, reason: 'the way out is said');
    await tap(tester, 'askodoxTurnFilm');
    expect(find.text('turning a1'), findsOneWidget);
    expect(find.textContaining('only the sides you filmed'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tap(tester, 'askodoxTurnEdit');
    expect(find.text('turning a2'), findsOneWidget);
    expect(find.textContaining('only the sides you filmed'), findsNothing);
    await tap(tester, 'askodoxTurnYes');
    expect(repo.did, ['make', 'make', 'drop a1', 'make', 'keep a2']);
    expect(videos.asked, ['turnvideo', 'turnvideo', 'turnvideo']);
    await tap(tester, 'askodoxTurnSee');
    expect(find.text('turning a2'), findsOneWidget);
    expect(find.byKey(const Key('askodoxTurnYes')), findsNothing, reason: 'only a look');
  });

  testWidgets('no = nothing stands on the item; one that stands can be taken off', (tester) async {
    repo.answers.add({'turn': 'b1', 'closed': true, 'problem': ''});
    await pump(tester, row);
    await tap(tester, 'askodoxTurnGallery');
    await tap(tester, 'askodoxTurnNo');
    expect(repo.did, ['make', 'drop b1']);
    expect(find.byKey(const Key('askodoxTurnSee')), findsNothing);
    repo = _Repo()..standing = 'c1';
    await tester.pumpWidget(const SizedBox());
    await pump(tester, row);
    await tap(tester, 'askodoxTurnOff');
    await tap(tester, 'askodoxTurnOffYes');
    expect(repo.did, ['drop c1']);
    expect(find.byKey(const Key('askodoxTurnSee')), findsNothing);
  });

  testWidgets('a server without it shows no row; a page that does not open can be tried again', (tester) async {
    repo.old = true;
    await pump(tester, row);
    expect(find.byKey(const Key('askodoxTurnRow')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, const SizedBox(height: 700, child: AskodoxTurnScreen(turn: 'd1', name: 'Table')));
    page!('failed');
    await tester.pumpAndSettle();
    expect(find.text('turning d1'), findsNothing);
    await tap(tester, 'askodoxTurnRetry');
    expect(find.text('turning d1'), findsOneWidget);
  });
}
