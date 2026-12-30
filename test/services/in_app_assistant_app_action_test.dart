import 'package:flutter_test/flutter_test.dart';
import 'package:podx/services/in_app_assistant_service.dart';

void main() {
  Map<String, dynamic> base(Object? appAction) => {
        'reply': 'POS లో bill వేయొచ్చు.',
        'domain': 'GENERAL',
        'transactional': false,
        'action': 'open_feature',
        'confidence': 0.9,
        'source': 'universal_ai',
        if (appAction != null) 'app_action': appAction,
      };

  test('a chat action from the backend becomes a button target', () {
    final d = InAppAssistantDecision.fromJson(
        base({'key': 'pos_bill', 'route': '/pos', 'label': 'Billing / POS'}));
    expect(d.appAction?.key, 'pos_bill');
    expect(d.appAction?.route, '/pos');
    expect(d.appAction?.label, 'Billing / POS');
  });

  test('older backends and empty actions add nothing', () {
    expect(InAppAssistantDecision.fromJson(base(null)).appAction, isNull);
    expect(InAppAssistantDecision.fromJson(base({'key': 'x', 'route': '/x', 'label': ''})).appAction, isNull);
  });

  test('only in-app routes are ever accepted', () {
    for (final route in ['https://evil.example', '//evil.example', '/../admin', 'pos', '/a b', '']) {
      expect(InAppAssistantDecision.fromJson(base({'key': 'k', 'route': route, 'label': 'L'})).appAction, isNull,
          reason: route);
    }
    expect(askodoxIsInternalRoute('/me/ai-credits'), isTrue);
    // a shop's order link carries its code in the query
    expect(askodoxIsInternalRoute('/order-desk?code=ASKODOX-ORDER:biz_abc123def'), isTrue);
    for (final bad in ['/order-desk?code=<script>', '/order-desk?x=https://evil', '//x?a=1', '/a/../b?c=1']) {
      expect(askodoxIsInternalRoute(bad), isFalse, reason: bad);
    }
  });

  test('the buy / sell switch offer is read only as seller / buyer (owner 2026-11-21)', () {
    InAppAssistantDecision d(Object? side) => InAppAssistantDecision.fromJson({...base(null), 'switch_mode': side});
    expect(d('seller').switchMode, 'seller');
    expect(d('buyer').switchMode, 'buyer');
    expect(d(null).switchMode, isNull);
    expect(d('admin').switchMode, isNull);
    expect(d(true).switchMode, isNull);
  });

  test('asked where it is: the page waits behind its button', () {
    final where = InAppAssistantDecision.fromJson(
        base({'key': 'where_s_topay', 'route': '/me/due-reminders', 'label': 'గడువు గుర్తులు', 'stay': 'yes'}));
    expect(where.appAction?.stay, isTrue);
    expect(InAppAssistantDecision.fromJson(base({'key': 'pos_bill', 'route': '/pos', 'label': 'Bill'})).appAction?.stay, isFalse);
  });
}
