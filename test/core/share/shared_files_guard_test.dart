import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Another app can open only a file from the folder the phone shares from (getTemporaryDirectory, Android's cache folder): a paper
/// written to Directory.systemTemp did not open (audit 2026-12-28, the advisor's desk).
void main() {
  test('nothing that is shared is written to the system temp folder', () {
    final wrong = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      if (file.path.endsWith('core/update/start_guard.dart')) continue; // its own small mark, never handed to another app
      if (file.readAsStringSync().contains('Directory.systemTemp')) wrong.add(file.path);
    }
    expect(wrong, isEmpty);
  });
}
