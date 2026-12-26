import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';

import 'device_link.dart';

class WindowsTransport implements DeviceTransport {
  const WindowsTransport({this.isApple = false});

  final bool isApple;

  static const _preferredMtu = 517;
  static const _connectTimeout = Duration(seconds: 20);
  static const _pairTimeout = Duration(seconds: 60);
  static const _lostAfter = Duration(seconds: 30);

  Future<void> _ready() async {
    final AvailabilityState state;
    try {
      state = await UniversalBle.getBluetoothAvailabilityState();
    } on Exception {
      throw const LinkException('Bluetooth is not available.');
    }
    switch (state) {
      case AvailabilityState.poweredOn:
        return;
      case AvailabilityState.poweredOff:
        throw const LinkException('Bluetooth is turned off.');
      case AvailabilityState.unsupported:
        throw LinkException(
          isApple
              ? 'This device has no Bluetooth.'
              : 'This computer has no Bluetooth adapter.',
        );
      case AvailabilityState.unauthorized:
        throw PermissionException(
          isApple
              ? 'This app may not use Bluetooth. Allow it in the settings of '
                    'the iPhone.'
              : 'Windows does not let this app use Bluetooth. Allow it in the '
                    'privacy settings of Windows.',
        );
      case AvailabilityState.unknown || AvailabilityState.resetting:
        throw const LinkException('Bluetooth is not available.');
    }
  }

  static bool _isOurs(BleDevice device) =>
      (device.name ?? '').startsWith(deviceNamePrefix) ||
      device.services.any((uuid) => uuid.toLowerCase() == DeviceUuid.service);

  @override
  Stream<List<FoundDevice>> scan() async* {
    await _ready();
    final found = <String, FoundDevice>{};
    final seen = <String, DateTime>{};
    final results = UniversalBle.scanStream.listen((device) {
      final known = found[device.deviceId];
      if (known == null && !_isOurs(device)) return;
      seen[device.deviceId] = DateTime.now();
      found[device.deviceId] = FoundDevice(
        id: device.deviceId,
        name: device.name ?? known?.name ?? device.deviceId,
        signal: device.rssi ?? known?.signal,
        paired: device.paired ?? known?.paired ?? false,
      );
    });
    try {
      await _guarded('Cannot scan', UniversalBle.startScan);
      while (true) {
        final limit = DateTime.now().subtract(_lostAfter);
        seen.removeWhere((id, time) => time.isBefore(limit));
        found.removeWhere((id, device) => !seen.containsKey(id));
        yield found.values.toList();
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    } finally {
      await results.cancel();
      try {
        await UniversalBle.stopScan();
      } on Exception catch (_) {}
    }
  }

  @override
  Future<DeviceLink> connect(FoundDevice found) async {
    await _ready();
    final id = found.id;
    try {
      if (!isApple && await UniversalBle.isPaired(id) != true) {
        await UniversalBle.pair(id, timeout: _pairTimeout);
      }
      await UniversalBle.connect(id, timeout: _connectTimeout);
      final services = await UniversalBle.discoverServices(id);
      _check(services);
      final mtu = await UniversalBle.requestMtu(id, _preferredMtu);
      final link = _WindowsLink(id, min(mtu - 3, maxWriteLength));
      await link._open();
      return link;
    } on PairingException {
      await _hangUp(id);
      throw const LinkException(pairingRefused);
    } on UniversalBleException catch (problem) {
      await _hangUp(id);
      throw LinkException('Cannot connect: ${problem.message}');
    } on TimeoutException {
      await _hangUp(id);
      throw const LinkException('Cannot connect: the dongle did not answer.');
    } on LinkException {
      await _hangUp(id);
      rethrow;
    }
  }

  static void _check(List<BleService> services) {
    final service = services.firstWhere(
      (service) => service.uuid.toLowerCase() == DeviceUuid.service,
      orElse: () => throw const LinkException(
        'The device does not offer the rdbg service.',
      ),
    );
    final offered = {
      for (final characteristic in service.characteristics)
        characteristic.uuid.toLowerCase(),
    };
    for (final uuid in [
      DeviceUuid.control,
      DeviceUuid.dataIn,
      DeviceUuid.dataOut,
    ]) {
      if (!offered.contains(uuid)) {
        throw LinkException('The device lacks characteristic $uuid.');
      }
    }
  }

  @override
  Future<void> forget(FoundDevice found) {
    if (isApple) {
      throw const LinkException(
        'An app cannot remove a pairing on the iPhone. Open Settings, '
        'Bluetooth, tap the i beside the dongle and choose "Forget This '
        'Device".',
      );
    }
    return _guarded(
      'Cannot remove the pairing',
      () => UniversalBle.unpair(found.id),
    );
  }
}

Future<void> _hangUp(String id) async {
  try {
    await UniversalBle.disconnect(id);
  } on Exception catch (_) {}
}

Future<void> _guarded(String what, Future<void> Function() action) async {
  try {
    await action();
  } on UniversalBleException catch (problem) {
    throw LinkException('$what: ${problem.message}');
  } on TimeoutException {
    throw LinkException('$what: Bluetooth did not answer.');
  }
}

class _WindowsLink implements DeviceLink {
  _WindowsLink(this._id, this.payload);

  final String _id;
  final _control = StreamController<Uint8List>();
  final _data = StreamController<Uint8List>();
  final _closed = Completer<void>();
  final _listeners = <StreamSubscription<Object>>[];

  @override
  final int payload;

  @override
  Stream<Uint8List> get control => _control.stream;
  @override
  Stream<Uint8List> get data => _data.stream;
  @override
  Future<void> get closed => _closed.future;

  Stream<Uint8List> _values(String characteristic) =>
      UniversalBle.characteristicValueStream(
        _id,
        characteristic,
        serviceId: DeviceUuid.service,
      );

  Future<void> _open() async {
    _listeners
      ..add(_values(DeviceUuid.control).listen(_control.add))
      ..add(_values(DeviceUuid.dataOut).listen(_data.add))
      ..add(
        UniversalBle.connectionStream(_id).listen((isConnected) {
          if (!isConnected) _end();
        }),
      );
    try {
      await UniversalBle.subscribeNotifications(
        _id,
        DeviceUuid.service,
        DeviceUuid.control,
      );
    } on Exception {
      _end();
      rethrow;
    }
  }

  Future<void> _write(
    String characteristic,
    Uint8List bytes, {
    required bool withoutResponse,
  }) async {
    if (_closed.isCompleted) {
      throw const LinkException('The connection is closed.');
    }
    await _guarded(
      'Cannot write to the device',
      () => UniversalBle.write(
        _id,
        DeviceUuid.service,
        characteristic,
        bytes,
        withoutResponse: withoutResponse,
      ),
    );
  }

  @override
  Future<void> writeControl(Uint8List bytes) =>
      _write(DeviceUuid.control, bytes, withoutResponse: false);
  @override
  Future<void> writeData(Uint8List bytes) =>
      _write(DeviceUuid.dataIn, bytes, withoutResponse: true);

  @override
  Future<void> startData() async {
    if (_closed.isCompleted) {
      throw const LinkException('The connection is closed.');
    }
    await _guarded(
      'Cannot unsubscribe from the agent',
      () =>
          UniversalBle.unsubscribe(_id, DeviceUuid.service, DeviceUuid.dataOut),
    );
    await _guarded(
      'Cannot subscribe to the agent',
      () => UniversalBle.subscribeNotifications(
        _id,
        DeviceUuid.service,
        DeviceUuid.dataOut,
      ),
    );
  }

  void _end() {
    if (_closed.isCompleted) return;
    _closed.complete();
    for (final listener in _listeners) {
      unawaited(listener.cancel());
    }
    unawaited(_control.close());
    unawaited(_data.close());
  }

  @override
  Future<void> close() async {
    if (_closed.isCompleted) return;
    _end();
    await _hangUp(_id);
  }
}
