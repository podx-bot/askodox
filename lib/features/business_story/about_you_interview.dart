import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import '../profile/data/user_profile_repository.dart' show askodoxUserProfileProvider;
import '../signup_interview/interview_logic.dart' show askodoxSignupInterviewOn;
import 'business_story.dart';
import '../../core/i18n/app_words.dart';

/// Canvas "Interview" (owner 2026-11-29): a first-run "about you" card. ONE chip above the chat ("Tell me about you")
/// opens it: name -> what all you do (typed, spoken or tapped) -> "what I understood: N kinds of work" -> "Save these?".
/// Saving puts the name on the person's profile (signed in, only when changed) and the kinds into the business story
/// picks (phone only), which already choose the problem -> solution cards. Nothing is saved before "Save". The chip
/// goes once the person has kinds picked or said "not now".

/// ON in the real app (main.dart). Widget tests keep it OFF.
bool askodoxAboutYouChip = false;

const askodoxAboutYouPrefsKey = 'askodox.aboutyou.v1';

/// The person's own words -> the kinds of work they named (form filler: one yes / no box per kind; a kind not named
/// stays off -- never guessed).
List<Map<String, Object?>> askodoxAboutYouFields() => [
      for (final (id, en, _) in askodoxStoryKinds)
        {'key': id, 'label': 'Does the person do this work: $en?', 'kind': 'choice', 'options': const ['yes']},
    ];

List<String> askodoxAboutYouKindsFrom(Map<String, Object?> values) => [
      for (final (id, _, _) in askodoxStoryKinds)
        if ('${values[id] ?? ''}'.toLowerCase() == 'yes') id,
    ];

final askodoxAboutYouDoneProvider = FutureProvider<bool>((ref) async {
  try {
    return (await SharedPreferences.getInstance()).getBool(askodoxAboutYouPrefsKey) ?? false;
  } catch (_) {
    return false;
  }
});

Future<void> _markDone(WidgetRef ref) async {
  try {
    await (await SharedPreferences.getInstance()).setBool(askodoxAboutYouPrefsKey, true);
  } catch (_) {}
  ref.invalidate(askodoxAboutYouDoneProvider);
}

/// The chip above the chat (first run only).
class AskodoxAboutYouChipStrip extends ConsumerWidget {
  const AskodoxAboutYouChipStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!askodoxAboutYouChip) return const SizedBox.shrink();
    if (ref.watch(askodoxStoryProvider).picks.isNotEmpty) return const SizedBox.shrink();
    if (ref.watch(askodoxAboutYouDoneProvider).valueOrNull ?? true) return const SizedBox.shrink();
    final te = Localizations.localeOf(context).languageCode == 'te';
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: ActionChip(
          key: const Key('askodoxAboutYouChip'),
          avatar: Icon(Icons.waving_hand_rounded, size: 18, color: AskodoxLook.accentText),
          label: Text(askodoxWords(te, 'మీ గురించి చెప్పండి', 'Tell me about you')),
          onPressed: () => askodoxSignupInterviewOn ? context.push('/me/interview') : askodoxOpenAboutYou(context),
        ),
      ),
    );
  }
}

Future<void> askodoxOpenAboutYou(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AskodoxLook.bg,
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: const SafeArea(child: AskodoxAboutYouCard()),
      ),
    );

class AskodoxAboutYouCard extends ConsumerStatefulWidget {
  const AskodoxAboutYouCard({super.key});

  @override
  ConsumerState<AskodoxAboutYouCard> createState() => _AboutYouState();
}

class _AboutYouState extends ConsumerState<AskodoxAboutYouCard> {
  final _name = TextEditingController();
  final _work = TextEditingController();
  int _step = 0; // 0 name, 1 work, 2 what I understood
  Set<String> _kinds = {};
  bool _busy = false;
  String? _note;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  @override
  void initState() {
    super.initState();
    final name = ref.read(askodoxUserProfileProvider).valueOrNull?.name ?? '';
    _name.text = name.trim();
    _kinds = {...ref.read(askodoxStoryProvider).picks};
  }

  @override
  void dispose() {
    _name.dispose();
    _work.dispose();
    super.dispose();
  }

  Future<void> _understand() async {
    final words = _work.text.trim();
    if (words.isEmpty) {
      setState(() => _step = 2);
      return;
    }
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).formFill(askodoxAboutYouFields(), words, locale: _te ? 'te' : 'en');
      final found = askodoxAboutYouKindsFrom(askodoxPosMap(out['values']));
      if (!mounted) return;
      setState(() {
        _kinds = {..._kinds, ...found};
        _step = 2;
        if (found.isEmpty) {
          _note = askodoxWords(_te, 'మాటల్లోంచి రకం తెలియలేదు. కింద నొక్కి ఎంచుకోండి.', 'I could not tell the kind from the words. Tap below.');
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _step = 2;
          _note = askodoxWords(_te, 'ఇప్పుడు అర్థం చేసుకోలేకపోయాను. కింద నొక్కి ఎంచుకోండి.', 'Could not read it now. Tap the kinds below.');
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final name = _name.text.trim();
    final had = ref.read(askodoxUserProfileProvider).valueOrNull;
    if (name.isNotEmpty && had != null && (had.name ?? '').trim() != name) {
      try {
        await ref.read(askodoxUserProfileProvider.notifier).save({'name': name});
      } catch (_) {
        // The kinds are still kept on the phone; the name can be fixed in the profile.
      }
    }
    final story = ref.read(askodoxStoryProvider.notifier);
    await story.setPicks([for (final (id, _, _) in askodoxStoryKinds) if (_kinds.contains(id)) id]);
    if (!mounted) return;
    await _markDone(ref);
    if (!mounted) return;
    setState(() => _busy = false);
    await Navigator.of(context).maybePop();
  }

  Future<void> _notNow() async {
    await _markDone(ref);
    if (mounted) Navigator.of(context).maybePop();
  }

  ButtonStyle get _main => FilledButton.styleFrom(
      backgroundColor: AskodoxLook.accent,
      foregroundColor: AskodoxLook.onAccent,
      minimumSize: const Size.fromHeight(56),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16));

  ButtonStyle get _second => OutlinedButton.styleFrom(
      foregroundColor: AskodoxLook.text,
      backgroundColor: AskodoxLook.sheet,
      minimumSize: const Size.fromHeight(56),
      side: BorderSide(color: AskodoxLook.line, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16));

  Widget _bubble(String text) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: AskodoxLook.sheet,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AskodoxLook.line, width: 1.5)),
        child: Text(text, style: TextStyle(fontSize: 16, height: 1.4, color: AskodoxLook.text)),
      );

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final name = _name.text.trim();
    final children = <Widget>[
      _bubble(askodoxWords(te, 'నమస్తే! నేను ASKODOX. మీ గురించి తెలుసుకుంటే మీ పని నేనే సులువు చేస్తాను. మీ పేరు?', 'Namaste! I am ASKODOX. If I know about you, I can make your work easier. Your name?')),
      const SizedBox(height: 10),
      TextField(
        key: const Key('askodoxAboutYouName'),
        controller: _name,
        textCapitalization: TextCapitalization.words,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు', 'Name')),
      ),
    ];
    if (_step >= 1) {
      children.addAll([
        const SizedBox(height: 12),
        _bubble(te
            ? 'సరే${name.isEmpty ? '' : ' $name'}. మీరు ఏమేం చేస్తారు? అన్నీ చెప్పండి.'
            : askodoxFill('OK{0}. What work do you do? Tell me everything.', [name.isEmpty ? '' : ' $name'])),
        const SizedBox(height: 10),
        TextField(
          key: const Key('askodoxAboutYouWork'),
          controller: _work,
          minLines: 1,
          maxLines: 3,
          maxLength: 400,
          decoration: InputDecoration(
              counterText: '', hintText: askodoxWords(te, 'ఉదా: చికెన్ షాప్, బిర్యానీ పాయింట్', 'e.g. chicken shop, biryani point')),
        ),
      ]);
    }
    if (_step == 2) {
      final picked = [for (final k in askodoxStoryKinds) if (_kinds.contains(k.$1)) k];
      children.addAll([
        const SizedBox(height: 12),
        Container(
          key: const Key('askodoxAboutYouSummary'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: AskodoxLook.sheet,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AskodoxLook.line, width: 1.5)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(askodoxWords(te, 'నేను అర్థం చేసుకున్నది', 'What I understood'),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
            const SizedBox(height: 4),
            Text(
                picked.isEmpty
                    ? (askodoxWords(te, 'ఇంకా ఏ రకమూ లేదు', 'No kind yet'))
                    : (te ? '${picked.length} రకాల పని' : askodoxFill(picked.length == 1 ? '{0} kind of work' : '{0} kinds of work', [picked.length])),
                key: const Key('askodoxAboutYouCount'),
                style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
            if (_note != null) ...[
              const SizedBox(height: 6),
              Text(_note!, key: const Key('askodoxAboutYouNote'), style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
            ],
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (id, en, tel) in askodoxStoryKinds)
                FilterChip(
                  key: ValueKey('askodoxAboutYouKind-$id'),
                  label: Text(te ? tel : askodoxInWords(en)),
                  selected: _kinds.contains(id),
                  onSelected: (on) => setState(() {
                    if (on) {
                      _kinds.add(id);
                    } else {
                      _kinds.remove(id);
                    }
                  }),
                ),
            ]),
            const SizedBox(height: 10),
            Text(
                askodoxWords(te, 'ఈ పేరు, పనులు సేవ్ చేయనా? మీ పనికి సరిపడే సహాయాలు ముందు చూపిస్తాను.', 'Save the name and these kinds? Help that fits your work comes first.'),
                style: TextStyle(fontSize: 14, color: AskodoxLook.text)),
          ]),
        ),
      ]);
    }
    final (String label, VoidCallback onPressed, String key) = switch (_step) {
      0 => (askodoxWords(te, 'తర్వాత', 'Next'), () => setState(() => _step = 1), 'askodoxAboutYouNext'),
      1 => (askodoxWords(te, 'అర్థం చేసుకో', 'Understand'), () => unawaited(_understand()), 'askodoxAboutYouUnderstand'),
      _ => (askodoxWords(te, 'సేవ్ చేయి', 'Save'), () => unawaited(_save()), 'askodoxAboutYouSave'),
    };
    return Column(key: const Key('askodoxAboutYou'), mainAxisSize: MainAxisSize.min, children: [
      Flexible(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          children: children,
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Row(children: [
          Expanded(
            flex: 3,
            child: FilledButton(
              key: Key(key),
              style: _main,
              onPressed: _busy ? null : onPressed,
              child: _busy
                  ? const SizedBox(
                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: AskodoxLook.onAccent))
                  : Text(label),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: OutlinedButton(
              key: Key(_step == 2 ? 'askodoxAboutYouChange' : 'askodoxAboutYouNotNow'),
              style: _second,
              onPressed: _busy ? null : (_step == 2 ? () => setState(() => _step = 1) : () => unawaited(_notNow())),
              child: Text(_step == 2 ? (askodoxWords(te, 'మార్చు', 'Change')) : (askodoxWords(te, 'ఇప్పుడు కాదు', 'Not now'))),
            ),
          ),
        ]),
      ),
    ]);
  }
}
