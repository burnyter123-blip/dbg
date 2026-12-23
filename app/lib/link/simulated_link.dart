import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import '../core/native.dart';
import 'device_link.dart';

/// The simulated device of the Rust library. Only the dongle is simulated: its
/// agent is real and runs commands on this computer.
class SimulatedTransport implements DeviceTransport {
  SimulatedTransport(this._native, {this.payload = 244, this.speed = 12500});

  final NativeLibrary _native;
  final int payload;

  /// Bytes per second on the data channel, 0 for no limit.
  final int speed;
  final _log = StreamController<String>.broadcast();

  /// What the serviced PC would have received through USB.
  Stream<String> get log => _log.stream;

  @override
  Stream<List<FoundDevice>> scan() => Stream.value(const [
    FoundDevice(id: 'simulated', name: 'Simulated device', paired: true),
  ]);

  @override
  Future<DeviceLink> connect(
    FoundDevice device,
    PasskeyPrompt askPasskey,
  ) async => _SimulatedLink(_native, payload, speed, _log.add);

  @override
  Future<void> forget(FoundDevice device) async {}
}

class _SimulatedLink implements DeviceLink {
  _SimulatedLink(this._native, this.payload, int speed, this._onLog) {
    _callback = _native.callback(_handle);
    _device = _native.simulatorNew(_callback.nativeFunction, payload, speed);
  }

  final NativeLibrary _native;
  final void Function(String line) _onLog;
  late final NativeCallable<NativeCallback> _callback;
  late final Pointer<Void> _device;
  final _control = StreamController<Uint8List>();
  final _data = StreamController<Uint8List>();
  final _closed = Completer<void>();
  final _writes = <int, Completer<void>>{};
  int _nextWrite = 1;

  @override
  final int payload;

  @override
  Stream<Uint8List> get control => _control.stream;
  @override
  Stream<Uint8List> get data => _data.stream;
  @override
  Future<void> get closed => _closed.future;

  void _handle(int kind, int id, Uint8List bytes) {
    if (_closed.isCompleted) return;
    switch (kind) {
      case Kind.simulatedControl:
        _control.add(bytes);
      case Kind.simulatedData:
        _data.add(bytes);
      case Kind.simulatedWritten:
        _writes.remove(id)!.complete();
      case Kind.simulatedLog:
        _onLog(utf8.decode(bytes));
      case Kind.simulatedClosed:
        close();
    }
  }

  Future<void> _write(bool data, Uint8List bytes) {
    if (_closed.isCompleted) {
      return Future.error(const LinkException('The connection is closed.'));
    }
    final id = _nextWrite++;
    final done = _writes[id] = Completer<void>();
    withNativeBytes(
      bytes,
      (pointer, length) =>
          _native.simulatorWrite(_device, data, id, pointer, length),
    );
    return done.future;
  }

  @override
  Future<void> writeControl(Uint8List bytes) => _write(false, bytes);
  @override
  Future<void> writeData(Uint8List bytes) => _write(true, bytes);

  @override
  Future<void> startData() async {
    if (_closed.isCompleted) return;
    _native.simulatorSubscribeData(_device, false);
    _native.simulatorSubscribeData(_device, true);
  }

  @override
  Future<void> close() async {
    if (_closed.isCompleted) return;
    _closed.complete();
    for (final write in _writes.values) {
      write.completeError(const LinkException('The connection is closed.'));
    }
    _native.simulatorFree(_device);
    _callback.close();
    unawaited(_control.close());
    unawaited(_data.close());
  }
}
