
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/data/pos_printer.dart';

class _Native extends AskodoxNativePrinters {
  _Native();
  final sent = <String>[];

  @override
  Future<List<AskodoxNativePrinter>> paired() async =>
      const [AskodoxNativePrinter(id: 'classic:66:22:AA:01:02:03', name: 'MTP-II', kind: 'classic', hint: true)];

  @override
  Future<List<AskodoxNativePrinter>> usb() async => const [];

  @override
  Future<void> send(String id, Uint8List bytes) async => sent.add(id);
}

class _Ble implements AskodoxPrinterTransport {
  final sent = <String>[];
  @override
  Future<void> write(String deviceId, Uint8List bytes) async => sent.add(deviceId);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the saved id picks the link: classic / usb native, anything else BLE', () async {
    final native = _Native();
    final ble = _Ble();
    final t = AskodoxRoutingPrinterTransport(native, ble);
    final bytes = Uint8List.fromList([0x1B, 0x40]);
    await t.write('classic:66:22:AA:01:02:03', bytes);
    await t.write('usb:/dev/bus/usb/001/002', bytes);
    await t.write('C0:FF:EE:00:11:22', bytes);
    expect(native.sent, ['classic:66:22:AA:01:02:03', 'usb:/dev/bus/usb/001/002']);
    expect(ble.sent, ['C0:FF:EE:00:11:22']);
    expect(askodoxPrinterLink('classic:x'), 'classic');
    expect(askodoxPrinterLink('usb:x'), 'usb');
    expect(askodoxPrinterLink('AA:BB'), 'ble');
  });

  test('native errors are named, never reported as printed', () async {
    const channel = MethodChannel('askodox.test/hardware');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'sendClassic') throw PlatformException(code: 'send_failed', message: 'read failed, socket might closed');
      if (call.method == 'sendUsb') throw PlatformException(code: 'permission_requested');
      if (call.method == 'bondedPrinters') throw PlatformException(code: 'bluetooth_off');
      return null;
    });
    const native = AskodoxNativePrinters(channel);
    final bytes = Uint8List.fromList([1]);
    await expectLater(native.send('classic:AA', bytes),
        throwsA(isA<AskodoxPrinterException>().having((e) => e.code, 'code', 'connect_failed')));
    await expectLater(native.send('usb:/dev/x', bytes),
        throwsA(isA<AskodoxPrinterException>().having((e) => e.code, 'code', 'permission_requested')));
    await expectLater(native.paired(), throwsA(isA<AskodoxPrinterException>().having((e) => e.code, 'code', 'bluetooth_off')));
  });

}
