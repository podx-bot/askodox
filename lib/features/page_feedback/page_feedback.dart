import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';
import '../../core/providers/backend_providers.dart';
import '../../core/ui/ui_switches.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../guide/eye_bar.dart';
import '../home/presentation/question_mic.dart';
import '../../core/i18n/app_words.dart';
import '../../core/share/small_photo.dart';
import '../../services/media_picker.dart' show askodoxReadWithin, askodoxVideoMost;

/// Page feedback (owner 2026-12-09, design `docs/designs/page-feedback/design_draft.md` section 10): after a page's
/// main job (or 90 s of real use) the bar asks ONCE "ఈ పేజీ మీకు అర్థమైందా?" with the answers that fit THIS question
/// (owner 2026-12-28, his phone: "that is a question, not something to approve"): అవును / అర్థం కాలేదు / ఇక చూపించకు.
/// అర్థం కాలేదు = the page is explained at once in plain words ([askodoxExplainPage]); from there the person can still say
/// what is unclear: advice by voice (sent as words, the audio is never kept), photo or a short video.
/// ఇక చూపించకు = the question never comes back, on ANY page of any phone of this person.
///
/// Where it asks: only where the eye bar shows (never Home, sign-in, OTP, payment) and never on live camera / face
/// screens ([askodoxBrandHiddenOn], the same ONE list as the top-bar logo). Once per page, written, never spoken by itself;
/// at most one card an app session and 10 minutes after another card.
class AskodoxPageFeedback extends ChangeNotifier {
  AskodoxPageFeedback._();
  static final AskodoxPageFeedback instance = AskodoxPageFeedback._();

  /// A page finished its main job (bill made, order sent, setting saved). Pages never ask themselves: the step kit's ✓
  /// calls this, so every 3-step page asks without page code.
  void jobDone() => notifyListeners();

  /// "అర్థం కాలేదు" under an explaining card (`AskodoxTeach`): the layer above the pages explains the page in front.
  final explainAsked = _AskodoxPing();
  void explain() => explainAsked.ping();
}

class _AskodoxPing extends ChangeNotifier {
  void ping() => notifyListeners();
}

/// Real use on one page before the card asks, when the page has no "job done" moment.
const askodoxPageFeedbackAfter = Duration(seconds: 90);

/// "ఇక చూపించకు": kept beside the asked pages under this name (no such page exists), and on the phone for when there is no net.
const askodoxPageFeedbackEverywhere = '/every-page';
const askodoxPageFeedbackOffKey = 'askodox.pagequestion.off.v1';

Future<bool> askodoxPageFeedbackIsOff() async {
  try {
    return (await SharedPreferences.getInstance()).getBool(askodoxPageFeedbackOffKey) ?? false;
  } catch (_) {
    return false;
  }
}

Future<void> askodoxPageFeedbackTurnOff() async {
  try {
    await (await SharedPreferences.getInstance()).setBool(askodoxPageFeedbackOffKey, true);
  } catch (_) {}
}

/// The gap after any other card or eye line.
const askodoxPageFeedbackGap = Duration(minutes: 10);

/// How long the question card waits above the bar.
const askodoxPageFeedbackStays = Duration(seconds: 40);

bool askodoxPageFeedbackAllowed({
  required String pattern,
  required String path,
  required Set<String> asked,
  required bool askedThisRun,
  required DateTime now,
  DateTime? lastCardAt,
  bool busy = false,
}) =>
    askodoxPageFeedbackOn &&
    askodoxEyeBarShownOn(pattern, path) &&
    !askodoxBrandHiddenOn(path) &&
    !asked.contains(pattern) &&
    !asked.contains(askodoxPageFeedbackEverywhere) &&
    !askedThisRun &&
    !busy &&
    (lastCardAt == null || now.difference(lastCardAt) >= askodoxPageFeedbackGap);

/// The lines, written in Telugu and English; other screen languages get them put into that language on the server.
String askodoxPageFeedbackQuestion(bool te) => askodoxWords(te, 'ఈ పేజీ మీకు అర్థమైందా?', 'Did you understand this page?');
String askodoxPageFeedbackThanks(bool te) => askodoxWords(te, 'ధన్యవాదాలు! మీ మాట మాకు చాలా సహాయం.', 'Thank you! That helps us a lot.');
String askodoxPageFeedbackGone(bool te) => askodoxWords(te, 'సరే, ఇక అడగను.', 'All right, I will not ask again.');
String askodoxPageFeedbackConsent(bool te) => askodoxWords(te, 'మీ సలహా ASKODOX మెరుగుపరచడానికే. ఫోటో / వీడియో 90 రోజుల్లో తీసేస్తాం.', 'Your advice is used only to improve ASKODOX. Photos / videos are removed after 90 days.');

/// Calls to `/api/me/page-feedback*` with the signed-in person's token.
class AskodoxPageFeedbackApi {
  const AskodoxPageFeedbackApi(this.api);
  final ApiClient api;

  Future<Set<String>> asked() async {
    final r = await api.get<Map<String, Object?>>('/api/me/page-feedback/seen');
    if (r is! ApiSuccess<Map<String, Object?>>) return const {};
    return {for (final p in (r.data['pages'] as List? ?? const [])) '$p'};
  }

  Future<void> markAsked(String page, {bool never = false}) =>
      api.post<Map<String, Object?>>('/api/me/page-feedback/seen', body: {'page': page, 'never': never});

  Future<int?> send(String page, {bool? understood, String text = '', String lang = '', String kind = 'page'}) async {
    final r = await api.post<Map<String, Object?>>('/api/me/page-feedback',
        body: {'page': page, 'understood': understood, 'text': text, 'lang': lang, 'consent': true, 'kind': kind});
    if (r is! ApiSuccess<Map<String, Object?>>) return null;
    final id = r.data['id'];
    return id is int ? id : int.tryParse('$id');
  }

  Future<bool> media(int id, List<int> bytes, String fileName) async =>
      await api.upload('/api/me/page-feedback/$id/media', bytes: bytes, fileName: fileName) is ApiSuccess;
}

final askodoxPageFeedbackApiProvider =
    Provider<AskodoxPageFeedbackApi>((ref) => AskodoxPageFeedbackApi(ref.watch(askodoxSignedApiProvider)));

/// The advice sheet (from the page's explanation, "ఇంకా అర్థం కాలేదు"): say it (mic -> words), type it, add a photo or a short video, send.
class AskodoxPageAdviceSheet extends ConsumerStatefulWidget {
  const AskodoxPageAdviceSheet({super.key, required this.page, required this.lang, this.feedbackId});
  final String page;
  final String lang;

  /// The row of the "అర్థం కాలేదు" tap; the words go as a second row when it is missing.
  final int? feedbackId;

  @override
  ConsumerState<AskodoxPageAdviceSheet> createState() => _AskodoxPageAdviceSheetState();
}

class _AskodoxPageAdviceSheetState extends ConsumerState<AskodoxPageAdviceSheet> {
  final _box = TextEditingController();
  final _media = <(String, List<int>)>[];
  bool _sending = false;
  String _note = '';

  bool get _te => widget.lang == 'te';

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  Future<void> _pick(bool video, ImageSource source) async {
    if (_media.length >= 3) return;
    final picker = ImagePicker();
    final file = video
        ? await picker.pickVideo(source: source, maxDuration: const Duration(seconds: 30))
        : await picker.pickImage(source: source, maxWidth: 1080, maxHeight: 2400, imageQuality: 70);
    if (file == null || !mounted) return;
    final bytes = await askodoxReadWithin(file.path, file.length, file.readAsBytes, video ? 8 << 20 : askodoxVideoMost,
        (big) => mounted ? setState(() => _note = big.words(_te)) : null, video: video);
    if (!mounted || bytes == null) return;
    // A photo is never refused: it goes as small as the server wants it.
    final light = video ? bytes : await askodoxLightPhoto(bytes, over: 700 * 1024, side: 1600, most: 700 * 1024);
    if (!mounted) return;
    setState(() {
      _note = '';
      _media.add((file.name.isEmpty ? (video ? 'advice.mp4' : 'advice.jpg') : file.name, light));
    });
  }

  Future<void> _send() async {
    final words = _box.text.trim();
    if (words.isEmpty && _media.isEmpty) {
      setState(() => _note = askodoxWords(_te, 'మాట చెప్పండి, రాయండి లేదా ఫోటో పెట్టండి.', 'Say it, type it or add a photo.'));
      return;
    }
    setState(() => _sending = true);
    final api = ref.read(askodoxPageFeedbackApiProvider);
    var id = widget.feedbackId;
    if (words.isNotEmpty || id == null) {
      id = await api.send(widget.page, text: words.isEmpty ? '📎' : words, lang: widget.lang) ?? id;
    }
    var ok = id != null;
    for (final (name, bytes) in _media) {
      if (id == null) break;
      ok = await api.media(id, bytes, name) && ok;
    }
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _sending = false;
        _note = askodoxWords(_te, 'పంపలేకపోయాం. మళ్ళీ ప్రయత్నించండి.', 'Could not send. Try again.');
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(key: const Key('askodoxPageAdvice'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxWords(te, 'మీ సలహా చెప్పండి', 'Tell us your advice'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
          const SizedBox(height: 4),
          Text(askodoxWords(te, 'ఏం అర్థం కాలేదు? ఎలా ఉంటే బాగుంటుంది? మాట్లాడండి, రాయండి, ఫోటో / వీడియో పెట్టండి.', 'What was unclear? How would it be better? Speak, type, or add a photo / video.'),
              style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: TextField(
                key: const Key('askodoxPageAdviceBox'),
                controller: _box,
                minLines: 1,
                maxLines: 4,
                maxLength: 1000,
                decoration: InputDecoration(hintText: askodoxWords(te, 'ఇక్కడ రాయండి లేదా మైక్ నొక్కండి', 'Type here or tap the mic')),
              ),
            ),
            AskodoxQuestionMic(
                lang: widget.lang,
                followCentre: false,
                always: true,
                onText: (t) => setState(() => _box.text = _box.text.isEmpty ? t : '${_box.text} $t')),
          ]),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
                key: const Key('askodoxPageAdvicePhoto'),
                onPressed: _sending ? null : () => _pick(false, ImageSource.camera),
                icon: const Icon(Icons.photo_camera_rounded, size: 18),
                label: Text(askodoxWords(te, 'ఫోటో', 'Photo'))),
            OutlinedButton.icon(
                key: const Key('askodoxPageAdviceGallery'),
                onPressed: _sending ? null : () => _pick(false, ImageSource.gallery),
                icon: const Icon(Icons.photo_library_rounded, size: 18),
                label: Text(askodoxWords(te, 'గ్యాలరీ', 'Gallery'))),
            OutlinedButton.icon(
                key: const Key('askodoxPageAdviceVideo'),
                onPressed: _sending ? null : () => _pick(true, ImageSource.camera),
                icon: const Icon(Icons.videocam_rounded, size: 18),
                label: Text(askodoxWords(te, 'చిన్న వీడియో', 'Short video'))),
          ]),
          if (_media.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(te ? '${_media.length} జత చేశారు' : askodoxFill('{0} added', [_media.length]),
                  key: const Key('askodoxPageAdviceCount'), style: TextStyle(color: AskodoxLook.accentText)),
            ),
          if (_note.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_note, key: const Key('askodoxPageAdviceNote'), style: TextStyle(color: AskodoxLook.warnText))),
          const SizedBox(height: 8),
          Text(askodoxPageFeedbackConsent(te), style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
          const SizedBox(height: 10),
          FilledButton.icon(
            key: const Key('askodoxPageAdviceSend'),
            onPressed: _sending ? null : _send,
            icon: _sending
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.send_rounded, size: 18),
            label: Text(askodoxWords(te, 'పంపు', 'Send')),
          ),
        ]),
      ),
    );
  }
}

/// The question's three answers. The registry keys stay with their jobs: 'askodoxPageFeedbackNo' (not understood: explain,
/// then advice) and 'askodoxPageFeedbackStop' (never again, everywhere).
List<AskodoxEyeButton> askodoxPageFeedbackButtons(bool te,
        {required VoidCallback onYes, required VoidCallback onNotClear, required VoidCallback onNever}) =>
    [
      AskodoxEyeButton('askodoxPageFeedbackYes', askodoxWords(te, 'అవును', 'Yes'), onYes, icon: Icons.check_rounded, main: true),
      AskodoxEyeButton('askodoxPageFeedbackNo', askodoxWords(te, 'అర్థం కాలేదు', 'Not clear'), onNotClear,
          icon: Icons.help_outline_rounded),
      AskodoxEyeButton('askodoxPageFeedbackStop', askodoxWords(te, 'ఇక చూపించకు', 'Do not show again'), onNever,
          icon: Icons.close_rounded),
    ];
