import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-12 (voice note with two Claude app screenshots): EVERY chat box in the app looks and works like
/// Claude's -- one rounded bar: `+`, the words, the button in the spot he circled, the mic, and a round light button.
/// Empty box: the round button is Talk (hands-free voice conversation); with words or a photo it is Send.
/// Tap the mic: the bar becomes  X (throw away) · live wave · Stop (the words go into the box to fix) · Send (stop and
/// send at once), and the words being heard show in a separate reading box above it ([AskodoxChatBarReading]).
///
/// Only icons the released app already draws are used (a Shorebird patch cannot add icon glyphs).

/// What sits in the spot right of the words (the one the owner circled).
enum AskodoxBarSlot { eye, camera }

/// "అక్కడ కన్నుబొమ్మ పెట్టండి" = the eye ("కన్ను బొమ్మ"), the same eye the bar on every page already has (owner
/// 2026-12-06 / 12-07: an eye inside the box on every page). A bar with no eye gets the camera there. Change this one
/// line to put the camera first everywhere.
const askodoxChatBarCircled = AskodoxBarSlot.eye;

/// Bars in the live wave.
const askodoxChatBarWaveBars = 24;

/// "తెలుగు · English" names for the bar's buttons (tooltips + screen readers).
String askodoxBarTip(bool te, String telugu, String english) => te ? '$telugu · $english' : english;

/// The one chat bar. Stateless about voice: the screen owns its recorder and says [recording] / [reading]; the bar
/// only draws and calls back. Pages without their own recorder use `AskodoxPageChatBar`.
class AskodoxChatBar extends StatefulWidget {
  const AskodoxChatBar({
    super.key,
    required this.controller,
    required this.onSend,
    required this.te,
    this.focusNode,
    this.hint = '',
    this.keyPrefix = 'askodoxComposer',
    this.fieldKey,
    this.micKey,
    this.sendKey,
    this.barKey,
    this.plusKey,
    this.eyeKey,
    this.alsoKeys = const {},
    this.enabled = true,
    this.leading,
    this.agent,
    this.onPlus,
    this.eyeOn = true,
    this.onEye,
    this.onEyeLong,
    this.onCamera,
    this.onMic,
    this.onMicLongPress,
    this.onTalk,
    this.hasContent = false,
    this.recording = false,
    this.reading = false,
    this.waveTick,
    this.waveLevel,
    this.waveBars = askodoxChatBarWaveBars,
    this.waveKeyPrefix,
    this.onCancel,
    this.onStop,
    this.onSendNow,
    this.minLines = 1,
    this.maxLines = 5,
    this.multiline = true,
    this.onSubmitted,
    this.onChanged,
    this.maxLength,
    this.textStyle,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;

  /// Send what is in the box (the round button when there are words / a photo).
  final VoidCallback onSend;
  final bool te;
  final String hint;

  /// Keys are `<keyPrefix>Field`, `Mic`, `Send`, `Talk`, `Eye`, `Camera`, `Plus`, `RecCancel`, `RecStop`, `RecSend`,
  /// `Wave` unless given below.
  final String keyPrefix;
  final Key? fieldKey;
  final Key? micKey;
  final Key? sendKey;
  final Key? barKey;
  final Key? plusKey;
  final Key? eyeKey;

  /// A second key around a part (older keys tests and the feature registry rely on): part name -> key. Parts:
  /// field, mic, send, talk, eye, camera, plus, recCancel, recStop, recSend.
  final Map<String, Key> alsoKeys;

  final bool enabled;

  /// Replaces the `+` button (Home keeps its attach button with the Camera / Photos / Videos / Files sheet).
  final Widget? leading;
  final VoidCallback? onPlus;

  /// Home only (one setup, owner 2026-12-22): the agent button. With it the words get the whole first line and the
  /// buttons sit in a line under them, like Claude's box.
  final Widget? agent;

  /// The eye in the circled spot: open = it watches the ASKODOX screen and speaks when something goes wrong.
  final bool eyeOn;
  final ValueChanged<bool>? onEye;

  /// Press and hold the eye (owner 2026-12-14): the guide's quick sheet (this page once / this page / all pages).
  final VoidCallback? onEyeLong;

  /// The camera in the circled spot (a bar with no eye, or when [askodoxChatBarCircled] is camera).
  final VoidCallback? onCamera;

  final VoidCallback? onMic;

  /// Hold the mic: Home's three ways to talk (AI talk / face to face / AI link).
  final VoidCallback? onMicLongPress;

  /// The round Talk button (shown while the box is empty). Null = the round button is always Send.
  final VoidCallback? onTalk;

  /// Something to send besides the words (photos waiting): the round button is Send.
  final bool hasContent;

  /// The mic is listening: X · wave · Stop · Send.
  final bool recording;

  /// The recording is being read into words: the bar waits.
  final bool reading;

  /// A new mic sample: only the wave redraws. [waveLevel] gives bar i's height 0..1 (the newest is the right-most).
  final ValueListenable<int>? waveTick;
  final double Function(int i)? waveLevel;
  final int waveBars;

  /// Keys of the wave's bars: `<waveKeyPrefix>-<i>` (default `<keyPrefix>Wave-<i>`).
  final String? waveKeyPrefix;

  final VoidCallback? onCancel;

  /// Stop listening and put the words in the box to fix them.
  final VoidCallback? onStop;

  /// Stop listening and send at once.
  final VoidCallback? onSendNow;

  final int minLines;
  final int maxLines;

  /// True: Enter starts a new line (the round button sends). False: one line, Enter sends.
  final bool multiline;
  final ValueChanged<String>? onSubmitted;

  /// Typed changes (not words put in by the mic).
  final ValueChanged<String>? onChanged;
  final int? maxLength;
  final TextStyle? textStyle;

  @override
  State<AskodoxChatBar> createState() => _AskodoxChatBarState();
}

class _AskodoxChatBarState extends State<AskodoxChatBar> {
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _hasText = widget.controller.text.trim().isNotEmpty;
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(AskodoxChatBar old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
      _hasText = widget.controller.text.trim().isNotEmpty;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final has = widget.controller.text.trim().isNotEmpty;
    if (has != _hasText && mounted) setState(() => _hasText = has);
  }

  Key _key(String part, [Key? given]) => given ?? Key('${widget.keyPrefix}$part');

  Widget _also(String part, Widget child) {
    final extra = widget.alsoKeys[part];
    return extra == null ? child : KeyedSubtree(key: extra, child: child);
  }

  AskodoxBarSlot? get _slot {
    final eye = widget.onEye != null;
    final camera = widget.onCamera != null;
    if (askodoxChatBarCircled == AskodoxBarSlot.eye) return eye ? AskodoxBarSlot.eye : (camera ? AskodoxBarSlot.camera : null);
    return camera ? AskodoxBarSlot.camera : (eye ? AskodoxBarSlot.eye : null);
  }

  // New look (owner 2026-12-27): the bar is the teal counter, its round button is gold. The older look keeps the theme's.
  bool get _fresh => AskodoxLook.fresh;
  Color _ink(ColorScheme cs) => _fresh ? AskodoxLook.dockInk : cs.onSurface;
  Color _faint(ColorScheme cs) => _fresh ? AskodoxLook.dockSoft : cs.onSurfaceVariant;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: _key('Bar', widget.barKey),
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _fresh ? AskodoxLook.dock : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(28),
        border: _fresh ? null : Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: widget.recording ? _recordingRow(cs) : _idleRow(cs),
    );
  }

  /// The round light button (Claude's white circle): the theme's text colour as the fill, the page colour inside.
  ButtonStyle _round(ColorScheme cs, {double size = 48}) => IconButton.styleFrom(
        backgroundColor: _fresh ? AskodoxLook.accent : cs.onSurface,
        foregroundColor: _fresh ? AskodoxLook.onAccent : cs.surface,
        disabledBackgroundColor: _fresh ? AskodoxLook.dockRaised : cs.onSurface.withValues(alpha: 0.3),
        disabledForegroundColor: _fresh ? AskodoxLook.dockSoft : cs.surface,
        fixedSize: Size(size, size),
        minimumSize: Size(size, size),
        padding: EdgeInsets.zero,
      );

  /// The round dark button while recording (X and Stop).
  ButtonStyle _roundDark(ColorScheme cs) => IconButton.styleFrom(
        backgroundColor: _fresh ? AskodoxLook.dockRaised : cs.onSurface.withValues(alpha: 0.10),
        foregroundColor: _ink(cs),
        fixedSize: const Size(48, 48),
        minimumSize: const Size(48, 48),
        padding: EdgeInsets.zero,
      );

  Widget _idleRow(ColorScheme cs) {
    final te = widget.te;
    final on = widget.enabled && !widget.reading;
    final showSend = _hasText || widget.hasContent || widget.onTalk == null;
    final slot = _slot;
    final agent = widget.agent;
    // Home's counter has the one big gold button; a page's bar keeps its height.
    final big = _fresh && agent != null ? 60.0 : 48.0;
    final lead = widget.leading ??
          (widget.onPlus == null
              ? const SizedBox(width: 8)
              : _also(
                  'plus',
                  IconButton(
                    key: _key('Plus', widget.plusKey),
                    tooltip: askodoxBarTip(te, 'ఫోటో / ఫైల్', 'Photo / file'),
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: on ? widget.onPlus : null,
                    icon: Icon(Icons.add_rounded, color: _ink(cs)),
                  )));
    final words = _also(
          'field',
          TextField(
            key: _key('Field', widget.fieldKey),
            controller: widget.controller,
            focusNode: widget.focusNode,
            enabled: widget.enabled,
            keyboardType: widget.multiline ? TextInputType.multiline : TextInputType.text,
            textInputAction: widget.multiline ? TextInputAction.newline : TextInputAction.send,
            onSubmitted: widget.multiline ? null : widget.onSubmitted,
            onChanged: widget.onChanged,
            maxLength: widget.maxLength,
            minLines: widget.multiline ? widget.minLines : 1,
            maxLines: widget.multiline ? widget.maxLines : 1,
            cursorColor: _fresh ? AskodoxLook.accent : cs.primary,
            style: widget.textStyle ??
                TextStyle(color: _ink(cs), fontSize: _fresh && agent != null ? 19 : 16, fontWeight: FontWeight.w500),
            decoration: InputDecoration(
              hintText: widget.hint,
              hintStyle: TextStyle(color: _faint(cs), fontWeight: FontWeight.w400),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              filled: false,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
              counterText: '',
            ),
          ),
        );
    final buttons = <Widget>[
      if (slot == AskodoxBarSlot.eye)
        _also(
          'eye',
          GestureDetector(
            onLongPress: widget.onEyeLong,
            child: IconButton(
            key: _key('Eye', widget.eyeKey),
            tooltip: widget.eyeOn
                ? askodoxBarTip(te, 'కన్ను తెరిచి ఉంది', 'Eye open')
                : askodoxBarTip(te, 'కన్ను మూసి ఉంది', 'Eye closed'),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => widget.onEye!(!widget.eyeOn),
            icon: Icon(widget.eyeOn ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                color: widget.eyeOn ? _ink(cs) : _faint(cs)),
          ),
          ),
        )
      else if (slot == AskodoxBarSlot.camera)
        _also(
          'camera',
          IconButton(
            key: _key('Camera'),
            tooltip: askodoxBarTip(te, 'కెమెరా', 'Camera'),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: on ? widget.onCamera : null,
            icon: Icon(Icons.photo_camera_rounded, color: _ink(cs)),
          ),
        ),
      if (widget.reading)
        SizedBox(
          key: Key('${widget.keyPrefix}Reading-wait'),
          width: 48,
          height: 48,
          child: Center(
              child: SizedBox(
                  width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: _ink(cs)))),
        )
      else if (widget.onMic != null)
        _also('mic', _mic(cs, on)),
      const SizedBox(width: 4),
      if (showSend)
        _also(
          'send',
          IconButton.filled(
            key: _key('Send', widget.sendKey),
            tooltip: askodoxBarTip(te, 'పంపు', 'Send'),
            onPressed: on ? widget.onSend : null,
            style: _round(cs, size: big),
            icon: const Icon(Icons.arrow_upward_rounded),
          ),
        )
      else
        _also(
          'talk',
          IconButton.filled(
            key: _key('Talk'),
            tooltip: askodoxBarTip(te, 'మాట్లాడు', 'Talk'),
            onPressed: on ? widget.onTalk : null,
            style: _round(cs, size: big),
            icon: Icon(Icons.graphic_eq_rounded, size: big > 48 ? 28 : null),
          ),
        ),
    ];
    if (agent == null) {
      return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [lead, Expanded(child: words), ...buttons]);
    }
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: words),
      Row(children: [
        lead,
        if (_fresh) const SizedBox(width: 8),
        // The name shrinks (…) on a small phone; the buttons keep their full 48.
        Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: agent)),
        ...buttons,
      ]),
    ]);
  }

  /// The mic: a tap listens, holding it opens the ways to talk. Not an IconButton -- a tooltip takes the long press
  /// for itself (owner phone 2026-12-02); the name is still read out.
  Widget _mic(ColorScheme cs, bool on) => Semantics(
        button: true,
        label: askodoxBarTip(widget.te, 'మైక్', 'Mic'),
        child: InkResponse(
          key: _key('Mic', widget.micKey),
          radius: 24,
          onTap: on ? widget.onMic : null,
          onLongPress: on ? widget.onMicLongPress : null,
          child: SizedBox(width: 48, height: 48, child: Icon(Icons.mic_rounded, color: _ink(cs))),
        ),
      );

  Widget _recordingRow(ColorScheme cs) {
    final te = widget.te;
    return Row(children: [
      _also(
        'recCancel',
        IconButton.filled(
          key: _key('RecCancel'),
          tooltip: askodoxBarTip(te, 'వద్దు', 'Cancel'),
          onPressed: widget.onCancel,
          style: _roundDark(cs),
          icon: const Icon(Icons.close_rounded),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Semantics(
          label: askodoxWords(te, 'వింటున్నాను', 'Listening'),
          child: SizedBox(
          key: _key('Wave'),
          height: 40,
          child: widget.waveTick == null || widget.waveLevel == null
              ? _wave(cs)
              : ValueListenableBuilder<int>(valueListenable: widget.waveTick!, builder: (_, __, ___) => _wave(cs)),
        ),
        ),
      ),
      const SizedBox(width: 8),
      _also(
        'recStop',
        IconButton.filled(
          key: _key('RecStop'),
          tooltip: askodoxBarTip(te, 'ముగించు', 'Stop'), // ends the recording (owner 2026-12-20: no ఆపు)
          onPressed: widget.onStop,
          style: _roundDark(cs),
          icon: const Icon(Icons.stop_rounded),
        ),
      ),
      const SizedBox(width: 6),
      _also(
        'recSend',
        IconButton.filled(
          key: _key('RecSend'),
          tooltip: askodoxBarTip(te, 'పంపు', 'Send'),
          onPressed: widget.onSendNow,
          style: _round(cs),
          icon: const Icon(Icons.arrow_upward_rounded),
        ),
      ),
    ]);
  }

  Widget _wave(ColorScheme cs) {
    final level = widget.waveLevel;
    final prefix = widget.waveKeyPrefix ?? '${widget.keyPrefix}Wave';
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      for (var i = 0; i < widget.waveBars; i++)
        Expanded(
          child: Center(
            child: AnimatedContainer(
              key: ValueKey('$prefix-$i'),
              duration: const Duration(milliseconds: 150),
              width: 3,
              height: 3 + 27 * (level == null ? 0.0 : level(i).clamp(0.0, 1.0)),
              decoration: BoxDecoration(color: _ink(cs), borderRadius: BorderRadius.circular(2)),
            ),
          ),
        ),
    ]);
  }
}

/// The reading box above the bar while the mic listens: what is being heard, word by word, like Claude.
class AskodoxChatBarReading extends StatelessWidget {
  const AskodoxChatBarReading({
    super.key,
    required this.status,
    this.words = '',
    this.elapsed = '',
    this.wordsKey = const Key('askodoxComposerReadingWords'),
    this.elapsedKey = const Key('askodoxComposerReadingClock'),
    this.statusKey,
    this.hint = '',
  });

  /// "Listening…" / "Reading…".
  final String status;
  final String words;
  final String elapsed;
  final Key wordsKey;
  final Key elapsedKey;
  final Key? statusKey;

  /// A small line when nothing is heard yet (e.g. "Stop = the words go into the box").
  final String hint;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: cs.error, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(status,
                key: statusKey,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5, fontWeight: FontWeight.w700)),
          ),
          if (elapsed.isNotEmpty)
            Text(elapsed,
                key: elapsedKey,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5, fontWeight: FontWeight.w700)),
        ]),
        if (words.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(words,
              key: wordsKey,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: cs.onSurface, fontSize: 16, height: 1.35, fontWeight: FontWeight.w500)),
        ] else if (hint.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(hint, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
        ],
      ]),
    );
  }
}
