import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'askodox_app_files.dart';

/// Pictures the app fetches once from `/api/app-files` and keeps in its own folder (owner 2027-01-02, the opening pages): the app's size
/// stays and a Shorebird patch can carry them. A changed picture gets a NEW name (-v2): phones keep the file they have.
class AskodoxAppPictures {
  AskodoxAppPictures._();
  static final instance = AskodoxAppPictures._();

  /// Tests and the picture workflow put a reader here; otherwise a widget test never fetches (no timer is left behind).
  Future<Uint8List?> Function(String name)? fetch;

  final _memory = <String, Uint8List>{};
  final _running = <String, Future<Uint8List?>>{};

  static bool get _inTest {
    if (kIsWeb) return false;
    try {
      return Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  Uint8List? now(String name) => _memory[name];

  Future<Uint8List?> get(String name) {
    final kept = _memory[name];
    if (kept != null) return Future.value(kept);
    if (fetch == null && _inTest) return Future.value();
    // A block body: `=> _running.remove(name)` would hand back this very future and wait for itself.
    return _running[name] ??= _get(name).whenComplete(() {
      _running.remove(name);
    });
  }

  /// Brings the pictures of the next pages while the person reads this one.
  void warm(Iterable<String> names) {
    for (final name in names) {
      unawaited(get(name));
    }
  }

  Future<Uint8List?> _get(String name) async {
    final own = fetch;
    if (own != null) {
      final bytes = await own(name);
      if (bytes != null && bytes.isNotEmpty) _memory[name] = bytes;
      return bytes;
    }
    File? file;
    if (!kIsWeb) {
      try {
        final dir = Directory('${(await getApplicationSupportDirectory()).path}/askodox_pictures');
        file = File('${dir.path}/$name');
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (_whole(bytes)) return _memory[name] = bytes;
        }
        await dir.create(recursive: true);
      } catch (_) {
        file = null;
      }
    }
    final bytes = await askodoxFetchAppFile(name);
    if (bytes == null || !_whole(bytes)) return null;
    _memory[name] = bytes;
    try {
      await file?.writeAsBytes(bytes, flush: true);
    } catch (_) {}
    return bytes;
  }

  /// A WebP says its own length: half a file (the phone was switched off while it was written) is fetched again.
  static bool _whole(Uint8List b) =>
      b.length > 12 && b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57 && ByteData.sublistView(b).getUint32(4, Endian.little) + 8 <= b.length;
}

/// One of those pictures, filling its box. Until it is here (or with no net) [fallback] stands in its place; it then fades in.
class AskodoxAppPicture extends StatefulWidget {
  const AskodoxAppPicture(this.name, {super.key, this.label = '', this.align = Alignment.center, this.fallback = const SizedBox.expand(), this.settle = false});

  final String name;

  /// What the picture shows, for a screen reader ('' = only decoration).
  final String label;
  final Alignment align;
  final Widget fallback;

  /// The picture comes to rest slowly, once (never on a phone that asks for less movement).
  final bool settle;

  @override
  State<AskodoxAppPicture> createState() => _AskodoxAppPictureState();
}

class _AskodoxAppPictureState extends State<AskodoxAppPicture> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant AskodoxAppPicture old) {
    super.didUpdateWidget(old);
    if (old.name != widget.name) _load();
  }

  void _load() {
    final name = widget.name;
    _bytes = AskodoxAppPictures.instance.now(name);
    if (_bytes != null) return;
    unawaited(AskodoxAppPictures.instance.get(name).then((bytes) {
      if (mounted && bytes != null && widget.name == name) setState(() => _bytes = bytes);
    }));
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) return widget.fallback;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final picture = Image.memory(
      bytes,
      fit: BoxFit.cover,
      alignment: widget.align,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      excludeFromSemantics: widget.label.isEmpty,
      semanticLabel: widget.label.isEmpty ? null : widget.label,
      errorBuilder: (_, __, ___) => widget.fallback,
      frameBuilder: (_, child, frame, now) => now || still
          ? child
          : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 350), child: child),
    );
    if (!widget.settle || still) return picture;
    return ClipRect(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 1.07, end: 1),
        duration: const Duration(seconds: 5),
        curve: Curves.easeOutCubic,
        builder: (_, scale, child) => Transform.scale(scale: scale, child: child),
        child: picture,
      ),
    );
  }
}
