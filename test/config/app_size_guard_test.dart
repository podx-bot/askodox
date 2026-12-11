import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Speed fix 7 (2026-12-11), owner: "app size must not grow". Everything pubspec.yaml puts inside the app is
/// counted here. Raising the budget is a decision, not a fix: first try WebP pictures, fetching on first use
/// (backend/app/assets/app_files, served by /api/app-files), or dropping what nobody opens.
const _budgetBytes = 1500 * 1024; // 1236 KB on 2026-12-11 (was ~5.5 MB before fix 7)

void main() {
  test('files bundled into the app stay under the size budget', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final paths = RegExp(r'^\s*-\s+(?:asset:\s+)?((?:assets/|shorebird)[^\s#]+)', multiLine: true)
        .allMatches(pubspec)
        .map((m) => m.group(1)!)
        .toSet();
    var total = 0;
    final sizes = <String, int>{};
    for (final p in paths) {
      final entity = FileSystemEntity.typeSync(p);
      expect(entity, isNot(FileSystemEntityType.notFound), reason: '$p is listed in pubspec but missing');
      final files = entity == FileSystemEntityType.directory
          ? Directory(p).listSync().whereType<File>() // pubspec folders are not recursive
          : [File(p)];
      for (final f in files) {
        sizes[f.path] = f.lengthSync();
        total += f.lengthSync();
      }
    }
    final biggest = (sizes.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(5).join(', ');
    expect(total, lessThanOrEqualTo(_budgetBytes), reason: 'bundled assets ${total ~/ 1024} KB; biggest: $biggest');
  });

  test('pictures and the companion page stay light', () {
    expect(Directory('assets/mascots').listSync().where((f) => f.path.endsWith('.png')), isEmpty,
        reason: 'mascots are WebP');
    expect(File('pubspec.yaml').readAsStringSync(), isNot(contains('engine.html')),
        reason: 'the Human HD page is fetched from the backend');
  });
}
