import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_models.dart';
import '../../../core/providers/backend_providers.dart';
import '../../smart_tools/presentation/smart_tool_widgets.dart';
import '../data/ble_gateway.dart';
import '../data/device_repository.dart';
import '../domain/ble_standards.dart';
import '../domain/pairing_flow.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

String _categoryLabel(String category, bool te) => switch (category) {
      'weighing_scale' => askodoxWords(te, 'తూకం యంత్రం', 'Weighing scale'),
      'temperature_humidity_sensor' => askodoxWords(te, 'ఉష్ణోగ్రత / తేమ సెన్సార్', 'Temperature / humidity sensor'),
      'thermometer' => askodoxWords(te, 'థర్మామీటర్', 'Thermometer'),
      'heart_rate_monitor' => askodoxWords(te, 'హార్ట్ రేట్ మానిటర్', 'Heart-rate monitor'),
      'any_ble' => askodoxWords(te, 'బ్లూటూత్ పరికరం', 'Bluetooth device'),
      _ => askodoxWords(te, 'తెలియని పరికరం (స్టాండర్డ్ కాదు)', 'Unknown device (no standard profile)'),
    };

// ---------------------------------------------------------------- dashboard

class AskodoxDevicesScreen extends ConsumerStatefulWidget {
  const AskodoxDevicesScreen({super.key});

  @override
  ConsumerState<AskodoxDevicesScreen> createState() => _AskodoxDevicesScreenState();
}

class _AskodoxDevicesScreenState extends ConsumerState<AskodoxDevicesScreen> {
  Future<List<AskodoxSavedDevice>>? _future;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() => setState(() { _future = ref.read(askodoxDeviceRepositoryProvider).list(); });

  Future<void> _forget(AskodoxSavedDevice device) async {
    final te = askodoxToolsTe(context);
    try {
      if (device.localId != null) await ref.read(askodoxBleGatewayProvider).disconnect(device.localId!);
      await ref.read(askodoxDeviceRepositoryProvider).forget(device.id);
    } on AskodoxDeviceException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(te))));
    }
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxToolsTe(context);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'నా పరికరాలు', 'My devices')), actions: [
        IconButton(
          key: const Key('askodoxDeviceCompatibility'),
          tooltip: askodoxWords(te, 'ఏవి పని చేస్తాయి', 'What works'),
          icon: const Icon(Icons.fact_check_outlined),
          onPressed: () => context.push('/devices/compatibility'),
        ),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('askodoxAddDevice'),
        onPressed: () async {
          await context.push('/devices/add');
          if (mounted) _reload();
        },
        icon: const Icon(Icons.add_rounded),
        label: Text(askodoxWords(te, 'పరికరం చేర్చు', 'Add device')),
      ),
      body: FutureBuilder<List<AskodoxSavedDevice>>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            final error = snap.error;
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(error is AskodoxDeviceException ? error.message(te) : '$error',
                    key: const Key('askodoxDevicesError'), textAlign: TextAlign.center),
              ),
            );
          }
          if (!snap.hasData) return const AskodoxPageLoading();
          final devices = snap.data!;
          return ListView(
            key: const Key('askodoxDevices'),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
            children: [
              Text(
                askodoxWords(te, 'ప్రస్తుతం: స్టాండర్డ్ బ్లూటూత్ LE పరికరాలు (తూకం, ఉష్ణోగ్రత, తేమ, హార్ట్ రేట్, బ్యాటరీ). స్మార్ట్ హోమ్ బ్రాండ్లు ఇంకా లేవు.', 'Now: standard Bluetooth LE devices (scale, temperature, humidity, heart rate, battery). Smart-home brands are not connected yet.'),
                style: const TextStyle(fontSize: 12.5),
              ),
              if (devices.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 32),
                  child: Text(askodoxWords(te, 'ఇంకా పరికరాలు లేవు.', 'No devices yet.'), textAlign: TextAlign.center),
                ),
              for (final d in devices)
                Card(
                  child: ListTile(
                    key: ValueKey('askodoxDevice-${d.id}'),
                    leading: const Icon(Icons.bluetooth_rounded),
                    title: Text(d.name),
                    subtitle: Text('${_categoryLabel(d.category, te)} · ${d.status}'),
                    trailing: IconButton(
                      tooltip: askodoxWords(te, 'మర్చిపో', 'Forget'),
                      icon: const Icon(Icons.link_off_rounded),
                      onPressed: () => _forget(d),
                    ),
                    onTap: d.localId == null
                        ? null
                        : () => context.push('/devices/live?id=${Uri.encodeComponent(d.localId!)}'
                            '&device=${Uri.encodeComponent(d.id)}&name=${Uri.encodeComponent(d.name)}'),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------- add device

class AskodoxAddDeviceScreen extends ConsumerStatefulWidget {
  const AskodoxAddDeviceScreen({super.key});

  @override
  ConsumerState<AskodoxAddDeviceScreen> createState() => _AskodoxAddDeviceScreenState();
}

class _AskodoxAddDeviceScreenState extends ConsumerState<AskodoxAddDeviceScreen> {
  late final AskodoxBleGateway _ble = ref.read(askodoxBleGatewayProvider);
  AskodoxPairingState _state = const AskodoxPairingState(AskodoxPairingStep.idle);
  List<AskodoxBleDevice> _found = const [];
  AskodoxBleDevice? _chosen;
  List<String> _services = const [];
  String? _saveError;

  void _event(AskodoxPairingEvent e, {String? reason}) {
    if (!mounted) return;
    setState(() => _state = askodoxPairingNext(_state, e, reason: reason));
  }

  Future<void> _start() async {
    final ble = _ble;
    _event(AskodoxPairingEvent.start);
    if (!await ble.isSupported()) {
      _event(AskodoxPairingEvent.bleUnsupported);
      return;
    }
    if (!await ble.isOn()) {
      _event(AskodoxPairingEvent.bleOff);
      return;
    }
    _event(AskodoxPairingEvent.bleOn);
    try {
      final found = await ble.scan(const Duration(seconds: 8));
      if (!mounted) return;
      setState(() => _found = found);
      _event(AskodoxPairingEvent.scanDone);
    } on AskodoxBleException catch (e) {
      _event(e.code == 'permission_denied' ? AskodoxPairingEvent.permissionDenied : AskodoxPairingEvent.error,
          reason: e.code);
    }
  }

  Future<void> _choose(AskodoxBleDevice device) async {
    final ble = _ble;
    setState(() {
      _chosen = device;
      _saveError = null;
    });
    _event(AskodoxPairingEvent.select);
    try {
      await ble.connect(device.id);
      _event(AskodoxPairingEvent.connected);
      final services = await ble.discoverServices(device.id);
      if (!mounted) return;
      setState(() => _services = {...device.serviceUuids, ...services}.toList());
      _event(AskodoxPairingEvent.discovered);
    } on AskodoxBleException catch (e) {
      _event(e.code == 'permission_denied' ? AskodoxPairingEvent.permissionDenied : AskodoxPairingEvent.error,
          reason: e.code);
    }
  }

  Future<void> _save() async {
    final te = askodoxToolsTe(context);
    final device = _chosen;
    if (device == null) return;
    try {
      await ref.read(askodoxDeviceRepositoryProvider).add(
            name: device.name.isEmpty ? (askodoxWords(te, 'బ్లూటూత్ పరికరం', 'Bluetooth device')) : device.name,
            localId: device.id,
            serviceUuids: _services,
          );
      _event(AskodoxPairingEvent.saved);
    } on AskodoxDeviceException catch (e) {
      if (mounted) setState(() => _saveError = e.message(te));
    }
  }

  String _reason(String? reason, bool te) => switch (reason) {
        'permission_denied' => askodoxWords(te, 'బ్లూటూత్ "సమీప పరికరాలు" అనుమతి ఇవ్వలేదు. Settings లో అనుమతించి మళ్ళీ ప్రయత్నించండి.', 'The Bluetooth "Nearby devices" permission was not given. Allow it in Settings and try again.'),
        'connect_failed' => askodoxWords(te, 'కనెక్ట్ కాలేదు. పరికరం ఆన్‌లో, దగ్గరలో ఉందా?', 'Could not connect. Is the device on and close by?'),
        'discover_failed' => askodoxWords(te, 'పరికరం సేవలు చదవలేకపోయాను.', 'Could not read the device services.'),
        _ => askodoxWords(te, 'స్కాన్ విఫలమైంది.', 'The scan failed.'),
      };

  @override
  void dispose() {
    final chosen = _chosen;
    if (chosen != null && _state.step != AskodoxPairingStep.saved) unawaited(_ble.disconnect(chosen.id));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxToolsTe(context);
    final step = _state.step;
    final profiles = askodoxProfilesFor(_services);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'పరికరం చేర్చండి', 'Add device'))),
      body: ListView(
        key: const Key('askodoxAddDeviceFlow'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(
            askodoxWords(te, 'స్టాండర్డ్ బ్లూటూత్ LE పరికరాలను మాత్రమే చదవగలను. స్కాన్ నొక్కినప్పుడే అనుమతి అడుగుతాను.', 'ASKODOX reads standard Bluetooth LE devices. Permission is asked only when you tap Scan.'),
            style: const TextStyle(fontSize: 12.5),
          ),
          const SizedBox(height: 12),
          Text('${askodoxWords(te, 'దశ', 'Step')}: ${step.name}', key: const Key('askodoxPairingStep'),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          if (step == AskodoxPairingStep.unsupported)
            Text(askodoxWords(te, 'ఈ ఫోన్‌లో బ్లూటూత్ LE లేదు.', 'This phone has no Bluetooth LE.'), key: const Key('askodoxBleUnsupported')),
          if (step == AskodoxPairingStep.bluetoothOff) ...[
            Text(askodoxWords(te, 'బ్లూటూత్ ఆఫ్‌లో ఉంది.', 'Bluetooth is off.'), key: const Key('askodoxBleOff')),
            TextButton(
              onPressed: () async {
                await _ble.requestTurnOn();
                await _start();
              },
              child: Text(askodoxWords(te, 'బ్లూటూత్ ఆన్ చేయి', 'Turn Bluetooth on')),
            ),
          ],
          if (step == AskodoxPairingStep.failed)
            Text(_reason(_state.reason, te), key: const Key('askodoxPairingFailed'),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (_state.busy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
          if (const {AskodoxPairingStep.idle, AskodoxPairingStep.failed, AskodoxPairingStep.choose, AskodoxPairingStep.bluetoothOff}
              .contains(step))
            FilledButton.icon(
              key: const Key('askodoxBleScan'),
              onPressed: _start,
              icon: const Icon(Icons.bluetooth_searching_rounded),
              label: Text(step == AskodoxPairingStep.choose ? (askodoxWords(te, 'మళ్ళీ స్కాన్', 'Scan again')) : (askodoxWords(te, 'స్కాన్', 'Scan'))),
            ),
          if (step == AskodoxPairingStep.choose) ...[
            const SizedBox(height: 8),
            if (_found.isEmpty) Text(askodoxWords(te, 'పరికరాలు దొరకలేదు.', 'No devices found.')),
            for (final d in _found)
              Card(
                child: ListTile(
                  key: ValueKey('askodoxBleFound-${d.id}'),
                  title: Text(d.name.isEmpty ? (askodoxWords(te, '(పేరు లేదు)', '(no name)')) : d.name),
                  subtitle: Text('${d.rssi} dBm · ${askodoxProfilesFor(d.serviceUuids).map((p) => te ? p.nameTe : askodoxInWords(p.nameEn)).join(', ')}'),
                  onTap: () => _choose(d),
                ),
              ),
          ],
          if (step == AskodoxPairingStep.ready || step == AskodoxPairingStep.saved) ...[
            const SizedBox(height: 8),
            Text(_chosen?.name ?? '', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            if (profiles.isEmpty)
              Text(
                askodoxWords(te, 'ఈ పరికరం స్టాండర్డ్ ప్రొఫైల్ వాడదు — రీడింగ్‌లు చూపించలేను (తయారు చేసిన కంపెనీ యాప్ కావాలి).', 'This device does not use a standard profile — ASKODOX cannot show its readings (it needs the maker\'s app).'),
                key: const Key('askodoxBleNoProfile'),
              )
            else
              Text('${askodoxWords(te, 'సపోర్ట్', 'Supported')}: ${profiles.map((p) => te ? p.nameTe : askodoxInWords(p.nameEn)).toSet().join(', ')}',
                  key: const Key('askodoxBleProfiles')),
            const SizedBox(height: 8),
            if (step == AskodoxPairingStep.ready)
              FilledButton(key: const Key('askodoxBleSave'), onPressed: _save, child: Text(askodoxWords(te, 'నా పరికరాల్లో సేవ్ చేయి', 'Save to my devices'))),
            if (step == AskodoxPairingStep.saved)
              Text(askodoxWords(te, 'సేవ్ అయింది.', 'Saved.'), key: const Key('askodoxBleSaved')),
            if (_saveError != null) Text(_saveError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (profiles.isNotEmpty && _chosen != null)
              OutlinedButton(
                key: const Key('askodoxBleLive'),
                onPressed: () => context.push('/devices/live?id=${Uri.encodeComponent(_chosen!.id)}'
                    '&name=${Uri.encodeComponent(_chosen!.name)}'),
                child: Text(askodoxWords(te, 'రీడింగ్ చూడు', 'See reading')),
              ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- live reading

class AskodoxDeviceLiveScreen extends ConsumerStatefulWidget {
  const AskodoxDeviceLiveScreen({super.key, required this.localId, required this.name, this.deviceId});
  final String localId;
  final String name;
  final String? deviceId;

  @override
  ConsumerState<AskodoxDeviceLiveScreen> createState() => _AskodoxDeviceLiveScreenState();
}

class _AskodoxDeviceLiveScreenState extends ConsumerState<AskodoxDeviceLiveScreen> {
  late final AskodoxBleGateway _ble;
  late final AskodoxDeviceRepository _repo;
  final Map<String, AskodoxReading> _latest = {};
  StreamSubscription<AskodoxReading>? _sub;
  String? _error;
  bool _connecting = true;

  @override
  void initState() {
    super.initState();
    _ble = ref.read(askodoxBleGatewayProvider);
    _repo = ref.read(askodoxDeviceRepositoryProvider);
    unawaited(_connect());
  }

  Future<void> _connect() async {
    final ble = _ble;
    try {
      await ble.connect(widget.localId);
      if (widget.deviceId != null) unawaited(_repo.setStatus(widget.deviceId!, 'connected'));
      _sub = ble.readings(widget.localId).listen((r) {
        if (mounted) setState(() => _latest[r.kind] = r);
      }, onError: (Object e) {
        if (mounted) setState(() => _error = '$e');
      });
    } on AskodoxBleException catch (e) {
      if (mounted) setState(() => _error = e.code);
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    unawaited(_ble.disconnect(widget.localId));
    if (widget.deviceId != null) unawaited(_repo.setStatus(widget.deviceId!, 'disconnected'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxToolsTe(context);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(widget.name.isEmpty ? (askodoxWords(te, 'పరికరం', 'Device')) : widget.name)),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(askodoxWords(te, 'పరికరం పంపిన రీడింగ్‌లు మాత్రమే — సర్టిఫైడ్ కొలత కాదు.', 'Readings exactly as the device sends them — not a certified measurement.'),
              style: const TextStyle(fontSize: 12.5)),
          const SizedBox(height: 16),
          if (_connecting) const Center(child: CircularProgressIndicator()),
          if (_error != null)
            Text(te ? 'కనెక్ట్ కాలేదు. కాసేపు ఆగి మళ్ళీ నొక్కండి.' : askodoxFill('Connection problem: {0}', [_error]), key: const Key('askodoxLiveError'),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (!_connecting && _error == null && _latest.isEmpty)
            Text(askodoxWords(te, 'రీడింగ్ కోసం చూస్తున్నాను… (తూకం యంత్రం మీద నిలబడండి)', 'Waiting for a reading… (step on the scale / wait for the sensor)')),
          for (final r in _latest.values)
            Card(
              key: ValueKey('askodoxReading-${r.kind}'),
              child: ListTile(
                title: Text(r.kind),
                trailing: Text(r.formatted(), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
              ),
            ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- compatibility

class AskodoxDeviceCompatibilityScreen extends ConsumerStatefulWidget {
  const AskodoxDeviceCompatibilityScreen({super.key});

  @override
  ConsumerState<AskodoxDeviceCompatibilityScreen> createState() => _AskodoxDeviceCompatibilityScreenState();
}

class _AskodoxDeviceCompatibilityScreenState extends ConsumerState<AskodoxDeviceCompatibilityScreen> {
  late final Future<ApiResult<Map<String, Object?>>> _future =
      ref.read(apiClientProvider).get<Map<String, Object?>>('/api/devices/compatibility', options: const ApiRequestOptions());

  static String statusLabel(String status, bool te) => switch (status) {
        'tested' => askodoxWords(te, 'టెస్ట్ చేశాం', 'Tested'),
        'standard_profile_untested' => askodoxWords(te, 'స్టాండర్డ్ ప్రకారం తయారు చేశాం, పరికరంతో ఇంకా టెస్ట్ చేయలేదు', 'Built to the standard, not yet tested with a device'),
        'needs_hub' => askodoxWords(te, 'హబ్ / గేట్‌వే కావాలి', 'Needs a hub / gateway'),
        'needs_vendor_sdk' => askodoxWords(te, 'బ్రాండ్ API / ఒప్పందం కావాలి', 'Needs the brand\'s API and agreement'),
        'unsupported_on_phone' => askodoxWords(te, 'ఫోన్‌లో ఆ హార్డ్‌వేర్ ఉండదు', 'Phones lack this hardware'),
        _ => askodoxWords(te, 'ఇంకా తయారు కాలేదు', 'Not built yet'),
      };

  @override
  Widget build(BuildContext context) {
    final te = askodoxToolsTe(context);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'ఏవి కనెక్ట్ అవుతాయి', 'What ASKODOX can connect to'))),
      body: FutureBuilder<ApiResult<Map<String, Object?>>>(
        future: _future,
        builder: (context, snap) {
          if (!snap.hasData) return const AskodoxPageLoading();
          final result = snap.data!;
          if (result is! ApiSuccess<Map<String, Object?>>) {
            return Center(child: Text(askodoxWords(te, 'ఇప్పుడు లోడ్ కాలేదు.', 'Could not load right now.')));
          }
          final rows = result.data['devices'] as List? ?? const [];
          return ListView(
            key: const Key('askodoxCompatibilityList'),
            padding: const EdgeInsets.all(12),
            children: [
              for (final raw in rows)
                if (raw is Map)
                  Card(
                    child: ListTile(
                      title: Text('${raw['protocol']} — ${raw['standard']}'),
                      subtitle: Text('${statusLabel('${raw['status']}', te)}\n${raw['limitations'] ?? ''}'),
                      isThreeLine: true,
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }
}
