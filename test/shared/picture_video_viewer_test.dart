import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/shared/widgets/picture_viewer.dart';
import 'package:podx/shared/widgets/video_viewer.dart';

/// Owner 2026-12-04: tap a picture -> full screen, two fingers zoom in / out; the story video plays in the app.
void main() {
  testWidgets('a tapped picture opens full screen with pinch zoom and a close button', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => askodoxOpenPicture(context, 'https://api.askodox.com/api/in-app/files/png/0123', title: 'పోస్టర్'),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const Key('askodoxPictureViewer')), findsOneWidget);
    final zoom = tester.widget<InteractiveViewer>(find.byKey(const Key('askodoxPictureViewerZoom')));
    expect(zoom.maxScale, greaterThanOrEqualTo(4));
    await tester.tap(find.byKey(const Key('askodoxPictureViewerClose')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const Key('askodoxPictureViewer')), findsNothing);
  });

  test('only a picture-story video link plays inside the app', () {
    expect(askodoxIsStoryVideo(Uri.parse('https://api.askodox.com/api/in-app/explain/9a6abb468bf4cd2921e68b9830feb8b2/video')),
        isTrue);
    expect(askodoxIsStoryVideo(Uri.parse('https://www.youtube.com/watch?v=x')), isFalse);
    expect(askodoxIsStoryVideo(Uri.parse('http://api.askodox.com/api/in-app/explain/9a6abb468bf4cd2921e68b9830feb8b2/video')),
        isFalse);
  });
}
