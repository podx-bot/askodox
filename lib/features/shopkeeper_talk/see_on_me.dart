import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../services/media_picker.dart';
import '../try_on/making_picture.dart';
import '../try_on/try_on_screen.dart' show askodoxTryOnProblem;

/// Reads the shop's picture of the thing (a provider, so tests need no network).
final askodoxSeePictureProvider = Provider<Future<Uint8List?> Function(String url)>((ref) => (url) async {
      try {
        final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 15));
        final ok = r.statusCode == 200 && (r.headers['content-type'] ?? '').startsWith('image/');
        return ok && r.bodyBytes.length < 8000000 ? r.bodyBytes : null;
      } catch (_) {
        return null;
      }
    });

/// "How will this look on me?" INSIDE the talk (owner 2026-12-24): your photo -> one AI picture under the seller's words,
/// no other page. Same engine, limits and rules as the try-on page (`POST /api/images/try-on`): nothing is kept.
class AskodoxSeeOnMe extends ConsumerStatefulWidget {
  const AskodoxSeeOnMe({super.key, required this.name, required this.imageUrl, this.inHome = false, this.onShown});
  final String name;
  final String imageUrl;
  final bool inHome;
  final VoidCallback? onShown;

  @override
  ConsumerState<AskodoxSeeOnMe> createState() => _AskodoxSeeOnMeState();
}

class _AskodoxSeeOnMeState extends ConsumerState<AskodoxSeeOnMe> with AutomaticKeepAliveClientMixin {
  Uint8List? _picture;
  String _label = '';
  String _problem = '';
  bool _busy = false;
  Uint8List? _mine;

  /// The thing's own picture is read while the person picks theirs, so the making starts at once.
  Future<Uint8List?>? _thing;

  /// A made picture stays while the talk is scrolled.
  @override
  bool get wantKeepAlive => _picture != null || _busy;

  Future<void> _make(String source) async {
    if (_busy) return;
    final te = Localizations.localeOf(context).languageCode == 'te';
    _thing ??= ref.read(askodoxSeePictureProvider)(widget.imageUrl);
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _busy = true;
      _mine = picked.first.bytes;
      _problem = '';
    });
    updateKeepAlive();
    final thing = await _thing;
    if (thing == null) _thing = null; // the next tap reads it again
    if (!mounted) return;
    var problem = thing == null
        ? askodoxWords(te, 'ఈ వస్తువు ఫోటో తెరుచుకోలేదు. ఇంకోటి అడిగి చూడండి.', 'The picture of this thing did not open. Try another one.')
        : '';
    Uint8List? made;
    var label = '';
    if (thing != null) {
      final result = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>('/api/images/try-on',
          body: {
            'mode': widget.inHome ? 'in_home' : 'on_me',
            'person_or_place': {'data_base64': base64Encode(picked.first.bytes)},
            'item': {'data_base64': base64Encode(thing)},
            'item_name': widget.name,
            'consent': true, // the words above the buttons say whose photo it may be
            'language': te ? 'te' : 'en',
          },
          options: const ApiRequestOptions(timeout: Duration(seconds: 150)));
      if (!mounted) return;
      if (result case ApiSuccess<Map<String, Object?>>(:final data)) {
        if (data['ok'] == true) {
          try {
            made = base64Decode('${data['image_base64'] ?? ''}');
            label = '${data['label'] ?? ''}';
          } on FormatException {
            problem = askodoxTryOnProblem('failed', te);
          }
        } else {
          problem = askodoxTryOnProblem('${data['code'] ?? ''}', te);
        }
      } else {
        final status = (result as ApiError<Map<String, Object?>>).failure.statusCode;
        problem = askodoxTryOnProblem(switch (status) { 401 || 403 => 'sign_in', 402 => 'credits_low', _ => 'failed' }, te);
      }
    }
    setState(() {
      _busy = false;
      _picture = made ?? _picture;
      _label = made == null ? _label : label;
      _problem = problem;
    });
    updateKeepAlive();
    if (made != null) widget.onShown?.call();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = Localizations.localeOf(context).languageCode == 'te';
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_picture != null) ...[
          ClipRRect(
              borderRadius: BorderRadius.circular(16), child: Image.memory(_picture!, key: const Key('askodoxSeePicture'))),
          const SizedBox(height: 4),
          Text(_label, style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
        ] else
          Text(
              widget.inHome
                  ? askodoxWords(te, 'మీ గది లేదా గోడ ఫోటో పెట్టండి. ఫోటో దాచుకోము.', 'Add a photo of your room or wall. It is not kept.')
                  : askodoxWords(te, 'మీ ఫోటో, లేదా ఒప్పుకున్న పెద్దవాళ్ళ (18 దాటినవాళ్ళ) ఫోటో పెట్టండి. ఫోటో దాచుకోము.',
                      'Add your photo, or one of an adult (over 18) who agreed. It is not kept.'),
              style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
        const SizedBox(height: 6),
        if (_busy && _mine != null)
          AskodoxMakingPicture(photo: _mine!)
        else
          Row(children: [
            Expanded(
              child: OutlinedButton(
                  key: const Key('askodoxSeeCamera'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: () => unawaited(_make('camera')),
                  child: Text(askodoxWords(te, 'ఫోటో తీయి', 'Take a photo'))),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                  key: const Key('askodoxSeeGallery'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: () => unawaited(_make('photos')),
                  child: Text(askodoxWords(te, 'గ్యాలరీ నుంచి', 'From the gallery'))),
            ),
          ]),
        if (_problem.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_problem, key: const Key('askodoxSeeProblem'), style: TextStyle(color: AskodoxLook.bad))),
      ]),
    );
  }
}
