// Owner 2026-12-11 ("అవును, మొత్తం 60 మార్చండి"): the AI decides every action in the chat. A word in the person's
// message may never START a card, an order, a search or a page by itself while the AI can answer; word rules run
// only when the AI gave nothing (rule .claude/rules/ai-decides-actions.md, design docs/designs/ai-decides-actions).
//
// This file reads the home chat's source and fails when a new word rule is put back in front of the AI.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _home = 'lib/features/home/presentation/askodox_primary_home_screen.dart';

/// The only things `_sendTurn` may call before the AI is asked, each with its reason (design §4.1 A).
const _beforeTheAi = <String, String>{
  // A-list: the shop free core stays before the AI and free (rule shop-free-core.md).
  'askodoxLooksLikeNumberBill': 'a bill by item numbers ("బిల్ 1 2") = shop free core; the server answers "no card"',
  'askodoxMayBeBill': 'a bill whose every word is an item of the person\'s own shop = shop free core; any doubt = the AI',
  'askodoxSkillCardLine': 'the line above that bill card',
  'askodoxLooksLikeCalc': 'a spoken sum / bill = shop free core; ordinary talk gets no card',
  'askodoxAsksBack': 'reads ASKODOX\'s OWN last words (a question?); only stops a word rule',
  'askodoxLooksLikeBusinessTalk': 'the seller side only (askodoxSellerMode) = shop free core',
  'askodoxLooksLikeFare': 'ONLY the answer to the fare card\'s own question (_farePending, pending: true)',
  'askodoxBareConfirmAnswer': 'a bare yes / no / stop answers the confirm row ASKODOX itself showed',
  // Inputs the AI reads (they change no action by themselves).
  'askodoxWantsCustomerCare': 'adds app-care facts for the AI to read',
  'askodoxAppCareGuidance': 'the app-care facts the AI reads',
  'askodoxAiMessage': 'joins the facts to the words and keeps the size the server takes; decides nothing',
  'askodoxLooksLikeIssue': 'counts problem turns (customer care input; the offer comes only when the AI is silent)',
  'askodoxAssessSupport': 'customer care input; the offer comes only when the AI is silent',
  'askodoxAsksOwnMoney': 'adds the phone\'s own money facts for the AI to read',
  'askodoxMoneyFactsGuidance': 'the money facts the AI reads',
  'askodoxResolveClarification': 'the answer to ASKODOX\'s own either-or question',
  // Attachments: the photo / video AI decides (its image_request / the video study).
  'askodoxAsksAboutVideo': 'a question about the video the person sent: answered from its study',
  'askodoxAttachmentWantsAction': 'attachment notice (what the files are), no action',
  'askodoxAttachmentRequest': 'attachment notice (what the files are), no action',
  'askodoxAttachmentGuidance': 'attachment facts for the AI',
  'askodoxAnalysisWantsImage': 'the PHOTO AI\'s own image_request (EDIT / CREATE), never the person\'s words',
};

/// Private helpers `_sendTurn` may call before the AI (each answers something ASKODOX itself asked, or is plumbing).
const _helpersBeforeTheAi = <String>{
  '_answerOpenConfirm', // the open confirm row (yes / no / stop)
  '_openCardHears', // the open card's own button words said aloud (yes / its middle answer / no)
  '_cardFare', // the fare card's own question (A2)
  '_cardBusiness', // seller side free core
  '_shopIsTalked', // the server's own mark: this person's shop is talked about, so no bill card before the AI (2026-12-25)
  '_clearBill', '_addCardTurns', // the bill card for a fully clear bill (seller side free core, owner 2026-12-23)
  '_reviewDraft', // the price ASKODOX asked for a photo draft (A2)
  '_catalogueAnswer', // the yes / no to ASKODOX's own catalogue offer (A2)
  '_answerFromVideo', '_imageStudioTurn', '_offlineTurn', // video study / photo AI / no net (held questions)
  '_followPlace', '_talkIsIn', // which place the talk is in: the shop's own bill card just opened (free core), the name on top says that shop; they start nothing (2027-01-02)
  '_workShop', // which shop is in view, told to the AI as a fact with their words; reads nothing they said (2026-12-28)
  '_finishCardTurn', '_speakReply', '_saveSnapshot', '_scrollBottom', '_stopSpeaking', '_liveReset',
  '_attachmentNotice', '_send', '_sendTurn',
};

/// Word rules that may run only when the AI gave nothing (or inside a card the AI chose).
const _wordRules = <String>[
  'askodoxLooksLike', 'askodoxToolIntent', 'askodoxConfirmsAction', 'askodoxFollowUpIntent', 'askodoxIsSignOff',
  'askodoxChatAgentOf', 'askodoxRouteMessage', 'askodoxWantsToList', 'askodoxWantsHumanAction',
  'askodoxIsResultsQuestion', 'askodoxGuideFor', 'askodoxWantsSellerCatalogue', 'askodoxAsksDeliveryCapability',
  'askodoxNeedsSeller', 'askodoxWantsResultsNow', 'askodoxWantsSingleResult', 'askodoxSplitNeeds',
];

void main() {
  final lines = File(_home).readAsStringSync().split('\n');
  final start = lines.indexWhere((l) => l.contains('Future<void> _sendTurn('));
  final aiCall = lines.indexWhere((l) => l.contains('decideStreaming('), start);
  final silentStart = lines.indexWhere((l) => l.contains('// D: no AI answer'), aiCall);
  final silentEnd = lines.indexWhere((l) => l.contains('// The brain owns readiness this turn'), silentStart);

  test('the markers this guard reads are still in the chat source', () {
    expect(start, greaterThan(0));
    expect(aiCall, greaterThan(start));
    expect(silentStart, greaterThan(aiCall), reason: 'the AI-silent branch (D) is marked "// D: no AI answer"');
    expect(silentEnd, greaterThan(silentStart));
  });

  test('before the AI, _sendTurn calls only the A-list (each with its reason)', () {
    final called = <String>{};
    for (var i = start; i <= aiCall; i++) {
      final line = lines[i].trimLeft();
      if (line.startsWith('//') || line.startsWith('///')) continue;
      for (final m in RegExp(r'\b(askodox[A-Z]\w*|_[a-z]\w*)\(').allMatches(line)) {
        called.add(m.group(1)!);
      }
    }
    final askodox = called.where((c) => c.startsWith('askodox')).toSet();
    final helpers = called.where((c) => c.startsWith('_')).toSet();
    expect(askodox.difference(_beforeTheAi.keys.toSet()), isEmpty,
        reason: 'a new word rule before the AI: move it behind the AI decision (C) or the AI-silent path (D)');
    expect(helpers.difference(_helpersBeforeTheAi), isEmpty,
        reason: 'a new helper before the AI must answer something ASKODOX itself asked');
  });

  test('the fare and business-talk checks before the AI stay narrowed to their own cases', () {
    final before = lines.sublist(start, aiCall + 1).join('\n');
    for (final m in RegExp(r'askodoxLooksLikeFare\(([^)]*)\)').allMatches(before)) {
      expect(m.group(1), contains('pending: true'), reason: 'only the fare card\'s own question');
    }
    for (final m in RegExp(r'[^\n]*askodoxLooksLikeBusinessTalk\(').allMatches(before)) {
      expect(m.group(0), contains('askodoxSellerMode'), reason: 'the seller side only');
    }
  });

  test('word rules run only when the AI is silent, inside a card the AI chose, or behind !aiUsable', () {
    final decl = RegExp(r'^  (?!//)(?:static )?(?:Future<[^=]*?>|[A-Za-z_][\w<>?, ()]*?)\s+(_?[a-zA-Z]\w*)\s*\(');
    String? enclosing(int i) {
      for (var j = i; j >= 0; j--) {
        final m = decl.firstMatch(lines[j]);
        if (m != null && !lines[j].trimLeft().startsWith('return')) return m.group(1);
      }
      return null;
    }

    final wrong = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trimLeft().startsWith('//')) continue;
      for (final rule in _wordRules) {
        for (final m in RegExp('\\b($rule\\w*)\\(').allMatches(line)) {
          final name = m.group(1)!;
          final fn = enclosing(i);
          if (fn == '_wordTurnWhenAiSilent' || fn == '_aiCardTurn' || (fn?.startsWith('_card') ?? false)) continue;
          if (fn == '_sendTurn') {
            if (i <= aiCall && _beforeTheAi.containsKey(name)) continue; // the A-list, checked above
            if (i > silentStart && i < silentEnd) continue; // D: the AI gave nothing
            // C5: still used only when the AI is silent (the statement says so itself). `brainGates ?`: the AI
            // already chose the search but gave no readiness -- "show me" then settles only "now or one more
            // question", it never starts a search (owner 2026-12-07, show_now_guard_test.dart).
            final statement = lines.sublist((i - 6).clamp(0, lines.length), i + 1).join(' ');
            if (RegExp(r'!aiUsable|aiUsable\s*\?|brainGates\s*\?').hasMatch(statement)) continue;
          }
          wrong.add('line ${i + 1}: $name in ${fn ?? '?'}');
        }
      }
    }
    expect(wrong, isEmpty, reason: 'a word rule that acts while the AI can answer (owner 2026-12-11)');
  });
}
