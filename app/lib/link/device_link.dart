import 'dart:typed_data';

abstract final class DeviceUuid {
  static const service = '7d1a0001-5c3e-4b8a-9f21-64b7e0d5a310';
  static const control = '7d1a0002-5c3e-4b8a-9f21-64b7e0d5a310';
  static const dataIn = '7d1a0003-5c3e-4b8a-9f21-64b7e0d5a310';
  static const dataOut = '7d1a0004-5c3e-4b8a-9f21-64b7e0d5a310';
}

const deviceNamePrefix = 'rdbg-';

const maxWriteLength = 495;

class LinkException implements Exception {
  const LinkException(this.message);

  final String message;

  @override
  String toString() => message;
}

const pairingRefused =
    'The dongle did not pair. If it was paired before, press the button on it '
    'and try again within a minute.';

class PermissionException extends LinkException {
  const PermissionException(super.message);
}

class FoundDevice {
  const FoundDevice({
    required this.id,
    required this.name,
    this.signal,
    this.paired = false,
  });

  final String id;
  final String name;

  final int? signal;
  final bool paired;
}

abstract interface class DeviceTransport {
  Stream<List<FoundDevice>> scan();

  Future<DeviceLink> connect(FoundDevice device);

  Future<void> forget(FoundDevice device);
}

/// Writes and [startData] can overlap: an implementation on a stack that
/// allows one GATT operation at a time (Android) must queue them.
abstract interface class DeviceLink {
  int get payload;

  Stream<Uint8List> get control;
  Stream<Uint8List> get data;

  /// With response, never a long (prepared) write: the device refuses those.
  Future<void> writeControl(Uint8List bytes);

  Future<void> writeData(Uint8List bytes);

  /// Subscribe to *data out*. If it is subscribed already, unsubscribe first:
  /// the device resets the agent's side when it sees a new subscription.
  Future<void> startData();

  Future<void> get closed;

  Future<void> close();
}
