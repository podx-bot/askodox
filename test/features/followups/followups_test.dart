import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/business/presentation/biz_hub.dart';
import 'package:podx/features/followups/followups_logic.dart';
import 'package:podx/features/money_home/money_home_pages.dart';

// Owner 2026-12-01: one follow-up engine for every business -- blanks are filled by the shop, never guessed.
void main() {
  test('a [ ] blank must be filled before a plan is sent', () {
    expect(askodoxFuNeedsFill('[medicine] -- exactly as the doctor wrote'), isTrue);
    expect(askodoxFuNeedsFill('Paracetamol 500 -- after food'), isFalse);
  });

  test('the plan body keeps the template schedule and the shop\'s own words', () {
    final body = askodoxFuPlanBody(
      name: ' Ravi ',
      phone: '9300004050',
      template: {
        'key': 'vehicle',
        'title': 'Vehicle service',
        'source': 'label',
        'days': 365,
        'steps': [
          {'task': 'First service', 'every': 'km', 'proof': 'km', 'needs_fill': false},
          {'task': 'Insurance renewal', 'every': 'once', 'due_date': '', 'needs_fill': false},
          {'task': 'unused', 'every': 'daily'},
        ],
      },
      tasks: ['First service at 500 km', 'Insurance renewal', ''],
      dueDates: {1: '2027-11-30'},
    );
    expect(body['name'], 'Ravi');
    expect(body['template'], 'vehicle');
    final steps = body['steps'] as List;
    expect(steps.length, 2, reason: 'an emptied step is left out');
    expect((steps[0] as Map)['task'], 'First service at 500 km');
    expect((steps[1] as Map)['due_date'], '2027-11-30');
    expect((steps[0] as Map).containsKey('needs_fill'), isFalse);
  });

  test('bands read in both languages and the pages open the right routes', () {
    expect(askodoxFuBandLabel('slipping', true), 'జారిపోతున్నారు');
    expect(askodoxFuBandLabel('on_track', false), 'On track');
    expect(askodoxFuFollowedText(null, false), 'Just started');
    expect(askodoxFuFollowedText(90, true), '90% ఫాలో');
    expect(askodoxBizRoute('h1', 'money.followups'), '/biz/h1/follow-ups');
    expect(askodoxBuyerPages.any((p) => p.id == 'b.followups' && p.route == '/me/follow-ups'), isTrue);
  });
}
