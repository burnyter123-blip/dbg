import 'dart:async';

import 'package:flutter/services.dart';

import 'device_link.dart';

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
        link.controlInput.add(arguments['bytes'] as Uint8List);
      case 'data':
        link.dataInput.add(arguments['bytes'] as Uint8List);
      case 'closed':
        link.end();
    }
  }

  @override
  Stream<List<FoundDevice>> scan() {
    late final StreamController<List<FoundDevice>> controller;
    controller = StreamController(
      onListen: () async {
        try {
          await _call('startScan');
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

  @override
  Future<DeviceLink> connect(FoundDevice device) async {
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

class _AndroidLink extends StreamedLink {
  _AndroidLink(this.id);

  final int id;

  @override
  late final int payload;

  @override
  Future<void> writeControl(Uint8List bytes) =>
      _call('writeControl', {'link': id, 'bytes': bytes});
  @override
  Future<void> writeData(Uint8List bytes) =>
      _call('writeData', {'link': id, 'bytes': bytes});
  @override
  Future<void> startData() => _call('startData', {'link': id});

  @override
  Future<void> close() async {
    if (isClosed) return;
    await _call<void>('disconnect', {'link': id});
    await closed;
  }
}
