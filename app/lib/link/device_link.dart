import 'dart:async';
import 'dart:typed_data';

import '../core/problem.dart';

abstract final class DeviceUuid {
  static const service = '7d1a0001-5c3e-4b8a-9f21-64b7e0d5a310';
  static const control = '7d1a0002-5c3e-4b8a-9f21-64b7e0d5a310';
  static const dataIn = '7d1a0003-5c3e-4b8a-9f21-64b7e0d5a310';
  static const dataOut = '7d1a0004-5c3e-4b8a-9f21-64b7e0d5a310';
}

const deviceNamePrefix = 'rdbg-';

const maxWriteLength = 495;

class LinkException extends Problem {
  const LinkException(super.message);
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

abstract interface class DeviceLink {
  int get payload;

  Stream<Uint8List> get control;
  Stream<Uint8List> get data;

  Future<void> writeControl(Uint8List bytes);

  Future<void> writeData(Uint8List bytes);

  Future<void> startData();

  Future<void> get closed;

  Future<void> close();
}

abstract class StreamedLink implements DeviceLink {
  static const ended = LinkException('The connection is closed.');

  final controlInput = StreamController<Uint8List>();
  final dataInput = StreamController<Uint8List>();
  final _closed = Completer<void>();

  bool get isClosed => _closed.isCompleted;

  @override
  Stream<Uint8List> get control => controlInput.stream;
  @override
  Stream<Uint8List> get data => dataInput.stream;
  @override
  Future<void> get closed => _closed.future;

  void end() {
    if (isClosed) return;
    _closed.complete();
    release();
    unawaited(controlInput.close());
    unawaited(dataInput.close());
  }

  void release() {}
}
