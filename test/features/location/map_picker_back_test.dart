import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/growth/data/growth_repository.dart';
import 'package:podx/features/location/presentation/map_pin_picker.dart';

class _Growth implements GrowthRepository {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

void main() {
  testWidgets('Back while the name is still coming closes the map only, never the page under it', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [growthRepositoryProvider.overrideWithValue(_Growth())],
      child: MaterialApp(
        home: Builder(
          builder: (home) => TextButton(
            onPressed: () => Navigator.of(home).push(MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push<AskodoxPlace>(MaterialPageRoute(
                      builder: (_) => AskodoxMapPinPicker(
                        title: 'Where',
                        showTiles: false,
                        namer: (lat, lon) => Future.delayed(const Duration(milliseconds: 2500), () => 'Temple Street'),
                        junctionLookup: (lat, lon) async => null,
                      ),
                    )),
                    child: const Text('ORDER PAGE'),
                  ),
                ),
              ),
            )),
            child: const Text('HOME'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('HOME'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ORDER PAGE'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxMapSurface')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('askodoxUsePin')));
    await tester.pump();
    for (var i = 0; i < 22; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // 2.3 s: nothing happened on the screen
    }
    await tester.binding.handlePopRoute(); // the phone's back
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(find.text('ORDER PAGE'), findsOneWidget, reason: 'one back = only the map closes');
  });
}
