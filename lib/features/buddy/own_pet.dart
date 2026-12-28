import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/i18n/talk_lines.dart';
import '../../core/i18n/app_words.dart';

/// The person's OWN pet in real-looking videos (owner 2026-12-17, docs/designs/own-pet-videos): photos -> ASKODOX picks the
/// best one and cuts people out -> yes / no -> tap what it should do -> the video comes in a minute or two and stays.

/// Gives the pet's photos (gallery: up to 5, or one from the camera). Replaced in tests.
final askodoxPetPhotosProvider = Provider<Future<List<Uint8List>> Function({required bool camera})>((ref) => ({required bool camera}) async {
      final picker = ImagePicker();
      final files = camera
          ? [await picker.pickImage(source: ImageSource.camera, maxWidth: 1600, maxHeight: 1600, imageQuality: 85)]
          : await picker.pickMultiImage(maxWidth: 1600, maxHeight: 1600, imageQuality: 85, limit: 5);
      return [for (final file in files.whereType<XFile>().take(5)) await file.readAsBytes()];
    });

String _t(String lang, String en, String te, String hi) => lang == 'te' ? te : (lang == 'hi' ? hi : en);

/// Why something did not happen, in plain words with the way out (codes: backend routes/pet_videos.py).
String askodoxOwnPetWords(String code, String lang) {
  switch (code) {
    case 'NO_PET':
      return _t(lang, askodoxWordsFor('I could not see an animal clearly. Give a photo where its face is clear.'),
          'ఫోటోలో జంతువు సరిగ్గా కనిపించలేదు. దాని ముఖం బాగా కనిపించే ఫోటో ఇవ్వండి.', 'जानवर साफ़ नहीं दिखा। ऐसी फ़ोटो दीजिए जिसमें चेहरा साफ़ हो।');
    case 'HAS_PERSON':
      return _t(lang, askodoxWordsFor('A person is also in the photo. Give a photo with only your pet.'),
          'ఫోటోలో మనిషి కూడా ఉన్నారు. మీ పెట్ ఒక్కటే ఉన్న ఫోటో ఇవ్వండి.', 'फ़ोटो में इंसान भी है। सिर्फ़ अपने पालतू की फ़ोटो दीजिए।');
    case 'NOT_A_PHOTO':
    case 'TOO_MANY':
      return _t(lang, askodoxWordsFor('That photo did not open. Try another one.'), 'ఆ ఫోటో తెరుచుకోలేదు. ఇంకో ఫోటో ఇవ్వండి.', 'वह फ़ोटो नहीं खुली। दूसरी दीजिए।');
    case 'ONE_AT_A_TIME':
      return _t(lang, askodoxWordsFor('One video is being made now. Ask for the next one after it.'), 'ఇప్పుడు ఒక వీడియో తయారవుతోంది. అది అయ్యాక ఇంకోటి అడగండి.',
          'अभी एक वीडियो बन रहा है। उसके बाद अगला माँगिए।');
    case 'DAY_DONE':
      return _t(lang, askodoxWordsFor("Today's 5 videos are done. Make more tomorrow."), 'ఈ రోజుకి 5 వీడియోలు అయ్యాయి. రేపు మళ్ళీ చేద్దాం.',
          'आज के 5 वीडियो हो गए। कल और बनाएँगे।');
    case 'AI_CREDITS_LOW':
      return _t(lang, askodoxWordsFor('AI Credits are not enough. Recharge and ask again.'), 'AI Credits సరిపోలేదు. రీఛార్జ్ చేసి మళ్ళీ అడగండి.',
          'AI Credits कम हैं। रीचार्ज करके फिर माँगिए।');
    case 'NOT_OPEN':
      return _t(lang, askodoxWordsFor("Making videos of your own pet is not open to everyone yet. You can watch Brownie's videos now."),
          'సొంత పెట్ వీడియోలు ఇంకా అందరికీ తెరవలేదు. ఇప్పుడు బ్రౌనీ వీడియోలు చూడవచ్చు.', 'अपने पालतू के वीडियो अभी सबके लिए नहीं खुले। अभी ब्राउनी के वीडियो देखिए।');
    case 'OFFLINE':
      return _t(lang, 'It did not reach ASKODOX. Check the net and try again.', askodoxTalk('ASKODOX కి చేరలేదు. నెట్ చూసి మళ్ళీ ప్రయత్నించండి.'),
          'ASKODOX तक नहीं पहुँचा। नेट देखकर फिर कोशिश कीजिए।');
    case 'FAILED':
      return _t(lang, askodoxWordsFor('That video could not be made. Nothing was taken from your credits. Try again.'),
          'ఆ వీడియో తయారు కాలేదు. మీ క్రెడిట్స్ ఏమీ తగ్గలేదు. మళ్ళీ ప్రయత్నించండి.', 'वह वीडियो नहीं बना। आपके क्रेडिट नहीं कटे। फिर कोशिश कीजिए।');
    default:
      return _t(lang, 'It could not be done now. Try again in a little while.', askodoxTalk('ఇప్పుడు కుదరలేదు. కాసేపు ఆగి మళ్ళీ ప్రయత్నించండి.'),
          'अभी नहीं हो पाया। थोड़ी देर बाद कोशिश कीजिए।');
  }
}

@immutable
class AskodoxOwnPetAction {
  const AskodoxOwnPetAction(this.id, this.emoji, this.te, this.en, this.hi, this.state, this.video);
  final String id, emoji, te, en, hi;

  /// '' = never made, making, ready, failed.
  final String state, video;
  String say(String lang) => _t(lang, en, te, hi);

  static AskodoxOwnPetAction of(Map<Object?, Object?> raw) {
    String s(String key) => '${raw[key] ?? ''}';
    return AskodoxOwnPetAction(s('id'), s('emoji'), s('te'), s('en'), s('hi'), s('state'), s('video'));
  }
}

@immutable
class AskodoxOwnPet {
  const AskodoxOwnPet({this.canMake = false, this.credits = 0, this.photo, this.memory = false, this.asked = true, this.actions = const []});
  final bool canMake;

  /// What one video takes from the person's AI Credits (0 = nothing).
  final int credits;
  final Uint8List? photo;
  final bool memory;

  /// "Is it with you now?" was answered.
  final bool asked;
  final List<AskodoxOwnPetAction> actions;
  bool get making => actions.any((a) => a.state == 'making');

  static AskodoxOwnPet of(Map<String, Object?> raw) {
    final pet = raw['pet'];
    final actions = raw['actions'];
    return AskodoxOwnPet(
      canMake: raw['can_make'] == true,
      credits: (raw['credits'] as num?)?.toInt() ?? 0,
      photo: pet is Map ? base64Decode('${pet['photo_b64'] ?? ''}') : null,
      memory: pet is Map && pet['memory'] == true,
      asked: pet is! Map || pet['memory'] != null,
      actions: [
        if (actions is List)
          for (final a in actions.whereType<Map<Object?, Object?>>()) AskodoxOwnPetAction.of(a),
      ],
    );
  }
}

Future<void> askodoxShowOwnPet(BuildContext context, String lang) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AskodoxLook.bg,
      builder: (_) => AskodoxOwnPetSheet(lang: lang),
    );

class AskodoxOwnPetSheet extends ConsumerStatefulWidget {
  const AskodoxOwnPetSheet({super.key, required this.lang});
  final String lang;

  @override
  ConsumerState<AskodoxOwnPetSheet> createState() => _AskodoxOwnPetSheetState();
}

class _AskodoxOwnPetSheetState extends ConsumerState<AskodoxOwnPetSheet> {
  static const _device = MethodChannel('com.askodox.app/device');
  static const _path = '/api/buddy/pet';

  AskodoxOwnPet? _pet;
  bool _busy = true; // a call is running
  String _note = '';
  bool _recharge = false;

  /// The question on the page: photo / here / `make:` + action id / delete; '' = none.
  String _ask = '';
  Timer? _poll;
  VideoPlayerController? _player;
  File? _clip;
  String _playing = '';
  int _turn = 0;

  String get _lang => widget.lang;
  SignedApiClient get _api => ref.read(askodoxSignedApiProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _turn++;
    _poll?.cancel();
    final player = _player;
    final clip = _clip;
    unawaited(() async {
      try {
        await player?.dispose();
        await clip?.delete();
      } catch (_) {}
    }());
    super.dispose();
  }

  String _codeOf(ApiFailure failure) {
    if (failure.statusCode == null) return 'OFFLINE';
    final words = failure.message ?? '';
    return RegExp(r'^[A-Z_]+$').hasMatch(words) ? words : 'OTHER';
  }

  /// Takes a fresh picture of the pet from any answer; null = it failed (the note says why).
  AskodoxOwnPet? _take(ApiResult<Map<String, Object?>> out, {bool quiet = false}) {
    if (!mounted) return null;
    if (out is ApiSuccess<Map<String, Object?>>) {
      final before = _pet;
      final now = AskodoxOwnPet.of(out.data);
      String note = now.making ? '' : _note;
      if (before != null && before.making && !now.making) {
        final was = before.actions.firstWhere((a) => a.state == 'making').id;
        final done = now.actions.where((a) => a.id == was);
        if (done.isNotEmpty && done.first.state == 'ready') {
          note = '';
          scheduleMicrotask(() => unawaited(_play(done.first)));
        } else if (done.isNotEmpty) {
          note = askodoxOwnPetWords('FAILED', _lang);
        }
      }
      setState(() {
        _pet = now;
        _busy = false;
        _note = note;
        if (!now.asked && _ask.isEmpty) _ask = 'here';
      });
      _poll?.cancel();
      if (now.making) _poll = Timer(const Duration(seconds: 8), () => unawaited(_load(quiet: true)));
      return now;
    }
    final code = _codeOf((out as ApiError<Map<String, Object?>>).failure);
    setState(() {
      _busy = false;
      if (!(_pet?.asked ?? true) && _ask.isEmpty) _ask = 'here';
      if (!quiet) {
        _note = askodoxOwnPetWords(code, _lang);
        _recharge = code == 'AI_CREDITS_LOW';
      }
    });
    if (quiet && (_pet?.making ?? false)) _poll = Timer(const Duration(seconds: 15), () => unawaited(_load(quiet: true)));
    return null;
  }

  void _start() => setState(() {
        _busy = true;
        _note = '';
        _recharge = false;
        _ask = '';
      });

  Future<void> _load({bool quiet = false}) async => _take(await _api.get<Map<String, Object?>>(_path), quiet: quiet);

  Future<void> _photos({required bool camera}) async {
    List<Uint8List> photos;
    try {
      photos = await ref.read(askodoxPetPhotosProvider)(camera: camera);
    } catch (_) {
      photos = const [];
      if (mounted) setState(() => _note = askodoxOwnPetWords('NOT_A_PHOTO', _lang));
    }
    if (photos.isEmpty || !mounted) return;
    _start();
    await _dropClip();
    final now = _take(await _api.post<Map<String, Object?>>(_path,
        body: {'photos': [for (final p in photos) base64Encode(p)]}, options: const ApiRequestOptions(timeout: Duration(seconds: 170))));
    if (now?.photo != null && mounted) setState(() => _ask = 'photo');
  }

  Future<void> _answer(bool yes) async {
    final ask = _ask;
    if (ask == 'photo') {
      setState(() => _ask = yes ? 'here' : '');
      if (!yes) {
        _start();
        _take(await _api.delete<Map<String, Object?>>(_path));
      }
    } else if (ask == 'here') {
      _start();
      _take(await _api.put<Map<String, Object?>>('$_path/memory', body: {'memory': !yes}));
    } else if (ask == 'delete') {
      setState(() => _ask = '');
      if (!yes) return;
      _start();
      await _dropClip();
      _take(await _api.delete<Map<String, Object?>>(_path));
    } else if (ask.startsWith('make:')) {
      setState(() => _ask = '');
      if (!yes) return;
      _start();
      final out = await _api.post<Map<String, Object?>>('$_path/videos', body: {'action': ask.substring(5)}, options: const ApiRequestOptions(timeout: Duration(seconds: 45)));
      if (out is ApiSuccess<Map<String, Object?>>) {
        await _load();
      } else {
        _take(out);
        // No answer came back: the server may still have started it, so look before the person asks again.
        if (mounted && out is ApiError<Map<String, Object?>> && out.failure.statusCode == null) await _load(quiet: true);
      }
    }
  }

  Future<void> _dropClip() async {
    final player = _player;
    final clip = _clip;
    _turn++;
    if (mounted) {
      setState(() {
        _player = null;
        _clip = null;
        _playing = '';
      });
    }
    try {
      await player?.dispose();
      await clip?.delete();
    } catch (_) {}
  }

  Future<void> _play(AskodoxOwnPetAction action) async {
    await _dropClip();
    if (!mounted) return;
    final turn = _turn;
    setState(() {
      _busy = true;
      _note = '';
    });
    final out = await _api.get<Map<String, Object?>>('$_path/videos/${action.video}',
        options: const ApiRequestOptions(timeout: Duration(seconds: 60)));
    VideoPlayerController? next;
    File? file;
    if (out is ApiSuccess<Map<String, Object?>>) {
      try {
        file = File('${(await getTemporaryDirectory()).path}/buddy_own_${DateTime.now().millisecondsSinceEpoch}.mp4');
        await file.writeAsBytes(base64Decode('${out.data['video_b64'] ?? ''}'), flush: true);
        next = VideoPlayerController.file(file);
        await next.initialize();
        await next.setLooping(true);
      } catch (_) {
        await next?.dispose();
        next = null;
      }
    }
    if (!mounted || turn != _turn) {
      await next?.dispose();
      return;
    }
    setState(() {
      _busy = false;
      _player = next;
      _clip = file;
      _playing = next == null ? '' : action.id;
      if (next == null) _note = askodoxOwnPetWords('OFFLINE', _lang);
    });
    await next?.play();
  }

  Future<void> _tap(AskodoxOwnPetAction action) async {
    if (_busy) return;
    if (action.state == 'ready') return _play(action);
    if (_pet!.making) return setState(() => _note = askodoxOwnPetWords('ONE_AT_A_TIME', _lang));
    if (!_pet!.canMake) return setState(() => _note = askodoxOwnPetWords('NOT_OPEN', _lang));
    setState(() {
      _note = '';
      _recharge = false;
      _ask = 'make:${action.id}';
    });
  }

  Future<void> _out(bool share) async {
    final clip = _clip;
    if (clip == null) return;
    bool done = false;
    try {
      done = await _device.invokeMethod<bool>(share ? 'shareFile' : 'saveImageToGallery', {
            'path': clip.path,
            'mime': 'video/mp4',
            if (share) 'title': _t(_lang, askodoxWordsFor('Share video'), 'వీడియో షేర్', 'वीडियो शेयर'),
            if (!share) 'name': 'ASKODOX_pet_${DateTime.now().millisecondsSinceEpoch}.mp4',
          }) ??
          false;
    } catch (_) {}
    if (!mounted || share) return;
    setState(() => _note = done
        ? _t(_lang, askodoxWordsFor('Saved in your gallery.'), 'మీ గ్యాలరీలో సేవ్ అయింది.', 'आपकी गैलरी में सेव हो गया।')
        : _t(_lang, askodoxWordsFor('It could not be saved. Use Share.'), 'సేవ్ కాలేదు. షేర్ నొక్కండి.', 'सेव नहीं हुआ। शेयर दबाइए।'));
  }

  // --- drawing ----------------------------------------------------------------------------------------------------

  String _question() {
    if (_ask == 'photo') return _t(_lang, askodoxWordsFor('Use this photo?'), 'ఈ ఫోటోతో చేయనా?', 'इस फ़ोटो से बनाऊँ?');
    if (_ask == 'here') return _t(_lang, askodoxWordsFor('Is it with you now?'), 'ఇది ఇప్పుడు మీ దగ్గరే ఉందా?', 'क्या यह अभी आपके पास है?');
    if (_ask == 'delete') {
      return _t(_lang, askodoxWordsFor('Delete this photo and all its videos? They cannot come back.'), 'ఈ ఫోటో, దాని వీడియోలు అన్నీ తీసేయనా? మళ్ళీ తిరిగి రావు.',
          'यह फ़ोटो और इसके सारे वीडियो हटा दूँ? वापस नहीं आएँगे।');
    }
    final action = _pet!.actions.firstWhere((a) => 'make:${a.id}' == _ask);
    final name = '${action.emoji} ${action.say(_lang)}';
    final n = _pet!.credits;
    return n > 0
        ? _t(_lang, askodoxFill('Make the "{0}" video? It takes {1} credits.', [name, n]), '"$name" వీడియో చేయనా? $n క్రెడిట్స్ పడతాయి.',
            '"$name" वीडियो बनाऊँ? $n क्रेडिट लगेंगे।')
        : _t(_lang, askodoxFill('Make the "{0}" video?', [name]), '"$name" వీడియో చేయనా?', '"$name" वीडियो बनाऊँ?');
  }

  Widget _button(String key, String words, VoidCallback? onTap, {bool main = false}) => SizedBox(
        height: 52,
        child: main
            ? FilledButton(key: Key(key), onPressed: onTap, child: Text(words, textAlign: TextAlign.center))
            : OutlinedButton(key: Key(key), onPressed: onTap, child: Text(words, textAlign: TextAlign.center)),
      );

  Widget _pickers() => Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [
        _button('askodoxOwnPetGallery', _t(_lang, askodoxWordsFor('Pick photos'), 'ఫోటోలు ఎంచుకో', 'फ़ोटो चुनें'),
            _busy ? null : () => unawaited(_photos(camera: false)), main: true),
        _button('askodoxOwnPetCamera', _t(_lang, askodoxWordsFor('Open camera'), 'కెమెరా తెరువు', 'कैमरा खोलें'),
            _busy ? null : () => unawaited(_photos(camera: true))),
      ]);

  @override
  Widget build(BuildContext context) {
    final pet = _pet;
    final player = _player;
    final photo = pet?.photo;
    final words = TextStyle(fontSize: 17, color: AskodoxLook.text, height: 1.35);
    final making = pet == null ? const <AskodoxOwnPetAction>[] : pet.actions.where((a) => a.state == 'making').toList();
    return SingleChildScrollView(
      key: const Key('askodoxOwnPetSheet'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(
          pet?.memory ?? false
              ? _t(_lang, askodoxWordsFor('In loving memory'), 'తీపి గుర్తు', 'प्यारी याद')
              : _t(_lang, askodoxWordsFor('My pet'), 'నా పెట్', 'मेरा पालतू'),
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AskodoxLook.text),
        ),
        const SizedBox(height: 10),
        if (player != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: AspectRatio(
              aspectRatio: player.value.isInitialized ? player.value.aspectRatio : 9 / 16,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: VideoPlayer(player, key: const Key('askodoxOwnPetPlaying')),
              ),
            ),
          )
        else if (photo != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Image.memory(photo, key: const Key('askodoxOwnPetPhoto'), height: 220, fit: BoxFit.contain, gaplessPlayback: true),
          ),
        if (_busy) const Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()),
        if (player != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(alignment: WrapAlignment.center, spacing: 10, children: [
              _button('askodoxOwnPetShare', _t(_lang, askodoxWordsFor('Share'), 'షేర్', 'शेयर'), () => unawaited(_out(true)), main: true),
              _button('askodoxOwnPetSave', _t(_lang, askodoxWordsFor('Save to gallery'), 'గ్యాలరీలో సేవ్', 'गैलरी में सेव'), () => unawaited(_out(false))),
            ]),
          ),
        if (making.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _t(_lang, askodoxFill('{0} Being made... a minute or two. You can close this; it will be here.', [making.first.emoji]),
                  '${making.first.emoji} తయారవుతోంది... ఒకటి రెండు నిమిషాలు. మూసేసినా పర్లేదు, ఇక్కడే ఉంటుంది.',
                  '${making.first.emoji} बन रहा है... एक-दो मिनट। बंद कर सकते हैं, यहीं मिलेगा।'),
              key: const Key('askodoxOwnPetMaking'),
              textAlign: TextAlign.center,
              style: words,
            ),
          ),
        if (_note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_note, key: const Key('askodoxOwnPetNote'), textAlign: TextAlign.center, style: words),
          ),
        if (_recharge)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _button('askodoxOwnPetRecharge', _t(_lang, askodoxWordsFor('Recharge'), 'రీఛార్జ్', 'रीचार्ज'), () {
              final router = GoRouter.of(context);
              Navigator.of(context).pop();
              unawaited(router.push('/me/ai-credits'));
            }, main: true),
          ),
        const SizedBox(height: 12),
        if (pet == null)
          _busy
              ? const SizedBox.shrink()
              : _button('askodoxOwnPetAgain', _t(_lang, askodoxWordsFor('Try again'), 'మళ్ళీ ప్రయత్నించు', 'फिर कोशिश करें'), () {
                  _start();
                  unawaited(_load());
                }, main: true)
        else if (_ask.isNotEmpty) ...[
          Text(_question(), key: const Key('askodoxOwnPetAsk'), textAlign: TextAlign.center, style: words.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          Wrap(alignment: WrapAlignment.center, spacing: 10, children: [
            _button('askodoxOwnPetYes', _ask == 'delete' ? _t(_lang, askodoxWordsFor('Delete it'), 'తీసేయి', 'हटाएँ') : _t(_lang, askodoxWordsFor('Yes'), 'అవును', 'हाँ'),
                () => unawaited(_answer(true)), main: true),
            _button('askodoxOwnPetNo', _ask == 'delete' ? _t(_lang, askodoxWordsFor('Keep it'), 'ఉంచు', 'रहने दें') : _t(_lang, askodoxWordsFor('No'), 'కాదు', 'नहीं'),
                () => unawaited(_answer(false))),
          ]),
        ] else if (photo == null) ...[
          if (pet.canMake) ...[
            Text(
              _t(_lang, askodoxWordsFor('Give 1 to 5 photos of your pet. I will pick the best one.'), 'మీ పెట్ ఫోటోలు 1 నుంచి 5 ఇవ్వండి. అందులో మంచిది నేనే ఎంచుకుంటాను.',
                  'अपने पालतू की 1 से 5 फ़ोटो दीजिए। सबसे अच्छी मैं चुनूँगा।'),
              textAlign: TextAlign.center,
              style: words,
            ),
            const SizedBox(height: 12),
            _pickers(),
          ] else
            Text(askodoxOwnPetWords('NOT_OPEN', _lang), key: const Key('askodoxOwnPetNotOpen'), textAlign: TextAlign.center, style: words),
        ] else ...[
          Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
            for (final action in pet.actions)
              ActionChip(
                key: Key('askodoxOwnPet-${action.id}'),
                backgroundColor: action.id == _playing || action.state == 'ready' ? AskodoxLook.tealTint : AskodoxLook.cardA,
                label: Text('${action.state == 'ready' ? '▶ ' : ''}${action.emoji} ${action.say(_lang)}', style: const TextStyle(fontSize: 16)),
                onPressed: () => unawaited(_tap(action)),
              ),
          ]),
          const SizedBox(height: 10),
          if (making.isEmpty)
            TextButton(
              key: const Key('askodoxOwnPetDelete'),
              onPressed: _busy ? null : () => setState(() => _ask = 'delete'),
              child: Text(_t(_lang, askodoxWordsFor('Change or delete this pet'), 'ఈ పెట్‌ని మార్చు / తీసేయి', 'यह पालतू बदलें / हटाएँ')),
            ),
        ],
        const SizedBox(height: 8),
        Text(
          _t(_lang, askodoxWordsFor('AI makes the video from your photo. Only the photo chosen is kept, until you delete it.'),
              'మీ ఫోటోతో AI వీడియో చేస్తుంది. ఎంచుకున్న ఫోటో ఒక్కటే, మీరు తీసేసే వరకు ఉంటుంది.',
              'आपकी फ़ोटो से AI वीडियो बनाता है। सिर्फ़ चुनी हुई फ़ोटो रहती है, जब तक आप उसे न हटाएँ।'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: AskodoxLook.muted),
        ),
      ]),
    );
  }
}
