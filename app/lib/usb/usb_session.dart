import 'dart:async';
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../core/native.dart';
import 'usb.dart';

class UsbCore {
  UsbCore(this.library, this._name);

  final DynamicLibrary library;
  final String _name;

  late final create = library
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        '${_name}_new',
      );
  late final free = library.action('${_name}_free');
  late final tick = library
      .lookupFunction<
        Void Function(Pointer<Void>, Uint32),
        void Function(Pointer<Void>, int)
      >('${_name}_tick');
  late final receive = library
      .lookupFunction<
        Void Function(Pointer<Void>, Pointer<Uint8>, Uint32),
        void Function(Pointer<Void>, Pointer<Uint8>, int)
      >('${_name}_receive');
  late final send = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>, Pointer<Uint8>, Uint32),
        int Function(Pointer<Void>, Pointer<Uint8>, int)
      >('${_name}_send');
  late final state = library.int32('${_name}_state');
  late final error = library.int32('${_name}_error');
}

abstract class UsbSession {
  UsbSession(
    this._port, {
    required this._core,
    required this.room,
    required this._lost,
    required this._misused,
    this.period = const Duration(milliseconds: 8),
  }) {
    _input = _port.input.listen(
      _receive,
      onDone: _lose,
      onError: (_) => _lose(),
    );
    _timer = Timer.periodic(period, (_) => step());
    _clock.start();
  }

  static const _busy = 1;
  static const _failed = 3;

  final UsbCore _core;
  final UsbPort _port;
  final int room;
  final Exception _lost;
  final Exception _misused;
  final Duration period;

  late final Pointer<Void> object = _core.create();
  late final Pointer<Uint8> buffer = malloc<Uint8>(room);
  final _clock = Stopwatch();
  late final StreamSubscription<Uint8List> _input;
  late final Timer _timer;

  Completer<void>? _job;
  void Function()? _onProgress;
  void Function()? _feed;
  Future<void> _sending = Future.value();
  int _unsent = 0;
  bool _isLost = false;
  bool _isClosed = false;

  Exception get failure;

  void _receive(Uint8List bytes) {
    if (_isClosed) return;
    for (var at = 0; at < bytes.length; at += room) {
      final count = min(room, bytes.length - at);
      buffer.asTypedList(count).setRange(0, count, bytes, at);
      _core.receive(object, buffer, count);
    }
    step();
  }

  void _lose() {
    _isLost = true;
    end(_lost);
  }

  void step() {
    if (_job == null || _isClosed) return;
    _core.tick(object, _clock.elapsedMilliseconds & 0xffffffff);
    if (_unsent < 2 * room) _feed?.call();
    for (;;) {
      final count = _core.send(object, buffer, room);
      if (count == 0) break;
      final bytes = Uint8List.fromList(buffer.asTypedList(count));
      _unsent += count;
      _sending = _sending
          .then((_) => _port.write(bytes))
          .then((_) => _unsent -= count, onError: (_) => _lose());
    }
    _onProgress?.call();
    final state = _core.state(object);
    if (state != _busy) end(state == _failed ? failure : null);
  }

  void end(Exception? problem) {
    final job = _job;
    if (job == null) return;
    _job = null;
    _onProgress = null;
    _feed = null;
    problem == null ? job.complete() : job.completeError(problem);
  }

  Future<void> run(
    void Function() start, {
    void Function()? onProgress,
    void Function()? feed,
  }) {
    if (_isLost) throw _lost;
    if (_job != null) throw _misused;
    final job = _job = Completer<void>();
    _onProgress = onProgress;
    _feed = feed;
    start();
    step();
    return job.future;
  }

  Future<void> close() async {
    if (_isClosed) return;
    end(_lost);
    _isClosed = true;
    _timer.cancel();
    await _input.cancel();
    await _sending;
    await _port.close();
    _core.free(object);
    malloc.free(buffer);
  }
}
