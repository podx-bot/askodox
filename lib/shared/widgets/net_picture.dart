import 'dart:async';
import 'dart:io' show HttpClient;
import 'dart:math' show max, min;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart' show IOClient;

import '../../core/storage/own_files.dart';

/// EVERY picture from the net is drawn by this one piece (full audit 2026-12-28): never `Image.network` on a page.
///
/// * kept on the phone (60 MB, what was not seen for the longest goes first), so a shop's 60 item photos are not downloaded
///   again at every opening of the app and stand there without net too;
/// * opened at the size of its box, not as a full photo: a small phone holds many more of them;
/// * our own pictures come as the server's small copy (`?w=240`) when the box is small;
/// * put away at sign-out ([AskodoxPictures.forget]).
class AskodoxNetPicture extends StatelessWidget {
  const AskodoxNetPicture(
    this.url, {
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.fallback,
    this.waiting,
    this.whole = false,
    this.semanticLabel,
  });

  final String url;

  /// The size of its box; without it the picture is opened no larger than the screen is wide.
  final double? width, height;
  final BoxFit fit;

  /// Shown when the picture does not come (nothing when not given).
  final Widget? fallback;

  /// Shown until it is here (nothing when not given).
  final Widget? waiting;

  /// For looking closely (the full-screen viewer): not made smaller.
  final bool whole;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Image(
        image: askodoxNetImage(context, url, width: width, height: height, fit: fit, whole: whole),
        width: width,
        height: height,
        fit: fit,
        semanticLabel: semanticLabel,
        gaplessPlayback: true,
        frameBuilder: waiting == null ? null : (_, child, frame, now) => frame == null && !now ? waiting! : child,
        errorBuilder: (_, __, ___) => fallback ?? const SizedBox.shrink(),
      );
}

/// Pictures for the app's own screenshots (test/look): a widget test has no net.
@visibleForTesting
ImageProvider? Function(String url)? askodoxPictureStandIn;

/// The same picture for a round photo or a background. [headers] = a private one (the person's own photo).
ImageProvider askodoxNetImage(BuildContext context, String url,
    {double? width, double? height, BoxFit fit = BoxFit.cover, bool whole = false, Map<String, String>? headers}) {
  final standIn = askodoxPictureStandIn?.call(url);
  if (standIn != null) return standIn;
  // The web app has no disk, a widget test no net: the plain way.
  if (!askodoxKeepsFiles) return NetworkImage(url, headers: headers);
  final screen = MediaQuery.maybeSizeOf(context)?.width ?? 400;
  final sharp = MediaQuery.maybeDevicePixelRatioOf(context) ?? 3;
  int? points(double? side, double? other) => switch (side) {
        final s? when s.isFinite => _round(s * sharp),
        final _? => _round(screen * sharp),
        _ => other == null ? _round(screen * sharp) : null,
      };
  final w = whole ? null : points(width, height);
  final h = whole || height == null || !height.isFinite ? null : points(height, width);
  return AskodoxKeptPicture(askodoxSmallPicture(url, w, h), w: w, h: h, cover: fit == BoxFit.cover, headers: headers);
}

int _round(double points) => (points / 16).ceil() * 16;

/// A shop's daily post: its picture never changes, another picture is another post.
final _postPictures = RegExp(r'^/api/shop-posts/[^/]+/image$');

final _ourPictures = RegExp(r'^/(media/staff/|api/catalog/photos/|api/pos/shops/[^/]+/photo/)');

/// Our own kept pictures have a small copy for lists; an older server does not know `w` and sends the picture as before.
@visibleForTesting
String askodoxSmallPicture(String url, int? w, int? h) {
  if (w == null && h == null) return url;
  final long = max(w ?? 0, h ?? 0), short = min(w ?? long, h ?? long);
  if (long > 240 || short > 192) return url;
  final at = Uri.tryParse(url);
  if (at == null || !_ourPictures.hasMatch(at.path) || at.queryParameters.containsKey('w')) return url;
  return at.replace(queryParameters: {...at.queryParameters, 'w': '240'}).toString();
}

/// Where the bytes come from: the phone first, then the net.
class AskodoxPictures {
  AskodoxPictures._();

  static final kept = AskodoxKeptFiles('askodox_pictures', most: 60 << 20);
  static const _most = 15 << 20;

  /// How long a kept picture is taken for the one of now. Ours with a number of its own (`?v=`) never change; ours without one
  /// can (a photo that was taken again): the hour our server says; a store's page: a day.
  @visibleForTesting
  static Duration? fresh(String url) {
    final at = Uri.tryParse(url);
    if (at != null && _postPictures.hasMatch(at.path)) return null;
    if (at == null || !_ourPictures.hasMatch(at.path)) return const Duration(days: 1);
    return (at.queryParameters['v'] ?? '').isEmpty ? const Duration(hours: 1) : null;
  }

  static http.Client? _client;
  @visibleForTesting
  static set client(http.Client? client) => _client = client;

  /// Tests answer here.
  @visibleForTesting
  static Future<Uint8List?> Function(Uri at, Map<String, String>? headers) fetch = _fetch;

  static Future<Uint8List?> _fetch(Uri at, Map<String, String>? headers) async {
    final client = _client ??= IOClient(HttpClient()
      ..maxConnectionsPerHost = 6
      ..connectionTimeout = const Duration(seconds: 15));
    final out = await client.get(at, headers: headers).timeout(const Duration(seconds: 60));
    if (out.statusCode != 200 || out.bodyBytes.length > _most) return null;
    // A page of words instead of the picture (a store that wants no apps, a Wi-Fi that asks for a sign-in): never kept as one.
    final kind = (out.headers['content-type'] ?? '').toLowerCase();
    if (kind.startsWith('text/') || kind.contains('json')) return null;
    return out.bodyBytes;
  }

  static Future<Uint8List> bytes(String url, {Map<String, String>? headers}) async {
    final came = await kept.get(url, () => fetch(Uri.parse(url), headers), fresh: fresh(url));
    if (came == null) throw StateError('no picture');
    return came;
  }

  /// Sign-out, delete account: a person's own photo must not wait for the next one.
  static Future<void> forget() async {
    try {
      PaintingBinding.instance.imageCache.clear();
    } catch (_) {} // no screen yet
    await kept.clear();
  }
}

/// One picture at one size, in the memory of the app like any other.
@immutable
class AskodoxKeptPicture extends ImageProvider<AskodoxKeptPicture> {
  const AskodoxKeptPicture(this.url, {this.w, this.h, this.cover = true, this.headers});
  final String url;

  /// The box in the phone's own points; null = that side is free.
  final int? w, h;
  final bool cover;
  final Map<String, String>? headers;

  @override
  Future<AskodoxKeptPicture> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(AskodoxKeptPicture key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _open(decode), scale: 1, debugLabel: 'kept picture');

  Future<ui.Codec> _open(ImageDecoderCallback decode) async {
    try {
      final bytes = await AskodoxPictures.bytes(url, headers: headers);
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes), getTargetSize: size);
    } catch (_) {
      // Not remembered as "no picture": the next time it is drawn it is asked again.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  /// Never larger than it is, never smaller than its box needs.
  @visibleForTesting
  ui.TargetImageSize size(int wide, int high) {
    final byW = w == null ? null : w! / wide, byH = h == null ? null : h! / high;
    final scale = byW != null && byH != null ? (cover ? max(byW, byH) : min(byW, byH)) : byW ?? byH ?? 1;
    if (scale >= 1) return ui.TargetImageSize(width: wide, height: high);
    return ui.TargetImageSize(width: max(1, (wide * scale).round()), height: max(1, (high * scale).round()));
  }

  @override
  bool operator ==(Object other) =>
      other is AskodoxKeptPicture && other.url == url && other.w == w && other.h == h && other.cover == cover;

  @override
  int get hashCode => Object.hash(url, w, h, cover);
}
