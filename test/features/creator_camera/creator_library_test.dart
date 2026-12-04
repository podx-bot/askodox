import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/creator_camera/creator_library.dart';

void main() {
  test('a take is kept inside the app, listed newest first, flags remembered, removed', () async {
    final root = await Directory.systemTemp.createTemp('creator');
    addTearDown(() => root.delete(recursive: true));
    final library = AskodoxCreatorLibrary(base: () async => root);
    Future<String> take(String name) async {
      final f = File('${root.path}/$name')..writeAsBytesSync(List.filled(2048, 7));
      return f.path;
    }

    final first = await library.keep(await take('a.mp4'), at: DateTime(2026, 12, 4, 9, 20, 33));
    final second = await library.keep(await take('b.mp4'), at: DateTime(2026, 12, 4, 9, 25));
    expect(File('${root.path}/a.mp4').existsSync(), isFalse, reason: 'moved, not copied');
    expect(first.file.path, contains('askodox_creator'));
    expect(first.title, 'Creator video 4 Dec 2026 09:20:33');
    var list = await library.list();
    expect(list.map((c) => c.title), [second.title, first.title]);
    expect(list.first.uploaded, isFalse);
    await library.mark(list.last, uploaded: true, posted: true);
    list = await library.list();
    expect(list.last.uploaded && list.last.posted, isTrue);
    expect(list.last.bytes, 2048);
    await library.remove(list.first);
    expect((await library.list()).length, 1);
  });

  test('the title has no long run of digits (the server hides those as phone numbers)', () {
    final t = askodoxCreatorTitle(DateTime(2026, 1, 9, 7, 5, 3));
    expect(t, 'Creator video 9 Jan 2026 07:05:03');
    expect(RegExp(r'\d{5,}').hasMatch(t.replaceAll(RegExp(r'[^0-9 ]'), ' ')), isFalse);
    expect(askodoxMegabytes(5 * 1024 * 1024), '5.0 MB');
    expect(askodoxMegabytes(25 * 1024 * 1024), '25 MB');
  });
}
