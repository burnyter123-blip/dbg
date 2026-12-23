import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rdbg_app/core/backend.dart';
import 'package:rdbg_app/link/android_link.dart';
import 'package:rdbg_app/link/device_link.dart';
import 'package:rdbg_app/platform/android_services.dart';

const _bluetooth = MethodChannel('dev.gnm.rdbg/bluetooth');
const _platform = MethodChannel('dev.gnm.rdbg/platform');
const _device = FoundDevice(id: 'AA:BB', name: 'rdbg-1234');

/// The Kotlin side of the channels.
class _Android {
  _Android() {
    for (final channel in [_bluetooth, _platform]) {
      _messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add((call.method, call.arguments));
        return switch (answers[call.method]) {
          final Exception problem => throw problem,
          final answer => answer,
        };
      });
    }
  }

  final calls = <(String, Object?)>[];
  final answers = <String, Object?>{'connect': 512};

  static final _messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Iterable<String> get methods => calls.map((call) => call.$1);

  Future<void> send(
    MethodChannel channel,
    String method, [
    Object? arguments,
  ]) => _messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(MethodCall(method, arguments)),
    (_) {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Android android;
  late AndroidTransport transport;

  Future<int?> noPasskey() => fail('Android asks for the passkey itself.');

  setUp(() {
    android = _Android();
    transport = AndroidTransport();
  });

  test('a scan runs while it is listened to', () async {
    final found = <List<FoundDevice>>[];
    final scan = transport.scan().listen(found.add);
    await pumpEventQueue();
    await android.send(_bluetooth, 'found', [
      {'address': 'AA:BB', 'name': 'rdbg-1234', 'signal': -60, 'paired': true},
    ]);
    await scan.cancel();
    expect(android.methods, ['startScan', 'stopScan']);
    expect(found.single.single.id, 'AA:BB');
    expect(found.single.single.paired, isTrue);
  });

  test('a denied permission can be told from other problems', () async {
    android.answers['startScan'] = PlatformException(
      code: 'permission',
      message: 'Not allowed.',
    );
    await expectLater(
      transport.scan(),
      emitsError(
        isA<PermissionException>().having(
          (problem) => problem.message,
          'message',
          'Not allowed.',
        ),
      ),
    );
    android.answers['connect'] = PlatformException(
      code: 'link',
      message: 'Pairing was cancelled.',
    );
    await expectLater(
      transport.connect(_device, noPasskey),
      throwsA(allOf(isA<LinkException>(), isNot(isA<PermissionException>()))),
    );
  });

  test('a link delivers its own notifications until it is closed', () async {
    final old = await transport.connect(_device, noPasskey);
    final link = await transport.connect(_device, noPasskey);
    expect(link.payload, 512);
    final received = <int>[];
    final done = link.data.listen(received.addAll).asFuture<void>();
    final ids = [
      for (final (method, arguments) in android.calls)
        if (method == 'connect') (arguments as Map)['link'] as int,
    ];

    Future<void> data(int id, int byte) => android.send(_bluetooth, 'data', {
      'link': id,
      'bytes': Uint8List.fromList([byte]),
    });
    await data(ids.last, 1);
    await data(ids.first, 2);
    await data(ids.last, 3);
    await link.writeData(Uint8List(3));
    await link.startData();
    expect(android.methods.skip(2), ['writeData', 'startData']);

    await android.send(_bluetooth, 'closed', {'link': ids.last});
    await done;
    await link.closed;
    expect(received, [1, 3]);
    var isOldClosed = false;
    unawaited(old.closed.then((_) => isOldClosed = true));
    await pumpEventQueue();
    expect(isOldClosed, isFalse);
  });

  test('copies of picked files are removed', () async {
    final services = AndroidServices();
    android.answers.addAll({
      'pickFile': {'uri': 'content://1', 'name': 'setup.exe', 'size': 5},
      'copyIn': '/cache/1/setup.exe',
      'pickDestination': {'uri': 'content://2', 'path': '/cache/2/log.txt'},
    });
    final file = (await services.pickFile())!;
    expect(await file.open(), '/cache/1/setup.exe');
    await file.close();
    expect(android.calls.last, ('deleteCopy', '/cache/1/setup.exe'));

    final saved = (await services.pickDestination('log.txt'))!;
    await saved.finish(success: true);
    expect(android.methods.skip(3), [
      'pickDestination',
      'copyOut',
      'deleteCopy',
    ]);

    android.calls.clear();
    await saved.finish(success: false);
    expect(android.methods, ['deleteDocument', 'deleteCopy']);

    // The copy goes even when it cannot be saved.
    android.calls.clear();
    android.answers['copyOut'] = PlatformException(code: 'io');
    await expectLater(
      saved.finish(success: true),
      throwsA(isA<BackendException>()),
    );
    expect(android.methods, ['copyOut', 'deleteCopy']);
  });

  test('the notification can ask to disconnect', () async {
    final services = AndroidServices();
    final asked = services.disconnectRequests.first;
    await android.send(_platform, 'disconnect');
    await asked;
  });
}
