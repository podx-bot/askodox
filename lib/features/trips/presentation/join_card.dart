import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../pos/data/pos_repository.dart';
import 'trip_card.dart';
import '../../../shared/widgets/icon_tips.dart';
import '../../../core/i18n/app_words.dart';

/// What each vehicle usually takes (the person changes the ticks). ONE list for every category (owner 2026-12-01):
/// bike / auto / cab, goods, food / grocery / medical deliveries and home-service workers.
const askodoxJoinVehicles = <String, (String, String, List<String>)>{
  'two_wheeler': ('బైక్ / స్కూటర్', 'Bike / scooter', ['ride_bike', 'parcel', 'food', 'grocery', 'medical', 'documents']),
  'three_wheeler': ('ఆటో', 'Auto', ['ride_auto', 'parcel', 'goods_tempo']),
  'car': ('కారు', 'Car', ['ride_taxi', 'ride_outstation', 'ride_airport']),
  'van': ('వ్యాన్ / టాటా ఏస్', 'Van / Tata Ace', ['goods_mini_truck', 'packers_movers']),
  'truck': ('లారీ', 'Lorry', ['goods_lorry', 'packers_movers']),
  'bicycle': ('సైకిల్ / నడిచి', 'Cycle / on foot', ['food', 'grocery', 'medical', 'documents']),
  'any': ('ఇంటి పనులు (ప్లంబర్, ఎలక్ట్రీషియన్...)', 'Home service (plumber, electrician...)', ['home_service']),
};

/// Each work has its own registration (owner 2026-12-29): the vehicles of that work and what each may take there.
/// First = chosen at the start. Repairs / home jobs have no vehicle to choose.
const askodoxJoinKinds = <String, Map<String, List<String>>>{
  'delivery': {
    'two_wheeler': ['parcel', 'food', 'grocery', 'medical', 'documents'],
    'bicycle': ['food', 'grocery', 'medical', 'documents'],
    'three_wheeler': ['parcel', 'goods_tempo'],
    'van': ['goods_mini_truck', 'packers_movers'],
    'truck': ['goods_lorry', 'packers_movers'],
  },
  'driver': {
    'two_wheeler': ['ride_bike'],
    'three_wheeler': ['ride_auto'],
    'car': ['ride_taxi', 'ride_outstation', 'ride_airport'],
  },
  'home': {
    'any': ['home_service'],
  },
};

/// A service's name for the "what I sent" list.
String askodoxJoinServiceName(String id, bool te) {
  final w = _serviceWords[id] ?? _tradeWords[id];
  return w == null ? id : (te ? w.$1 : askodoxInWords(w.$2));
}

/// The same ids as the server's `delivery_jobs.TRADES`.
const _tradeWords = {
  'ac_fridge': ('AC, ఫ్రిజ్', 'AC, fridge'), 'electrician': ('కరెంట్ పని', 'Electrician'), 'plumber': ('ప్లంబర్', 'Plumber'), 'carpenter': ('వడ్రంగి', 'Carpenter'),
  'painter': ('పెయింటర్', 'Painter'), 'cleaning': ('క్లీనింగ్', 'Cleaning'), 'appliances': ('వాషింగ్ మెషిన్, TV, మిక్సీ', 'Washing machine, TV, mixer'),
  'phone_computer': ('ఫోన్, కంప్యూటర్', 'Phone, computer'), 'mason': ('తాపీ పని', 'Mason'), 'beauty': ('బ్యూటీ', 'Beauty'), 'care': ('నర్స్, చూసుకోవడం', 'Nurse, care'), 'cook': ('వంట', 'Cook'), 'other': ('ఇంకేదైనా', 'Other'),
};

const _serviceWords = <String, (String, String)>{
  'ride_bike': ('బైక్ రైడ్', 'Bike ride'), 'ride_auto': ('ఆటో రైడ్', 'Auto ride'), 'ride_taxi': ('క్యాబ్', 'Cab'),
  'ride_outstation': ('ఊరు బయట', 'Outstation'), 'ride_airport': ('ఎయిర్‌పోర్ట్', 'Airport'), 'parcel': ('పార్సెల్', 'Parcel'),
  'food': ('ఫుడ్', 'Food'), 'grocery': ('కిరాణా', 'Grocery'), 'medical': ('మెడికల్', 'Medical'),
  'documents': ('పేపర్లు', 'Documents'), 'goods_tempo': ('గూడ్స్ ఆటో', 'Goods auto'),
  'goods_mini_truck': ('మినీ ట్రక్', 'Mini truck'), 'goods_lorry': ('లారీ', 'Lorry'),
  'packers_movers': ('ఇల్లు షిఫ్టింగ్', 'House shifting'), 'home_service': ('ఇంటి పనులు', 'Home service'),
};

/// "Become a driver / delivery partner — 0% commission": the general join card (chat, ☰ menu). Joining happens ON the
/// card: name, vehicle, what you take, your town and the location agreement (required -- the owner's rule).
class AskodoxJoinCard extends ConsumerStatefulWidget {
  const AskodoxJoinCard({super.key, required this.te, this.invite = const {}, this.open = false, this.again = false, this.name = '', this.town = '', this.kind = '', this.onSent});

  final bool te;
  final Map<String, Object?> invite;

  /// The page `/me/join-partner`: the form is open at once, with the person's own name and town already in it.
  final bool open;

  /// Staff asked for a correction: the same application is sent again, never a second one.
  final bool again;
  final String name, town;

  /// A key of [askodoxJoinKinds]: only that work's vehicles and jobs are asked. '' = all (chat card, a correction).
  final String kind;

  /// The application went through (the page then shows where it stands).
  final VoidCallback? onSent;

  @override
  ConsumerState<AskodoxJoinCard> createState() => _JoinCardState();
}

class _JoinCardState extends ConsumerState<AskodoxJoinCard> {
  late final _name = TextEditingController(text: widget.name);
  late final _town = TextEditingController(text: widget.town);
  Map<String, List<String>> get _ways =>
      askodoxJoinKinds[widget.kind] ?? {for (final v in askodoxJoinVehicles.entries) v.key: v.value.$3};
  bool get _own => askodoxJoinKinds.containsKey(widget.kind);
  late String _vehicle = _ways.keys.first;
  late Set<String> _services = {..._ways[_vehicle]!};
  late bool _open = widget.open;
  bool _agree = false, _busy = false;
  String _done = '';

  bool get te => widget.te;

  @override
  void dispose() {
    _name.dispose();
    _town.dispose();
    super.dispose();
  }

  /// Works at home he can do; none told = asked for all of them.
  final Set<String> _trades = {};

  Future<void> _apply() async {
    if (_name.text.trim().length < 2 || _services.isEmpty || !_agree) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(askodoxWords(te, 'పేరు, పని, లొకేషన్‌కి ఒప్పుకోలు: మూడూ కావాలి.', 'Name, work and the location agreement are needed.'))));
      return;
    }
    setState(() => _busy = true);
    try {
      final repo = ref.read(askodoxPosRepositoryProvider);
      await (widget.again ? repo.partnerAgain : repo.partnerApply)({
        'name': _name.text.trim(),
        'services': _services.toList(),
        if (_services.contains('home_service') && _trades.isNotEmpty) 'trades': _trades.toList(),
        'vehicle': _vehicle,
        'town': _town.text.trim(),
        'trip_location_consent': true,
      });
      if (!mounted) return;
      if (widget.onSent != null) return widget.onSent!();
      setState(() => _done = askodoxWords(te, 'దరఖాస్తు అందింది. ASKODOX సిబ్బంది మీ పత్రాలు (లైసెన్స్, RC, ఇన్సూరెన్స్ / ID) చూసి ఓకే చేస్తారు. తర్వాత ఆన్‌లైన్ అవ్వవచ్చు.', 'Application received. ASKODOX staff check your documents (licence, RC, insurance / ID) and approve; then you can go online.'));
    } on AskodoxPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(te))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final invite = widget.invite;
    final title = '${invite['title'] ?? (askodoxWords(te, 'డ్రైవర్ / డెలివరీ పార్ట్‌నర్ అవ్వండి — 0% కమిషన్', 'Become a driver / delivery partner — 0% commission'))}';
    return Card(
      key: const Key('askodoxJoinCard'),
      color: AskodoxLook.sheet,
      margin: const EdgeInsets.only(top: 8, bottom: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: AskodoxLook.line)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AskodoxLook.accentText)),
          if ('${invite['body'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('${invite['body']}', style: TextStyle(color: AskodoxLook.muted)),
          ],
          if (_done.isNotEmpty)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_done, key: const Key('askodoxJoinDone'), style: const TextStyle(fontWeight: FontWeight.w700)))
          else if (!_open)
            Row(children: [
              Expanded(
                child: FilledButton(
                  key: const Key('askodoxJoinStart'),
                  style: FilledButton.styleFrom(backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent),
                  onPressed: () => setState(() => _open = true),
                  child: Text(askodoxWords(te, 'చేరతాను', 'Join')),
                ),
              ),
              if ('${invite['share_text'] ?? ''}'.isNotEmpty)
                IconButton(tooltip: askodoxIconTip(Icons.share), 
                  key: const Key('askodoxJoinShare'),
                  icon: Icon(Icons.share, color: AskodoxLook.accentText),
                  onPressed: () => askodoxShareText('${invite['share_text']}'),
                ),
            ])
          else ...[
            const SizedBox(height: 8),
            TextField(
                key: const Key('askodoxJoinName'),
                controller: _name,
                decoration: InputDecoration(labelText: askodoxWords(te, 'మీ పేరు', 'Your name'))),
            TextField(
                key: const Key('askodoxJoinTown'),
                controller: _town,
                decoration: InputDecoration(labelText: askodoxWords(te, 'మీ ఊరు', 'Your town'))),
            const SizedBox(height: 8),
            if (_ways.length > 1)
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final v in _ways.keys)
                  ChoiceChip(
                    key: ValueKey('askodoxJoinVehicle-$v'),
                    label: Text(te ? askodoxJoinVehicles[v]!.$1 : askodoxInWords(askodoxJoinVehicles[v]!.$2)),
                    selected: _vehicle == v,
                    onSelected: (_) => setState(() {
                      _vehicle = v;
                      _services = {..._ways[v]!};
                    }),
                  ),
              ]),
            const SizedBox(height: 8),
            // One job only = nothing to choose.
            if (!_own || _ways[_vehicle]!.length > 1)
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final s in _own ? _ways[_vehicle]! : _serviceWords.keys)
                  FilterChip(
                    key: ValueKey('askodoxJoinService-$s'),
                    label: Text(askodoxJoinServiceName(s, te)),
                    selected: _services.contains(s),
                    onSelected: (on) => setState(() => on ? _services.add(s) : _services.remove(s)),
                  ),
              ]),
            if (_services.contains('home_service')) ...[
              const SizedBox(height: 12),
              Text(askodoxWords(te, 'ఇంటి పనుల్లో మీకు ఏవి వచ్చు? వాటికే పిలుస్తాం.', 'Which home jobs can you do? You will be asked only for those.'), style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in _tradeWords.entries)
                  FilterChip(
                    key: ValueKey('askodoxJoinTrade-${t.key}'),
                    label: Text(te ? t.value.$1 : askodoxInWords(t.value.$2)),
                    selected: _trades.contains(t.key),
                    onSelected: (on) => setState(() => on ? _trades.add(t.key) : _trades.remove(t.key)),
                  ),
              ]),
            ],
            CheckboxListTile(
              key: const Key('askodoxJoinConsent'),
              contentPadding: EdgeInsets.zero,
              value: _agree,
              onChanged: (v) => setState(() => _agree = v ?? false),
              title: Text(
                askodoxWords(te, 'ట్రిప్ సమయంలో మాత్రమే నా లొకేషన్ షేర్ అవుతుంది (ఒప్పుకున్నప్పటి నుంచి డెలివరీ వరకు). ఖాళీగా / ఆఫ్‌లో ఉన్నప్పుడు కాదు. ఇది తప్పనిసరి.', 'My location is shared ONLY during trips (from accepting until delivered), never while free / off duty. This is required.'),
                style: const TextStyle(fontSize: 13),
              ),
            ),
            SizedBox(
              height: 56,
              child: FilledButton(
                key: const Key('askodoxJoinApply'),
                style: FilledButton.styleFrom(
                    backgroundColor: AskodoxLook.accent,
                    foregroundColor: AskodoxLook.onAccent,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                onPressed: _busy ? null : _apply,
                child: Text(askodoxWords(te, 'దరఖాస్తు పంపు', 'Send application'), style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}
