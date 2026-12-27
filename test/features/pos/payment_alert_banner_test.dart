import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/presentation/payment_alert_banner.dart';

void main() {
  Map<String, Object?> st({bool declared = true, bool allowed = true, bool shop = false, bool? tts}) =>
      {'listenerDeclared': declared, 'listenerAllowed': allowed, 'enabled': shop, if (tts != null) 'ttsReady': tts};

  test('not a phone / old native side: no warning', () {
    expect(askodoxAlertHealthOf({'unavailable': true}, mineEnabled: false, mineApps: 0), AskodoxAlertHealth.unknown);
  });
  test('never turned on is "off"', () {
    expect(askodoxAlertHealthOf(st(), mineEnabled: false, mineApps: 5), AskodoxAlertHealth.off);
  });
  test('shop-only phone counts as on', () {
    expect(askodoxAlertHealthOf(st(shop: true), mineEnabled: false, mineApps: 0), AskodoxAlertHealth.ok);
  });
  test('each missing part is named', () {
    expect(askodoxAlertHealthOf(st(declared: false), mineEnabled: true, mineApps: 3), AskodoxAlertHealth.noListener);
    expect(askodoxAlertHealthOf(st(allowed: false), mineEnabled: true, mineApps: 3), AskodoxAlertHealth.needsAccess);
    expect(askodoxAlertHealthOf(st(), mineEnabled: true, mineApps: 0), AskodoxAlertHealth.noApps);
    expect(askodoxAlertHealthOf(st(tts: false), mineEnabled: true, mineApps: 3), AskodoxAlertHealth.noVoice);
    expect(askodoxAlertHealthOf(st(), mineEnabled: true, mineApps: 3), AskodoxAlertHealth.ok);
  });
  test('owner 2026-12-27: a phone that joined its shop by itself is never told its sound is off', () {
    expect(askodoxHearOnlyHealth(AskodoxAlertHealth.off, hearOnly: false, joined: true, mineEnabled: false), AskodoxAlertHealth.ok);
    expect(askodoxHearOnlyHealth(AskodoxAlertHealth.needsAccess, hearOnly: false, joined: true, mineEnabled: false), AskodoxAlertHealth.ok);
    // its own payments too, or a phone without a voice: that is worth saying
    expect(askodoxHearOnlyHealth(AskodoxAlertHealth.needsAccess, hearOnly: false, joined: true, mineEnabled: true), AskodoxAlertHealth.needsAccess);
    expect(askodoxHearOnlyHealth(AskodoxAlertHealth.noVoice, hearOnly: false, joined: true, mineEnabled: false), AskodoxAlertHealth.noVoice);
    expect(askodoxHearOnlyHealth(AskodoxAlertHealth.off, hearOnly: true, mineEnabled: false), AskodoxAlertHealth.off);
  });
  test('the server hears "ok" from a staff phone that speaks, "off" from one that is off', () {
    AskodoxAlertHealth tell(Map<String, Object?> s, {bool joined = true, bool mine = false}) =>
        askodoxAlertHealthToTell(askodoxAlertHealthOf(s, mineEnabled: mine, mineApps: 0), s, joined: joined, mineEnabled: mine);
    expect(tell(st()), AskodoxAlertHealth.ok);
    expect(tell(st(tts: false)), AskodoxAlertHealth.noVoice);
    expect(tell({...st(), 'soundOn': false}), AskodoxAlertHealth.off);
    expect(tell(st(), joined: false), AskodoxAlertHealth.off);
  });
  test('a broken setup comes back sooner than the first nudge', () {
    expect(askodoxAlertSnooze(AskodoxAlertHealth.off) > askodoxAlertSnooze(AskodoxAlertHealth.needsAccess), isTrue);
    expect(askodoxAlertHealthText(AskodoxAlertHealth.needsAccess, true).isNotEmpty, isTrue);
  });
}
