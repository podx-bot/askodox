import '../../core/i18n/app_words.dart';
// Camera trial (design docs/designs/camera-trial/, boards 32-37): pure helpers for the trial page, kept apart so they
// are tested without a screen. The server gives bills and DVR readings per IST hour; the owner phone's camera eyes
// book adds the phone camera's own hourly counts (door ins, visits, most at once). Nothing here guesses a person.

/// One hour of one trial day, for the people-vs-bills bars.
class AskodoxTrialHour {
  const AskodoxTrialHour(this.hour, {this.people = 0, this.bills = 0, this.doorIn = 0, this.visits = 0});
  final int hour;
  final int people, bills, doorIn, visits;

  /// People seen in that hour: the most at once from any camera, else the door ins, else the visits.
  int get seen => people > 0 ? people : (doorIn > 0 ? doorIn : visits);
}

int _at(Object? list, int i) =>
    list is List && i < list.length ? (int.tryParse('${list[i]}') ?? 0) : 0;

/// Hours with anything in them for [day]. [server] is one of the report's `numbers`; [eyesBox] is the camera eyes
/// day box for that day (or null) whose `hours` came from the camera phone.
List<AskodoxTrialHour> askodoxTrialHours(Map<String, Object?> server, Map<String, Object?>? eyesBox) {
  final hours = eyesBox?['hours'] is Map ? eyesBox!['hours'] as Map : const {};
  final out = <AskodoxTrialHour>[];
  for (var h = 0; h < 24; h++) {
    final people = [_at(server['people'], h), _at(hours['peak'], h)].reduce((a, b) => a > b ? a : b);
    final row = AskodoxTrialHour(h,
        people: people, bills: _at(server['bills'], h), doorIn: _at(hours['door_in'], h), visits: _at(hours['visits'], h));
    if (row.seen > 0 || row.bills > 0) out.add(row);
  }
  return out;
}

/// "10-11" style label for an hour.
String askodoxTrialHourLabel(int h) => '$h-${h + 1}';

/// What a plan costs, in words. Never a made-up price: when the fee is not decided it says so.
String askodoxTrialMoney(Map<String, Object?> plan, {required bool te}) {
  final parts = <String>[];
  final monthly = int.tryParse('${plan['monthly'] ?? ''}');
  parts.add(monthly == null
      ? (askodoxWords(te, 'నెల ఫీజు: ఇంకా నిర్ణయించలేదు', 'Monthly fee: not decided yet'))
      : (te ? 'నెలకు ₹$monthly' : askodoxFill('₹{0} a month', [monthly])));
  final once = plan['one_time'];
  final buy = int.tryParse('${plan['buy'] ?? 0}') ?? 0;
  if (buy > 0) {
    if (once is List && once.length == 2) {
      parts.add(te ? 'కొనడానికి సుమారు ₹${once[0]} - ₹${once[1]}' : askodoxFill('To buy about ₹{0} - ₹{1}', [once[0], once[1]]));
    } else {
      parts.add(askodoxWords(te, 'కొనే ధర: మీ CCTV వ్యక్తి చెప్తారు', 'Buying price: your CCTV person will tell you'));
    }
  }
  return parts.join(' · ');
}

/// Plan name by its key (now / enough / full).
String askodoxTrialPlanName(String key, {required bool te}) => switch (key) {
      'now' => askodoxWords(te, 'ఉన్నవాటితోనే', 'With what you have'),
      'enough' => askodoxWords(te, 'సరిపడా', 'Enough'),
      _ => askodoxWords(te, 'పూర్తి', 'Full'),
    };

/// The setup step's button goes to a page that exists, or nowhere.
String? askodoxTrialStepRoute(String businessId, String page) => switch (page) {
      'camera-eyes' => '/pos/$businessId/camera-eyes',
      'cameras' => '/pos/$businessId/cameras',
      'staff' => '/pos/$businessId/staff',
      _ => null,
    };
