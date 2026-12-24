import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:bluez/bluez.dart';
import 'package:dbus/dbus.dart';

import 'device_link.dart';

/// Bluetooth LE through BlueZ on Linux.
///
/// It talks to BlueZ directly because pairing needs an agent,
/// and because notifications must arrive complete and in order: BlueZ gives
/// them one by one through a socket (AcquireNotify), while the D-Bus property
/// only holds the latest value.
class BluezTransport implements DeviceTransport {
  BlueZClient? _client;
  final _bus = DBusClient.system();
  final _agent = _PairingAgent();

  static const _attempts = 3;

  Future<BlueZClient> _connected() async {
    if (_client case final client?) return client;
    final client = BlueZClient();
    try {
      await client.connect();
      await client.registerAgent(
        _agent,
        path: DBusObjectPath('/dev/gnm/rdbg/agent'),
        capability: BlueZAgentCapability.noInputNoOutput,
      );
    } on Object {
      // The package throws strings when BlueZ is missing.
      await client.close();
      throw const LinkException(
        'Bluetooth is not available: the BlueZ service is not running.',
      );
    }
    return _client = client;
  }

  Future<BlueZAdapter> _adapter() async {
    final client = await _connected();
    if (client.adapters.isEmpty) {
      throw const LinkException('This computer has no Bluetooth adapter.');
    }
    return client.adapters.firstWhere(
      (adapter) => adapter.powered,
      orElse: () => throw const LinkException('Bluetooth is turned off.'),
    );
  }

  static bool _isOurs(BlueZDevice device) =>
      device.name.startsWith(deviceNamePrefix) ||
      device.uuids.any((uuid) => uuid.toString() == DeviceUuid.service);

  @override
  Stream<List<FoundDevice>> scan() async* {
    final adapter = await _adapter();
    try {
      await adapter.setDiscoveryFilter(transport: 'le');
      await adapter.startDiscovery();
    } on DBusMethodResponseException catch (error) {
      throw _problem('Cannot scan', error);
    }
    try {
      while (true) {
        yield [
          for (final device in _client!.devices)
            if (_isOurs(device) && device.adapter.address == adapter.address)
              FoundDevice(
                id: device.address,
                name: device.alias,
                signal: _signal(device.rssi),
                paired: device.paired,
              ),
        ];
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    } finally {
      try {
        await adapter.stopDiscovery();
      } on DBusMethodResponseException {
        // The adapter went away or was turned off; nothing is left to stop.
      }
    }
  }

  /// BlueZ has 0 and Bluetooth 127 for an unknown strength.
  static int? _signal(int rssi) => rssi == 0 || rssi == 127 ? null : rssi;

  BlueZDevice _find(FoundDevice found) => _client!.devices.firstWhere(
    (device) => device.address == found.id,
    orElse: () => throw const LinkException('The device is out of range.'),
  );

  @override
  Future<DeviceLink> connect(FoundDevice found) async {
    await _adapter();
    final device = _find(found);
    try {
      if (!await _property(device, 'Paired')) await _agent.pair(device);
      await _open(device);
      await _servicesResolved(device);
      return await _BluezLink.open(device);
    } on DBusMethodResponseException catch (error) {
      await _hangUp(device);
      throw _problem('Cannot connect', error);
    } on LinkException {
      await _hangUp(device);
      rethrow;
    }
  }

  Future<void> _open(BlueZDevice device) async {
    for (var attempt = 1; !await _property(device, 'Connected'); attempt++) {
      try {
        await device.connect();
      } on DBusMethodResponseException {
        // Often an attempt fails for no reason and the next one works.
        if (attempt == _attempts) rethrow;
      }
    }
  }

  /// A property as BlueZ has it now. The package's copy misses changes that
  /// follow each other quickly, such as a new connection after an old one.
  Future<bool> _property(BlueZDevice device, String name) async {
    final value = await DBusRemoteObject(
      _bus,
      name: 'org.bluez',
      path: device.path,
    ).getProperty('org.bluez.Device1', name);
    return value.asBoolean();
  }

  Future<void> _servicesResolved(BlueZDevice device) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!await _property(device, 'ServicesResolved')) {
      if (!await _property(device, 'Connected')) {
        throw const LinkException(
          'The device ended the connection. If it was set up again since it '
          'was paired, unpair it and pair again.',
        );
      }
      if (DateTime.now().isAfter(deadline)) {
        throw const LinkException('The device did not list its services.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  @override
  Future<void> forget(FoundDevice found) async {
    final adapter = await _adapter();
    try {
      await adapter.removeDevice(_find(found));
    } on DBusMethodResponseException catch (error) {
      throw _problem('Cannot remove the pairing', error);
    }
  }
}

Future<void> _hangUp(BlueZDevice device) async {
  try {
    await device.disconnect();
  } on DBusMethodResponseException {
    // It was not connected any more.
  }
}

LinkException _problem(String what, DBusMethodResponseException error) {
  final name = error.response.errorName;
  if (name.endsWith('.AuthenticationFailed') ||
      name.endsWith('.AuthenticationRejected')) {
    return const LinkException(pairingRefused);
  }
  final reason = switch (name.split('.').last) {
    'AuthenticationCanceled' => 'pairing was cancelled',
    'AuthenticationTimeout' => 'the dongle did not answer in time',
    'NotAuthorized' ||
    'NotPermitted' => 'the device refused; remove the pairing and pair again',
    _ => error.response.values.map((value) => value.toNative()).join(' '),
  };
  return LinkException('$what: ${reason.isEmpty ? name : reason}.');
}

/// Pairing needs no code, but BlueZ may still ask whether it is wanted.
class _PairingAgent extends BlueZAgent {
  String? _address;

  Future<void> pair(BlueZDevice device) async {
    _address = device.address;
    try {
      await device.pair();
    } finally {
      _address = null;
    }
  }

  @override
  Future<BlueZAgentResponse> requestAuthorization(BlueZDevice device) async =>
      device.address == _address
      ? BlueZAgentResponse.success()
      : BlueZAgentResponse.rejected();
}

class _BluezLink implements DeviceLink {
  _BluezLink._(
    this._device,
    this._controlCharacteristic,
    this._dataIn,
    this._dataOut,
  );

  static Future<_BluezLink> open(BlueZDevice device) async {
    final service = device.gattServices.firstWhere(
      (service) => service.uuid.toString() == DeviceUuid.service,
      orElse: () => throw const LinkException(
        'The device does not offer the rdbg service.',
      ),
    );
    BlueZGattCharacteristic find(String uuid) =>
        service.characteristics.firstWhere(
          (characteristic) => characteristic.uuid.toString() == uuid,
          orElse: () =>
              throw LinkException('The device lacks characteristic $uuid.'),
        );
    final link = _BluezLink._(
      device,
      find(DeviceUuid.control),
      find(DeviceUuid.dataIn),
      find(DeviceUuid.dataOut),
    );
    await link._open();
    return link;
  }

  final BlueZDevice _device;
  final BlueZGattCharacteristic _controlCharacteristic;
  final BlueZGattCharacteristic _dataIn;
  final BlueZGattCharacteristic _dataOut;
  final _control = StreamController<Uint8List>();
  final _data = StreamController<Uint8List>();
  final _closed = Completer<void>();
  RawSocket? _controlSocket;
  RawSocket? _dataSocket;

  @override
  late final int payload;

  @override
  Stream<Uint8List> get control => _control.stream;
  @override
  Stream<Uint8List> get data => _data.stream;
  @override
  Future<void> get closed => _closed.future;

  Future<void> _open() async {
    final notify = await _controlCharacteristic.acquireNotify();
    payload = min(notify.mtu - 3, maxWriteLength);
    _controlSocket = notify.socket;
    // BlueZ closes the socket when the connection ends.
    _forward(notify.socket, _control, onClosed: _end);
  }

  void _forward(
    RawSocket socket,
    StreamController<Uint8List> to, {
    void Function()? onClosed,
  }) {
    socket.writeEventsEnabled = false;
    socket.listen(
      (event) {
        if (event == RawSocketEvent.readClosed) onClosed?.call();
        if (event != RawSocketEvent.read) return;
        // Reading an empty socket is an error for Dart, which then closes it.
        while (socket.available() > 0) {
          final packet = socket.read();
          if (packet == null) return;
          if (!to.isClosed) to.add(packet);
        }
      },
      onError: (Object _) {},
      cancelOnError: false,
    );
  }

  Future<void> _write(
    BlueZGattCharacteristic characteristic,
    Uint8List bytes,
    BlueZGattCharacteristicWriteType type,
  ) async {
    if (_closed.isCompleted) {
      throw const LinkException('The connection is closed.');
    }
    try {
      await characteristic.writeValue(bytes, type: type);
    } on DBusMethodResponseException catch (error) {
      throw _problem('Cannot write to the device', error);
    }
  }

  @override
  Future<void> writeControl(Uint8List bytes) => _write(
    _controlCharacteristic,
    bytes,
    BlueZGattCharacteristicWriteType.request,
  );
  @override
  Future<void> writeData(Uint8List bytes) =>
      _write(_dataIn, bytes, BlueZGattCharacteristicWriteType.command);

  @override
  Future<void> startData() async {
    await _dataSocket?.close();
    _dataSocket = null;
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (true) {
      if (_closed.isCompleted) {
        throw const LinkException('The connection is closed.');
      }
      try {
        final notify = await _dataOut.acquireNotify();
        _dataSocket = notify.socket;
        _forward(notify.socket, _data);
        return;
      } on DBusMethodResponseException catch (error) {
        // BlueZ needs a moment to notice that the old socket was closed.
        if (DateTime.now().isAfter(deadline)) {
          throw _problem('Cannot subscribe to the agent', error);
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }

  void _end() {
    if (_closed.isCompleted) return;
    _closed.complete();
    _controlSocket?.close();
    _dataSocket?.close();
    unawaited(_control.close());
    unawaited(_data.close());
  }

  @override
  Future<void> close() async {
    if (_closed.isCompleted) return;
    _end();
    await _hangUp(_device);
  }
}
