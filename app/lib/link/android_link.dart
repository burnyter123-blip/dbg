import 'dart:async';

import 'package:flutter/services.dart';

import 'device_link.dart';

/// Bluetooth LE through the app's own Kotlin code, `Bluetooth.kt` and
/// `GattLink.kt`. Pairing, permissions and the order of GATT operations are
/// handled there.
class AndroidTransport implements DeviceTransport {
  AndroidTransport() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('dev.gnm.rdbg/bluetooth');

  StreamController<List<FoundDevice>>? _scan;
  _AndroidLink? _link;
  int _nextLink = 1;

  Future<void> _onCall(MethodCall call) async {
    if (call.method == 'found') {
      _scan?.add([
        for (final device in (call.arguments as List).cast<Map>())
          FoundDevice(
            id: device['address'] as String,
            name: device['name'] as String,
            signal: device['signal'] as int?,
            paired: device['paired'] as bool,
          ),
      ]);
      return;
    }
    if (call.method == 'scanFailed') {
      _scan?.addError(LinkException(call.arguments as String));
      return;
    }
    final link = _link;
    final arguments = call.arguments as Map;
    if (link == null || link.id != arguments['link']) return;
    switch (call.method) {
      case 'control':
        link._control.add(arguments['bytes'] as Uint8List);
      case 'data':
        link._data.add(arguments['bytes'] as Uint8List);
      case 'closed':
        link._end();
    }
  }

  @override
  Stream<List<FoundDevice>> scan() {
    late final StreamController<List<FoundDevice>> controller;
    controller = StreamController(
      onListen: () async {
        try {
          await _call('startScan');
          // Cancelled while Android asked for the permission.
          if (!controller.hasListener) await _call('stopScan');
        } on LinkException catch (problem) {
          controller.addError(problem);
        }
      },
      onCancel: () async {
        if (!identical(_scan, controller)) return;
        _scan = null;
        await _call('stopScan');
      },
    );
    _scan = controller;
    return controller.stream;
  }

  /// Android asks for the passkey itself.
  @override
  Future<DeviceLink> connect(
    FoundDevice device,
    PasskeyPrompt askPasskey,
  ) async {
    // Created first: notifications can come right behind the answer.
    final link = _link = _AndroidLink(_nextLink++);
    link.payload = await _call<int>('connect', {
      'link': link.id,
      'address': device.id,
    });
    return link;
  }

  @override
  Future<void> forget(FoundDevice device) => _call('forget', device.id);
}

Future<T> _call<T>(String method, [Object? arguments]) async {
  try {
    return await AndroidTransport._channel.invokeMethod<T>(method, arguments)
        as T;
  } on PlatformException catch (problem) {
    final message = problem.message ?? 'Bluetooth failed: ${problem.code}.';
    throw problem.code == 'permission'
        ? PermissionException(message)
        : LinkException(message);
  }
}

class _AndroidLink implements DeviceLink {
  _AndroidLink(this.id);

  final int id;
  final _control = StreamController<Uint8List>();
  final _data = StreamController<Uint8List>();
  final _closed = Completer<void>();

  @override
  late final int payload;

  @override
  Stream<Uint8List> get control => _control.stream;
  @override
  Stream<Uint8List> get data => _data.stream;
  @override
  Future<void> get closed => _closed.future;

  @override
  Future<void> writeControl(Uint8List bytes) =>
      _call('writeControl', {'link': id, 'bytes': bytes});
  @override
  Future<void> writeData(Uint8List bytes) =>
      _call('writeData', {'link': id, 'bytes': bytes});
  @override
  Future<void> startData() => _call('startData', {'link': id});

  void _end() {
    if (_closed.isCompleted) return;
    _closed.complete();
    unawaited(_control.close());
    unawaited(_data.close());
  }

  @override
  Future<void> close() async {
    if (_closed.isCompleted) return;
    await _call<void>('disconnect', {'link': id});
    // Android reports the end once it has hung up.
    await closed;
  }
}
