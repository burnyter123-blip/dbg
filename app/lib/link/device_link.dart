import 'dart:typed_data';

/// UUIDs of ARCHITECTURE.md 6.1.
abstract final class DeviceUuid {
  static const service = '7d1a0001-5c3e-4b8a-9f21-64b7e0d5a310';
  static const control = '7d1a0002-5c3e-4b8a-9f21-64b7e0d5a310';
  static const dataIn = '7d1a0003-5c3e-4b8a-9f21-64b7e0d5a310';
  static const dataOut = '7d1a0004-5c3e-4b8a-9f21-64b7e0d5a310';
}

const deviceNamePrefix = 'rdbg-';

/// The largest write, whatever the MTU. It fills two radio packets.
const maxWriteLength = 495;

class LinkException implements Exception {
  const LinkException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Why a device refuses to pair. It knows other devices by then.
const pairingRefused =
    'The dongle did not pair. If it was paired before, press the button on it '
    'and try again within a minute.';

/// The operator has not given the app a permission that it needs.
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

  /// Address or other id that [DeviceTransport.connect] understands.
  final String id;
  final String name;

  /// RSSI in dBm.
  final int? signal;
  final bool paired;
}

/// A way to reach devices: Bluetooth, or the simulator.
abstract interface class DeviceTransport {
  /// Emits the full list whenever it changes. Scans while it is listened to.
  Stream<List<FoundDevice>> scan();

  /// Connect, pair if necessary, and subscribe to *control*.
  Future<DeviceLink> connect(FoundDevice device);

  /// Remove the pairing.
  Future<void> forget(FoundDevice device);
}

/// An open connection. All methods fail with [LinkException].
///
/// The core has at most one unfinished write per characteristic. Those and
/// [startData] can overlap; an implementation on a stack that allows one GATT
/// operation at a time (Android) must queue them.
abstract interface class DeviceLink {
  /// Largest write: MTU - 3, at most [maxWriteLength].
  int get payload;

  /// Notifications, complete and in order. A lost one breaks the connection.
  Stream<Uint8List> get control;
  Stream<Uint8List> get data;

  /// Write with response, never a long (prepared) write. Completes when the
  /// device has answered.
  Future<void> writeControl(Uint8List bytes);

  /// Write without response. Completes when the system has taken the bytes, and
  /// keeps their order. The core never writes more than the device has room for.
  Future<void> writeData(Uint8List bytes);

  /// Subscribe to *data out*. If it is subscribed already, unsubscribe first:
  /// the device resets the agent's side when it sees a new subscription.
  Future<void> startData();

  /// Completes when the connection has ended for any reason.
  Future<void> get closed;

  Future<void> close();
}
