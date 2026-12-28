import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import '../core/native.dart';
import 'device_link.dart';

class SimulatedTransport implements DeviceTransport {
  SimulatedTransport(this._native, {this.speed = 12500});

  final NativeLibrary _native;

  final int speed;
  final _log = StreamController<String>.broadcast();

  Stream<String> get log => _log.stream;

  @override
  Stream<List<FoundDevice>> scan() => Stream.value(const [
    FoundDevice(id: 'simulated', name: 'Simulated device', paired: true),
  ]);

  @override
  Future<DeviceLink> connect(FoundDevice device) async =>
      _SimulatedLink(_native, speed, _log.add);

  @override
  Future<void> forget(FoundDevice device) async {}
}

class _SimulatedLink extends StreamedLink {
  _SimulatedLink(this._native, int speed, this._onLog) {
    _callback = _native.callback(_handle);
    _device = _native.simulatorNew(_callback.nativeFunction, payload, speed);
  }

  final NativeLibrary _native;
  final void Function(String line) _onLog;
  late final NativeCallable<NativeCallback> _callback;
  late final Pointer<Void> _device;
  final _writes = <int, Completer<void>>{};
  int _nextWrite = 1;

  @override
  int get payload => 244;

  void _handle(int kind, int id, Uint8List bytes) {
    if (isClosed) return;
    switch (kind) {
      case Kind.simulatedControl:
        controlInput.add(bytes);
      case Kind.simulatedData:
        dataInput.add(bytes);
      case Kind.simulatedWritten:
        _writes.remove(id)!.complete();
      case Kind.simulatedLog:
        _onLog(utf8.decode(bytes));
      case Kind.simulatedClosed:
        close();
    }
  }

  Future<void> _write(bool data, Uint8List bytes) {
    if (isClosed) {
      return Future.error(StreamedLink.ended);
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
    if (isClosed) return;
    _native.simulatorSubscribeData(_device, false);
    _native.simulatorSubscribeData(_device, true);
  }

  @override
  Future<void> close() async => end();

  @override
  void release() {
    for (final write in _writes.values) {
      write.completeError(StreamedLink.ended);
    }
    _native.simulatorFree(_device);
    _callback.close();
  }
}
