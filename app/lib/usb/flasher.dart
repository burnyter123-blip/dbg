import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'flasher_native.dart';
import 'usb.dart';

enum FlasherPhase {
  resting,
  connecting,
  reading,
  erasing,
  writing,
  checking,
  restarting,
}

enum FlasherError {
  silent,
  refused,
  wrongChip,
  locked,
  mismatch,
  misused,
  lost,
}

class FlasherProblem implements Exception {
  const FlasherProblem(this.error, [this.detail = 0]);

  final FlasherError error;
  final int detail;

  @override
  String toString() => 'FlasherProblem(${error.name}, $detail)';
}

class FlashPart {
  const FlashPart(this.name, this.address, this.data);

  final String name;
  final int address;
  final Uint8List data;
}

typedef FlashProgress =
    void Function(FlasherPhase phase, int part, int done, int total);

class Flasher {
  Flasher(this._native, this._port, {this.period = _period}) {
    _input = _port.input.listen(
      _receive,
      onDone: _lose,
      onError: (_) => _lose(),
    );
    _timer = Timer.periodic(period, (_) => _step());
    _clock.start();
  }

  static const _period = Duration(milliseconds: 8);
  static const _busy = 1;
  static const _failed = 3;
  static const _room = 4096;

  final FlasherNative _native;
  final UsbPort _port;
  final Duration period;

  late final Pointer<Void> _flasher = _native.create();
  late final Pointer<Uint8> _out = malloc<Uint8>(_room);
  final _clock = Stopwatch();
  final _kept = <Pointer<Uint8>>[];
  late final StreamSubscription<Uint8List> _input;
  late final Timer _timer;

  Completer<void>? _job;
  FlashProgress? _onProgress;
  Future<void> _sending = Future.value();
  bool _isLost = false;
  bool _isClosed = false;

  int get flashSize => _native.flashSize(_flasher);

  void _receive(Uint8List bytes) {
    if (_isClosed) return;
    final copy = malloc<Uint8>(bytes.length);
    copy.asTypedList(bytes.length).setAll(0, bytes);
    _native.receive(_flasher, copy, bytes.length);
    malloc.free(copy);
    _step();
  }

  void _lose() {
    _isLost = true;
    _end(const FlasherProblem(FlasherError.lost));
  }

  void _step() {
    final job = _job;
    if (job == null || _isClosed) return;
    _native.tick(_flasher, _clock.elapsedMilliseconds & 0xffffffff);
    for (;;) {
      final count = _native.send(_flasher, _out, _room);
      if (count == 0) break;
      final bytes = Uint8List.fromList(_out.asTypedList(count));
      _sending = _sending.then((_) => _port.write(bytes)).catchError((_) {
        _lose();
      });
    }
    final state = _native.state(_flasher);
    _onProgress?.call(
      FlasherPhase.values[_native.phase(_flasher)],
      _native.part(_flasher),
      _native.done(_flasher),
      _native.total(_flasher),
    );
    if (state == _busy) return;
    _end(
      state == _failed
          ? FlasherProblem(
              FlasherError.values[_native.error(_flasher) - 1],
              _native.detail(_flasher),
            )
          : null,
    );
  }

  void _end(FlasherProblem? problem) {
    final job = _job;
    if (job == null) return;
    _job = null;
    _onProgress = null;
    problem == null ? job.complete() : job.completeError(problem);
  }

  Future<void> _run(void Function() start, {FlashProgress? onProgress}) {
    if (_isLost) throw const FlasherProblem(FlasherError.lost);
    if (_job != null) throw const FlasherProblem(FlasherError.misused);
    final job = _job = Completer<void>();
    _onProgress = onProgress;
    start();
    _step();
    return job.future;
  }

  Future<void> connect() => _run(() => _native.connect(_flasher, 0));

  Future<Uint8List> read(int address, int length) async {
    final into = malloc<Uint8>(length == 0 ? 1 : length);
    try {
      await _run(() => _native.read(_flasher, address, into, length));
      return Uint8List.fromList(into.asTypedList(length));
    } finally {
      malloc.free(into);
    }
  }

  Future<void> write(List<FlashPart> parts, {FlashProgress? onProgress}) async {
    for (final part in parts) {
      final copy = malloc<Uint8>(part.data.isEmpty ? 1 : part.data.length);
      copy.asTypedList(part.data.length).setAll(0, part.data);
      _kept.add(copy);
    }
    try {
      await _run(() {
        for (final (index, part) in parts.indexed) {
          _native.add(_flasher, part.address, _kept[index], part.data.length);
        }
        _native.write(_flasher);
      }, onProgress: onProgress);
    } finally {
      _kept
        ..forEach(malloc.free)
        ..clear();
    }
  }

  Future<void> restart() => _run(() => _native.restart(_flasher));

  Uint8List? fitBootloader(Uint8List image) {
    final copy = malloc<Uint8>(image.length);
    try {
      copy.asTypedList(image.length).setAll(0, image);
      if (!_native.fitBootloader(copy, image.length, flashSize)) return null;
      return Uint8List.fromList(copy.asTypedList(image.length));
    } finally {
      malloc.free(copy);
    }
  }

  ({int offset, int size})? findBoard(Uint8List table) {
    final copy = malloc<Uint8>(table.isEmpty ? 1 : table.length);
    final place = malloc<Uint32>(2);
    try {
      copy.asTypedList(table.length).setAll(0, table);
      if (!_native.findBoard(copy, table.length, place, place + 1)) return null;
      return (offset: place[0], size: place[1]);
    } finally {
      malloc.free(copy);
      malloc.free(place);
    }
  }

  Future<void> close() async {
    if (_isClosed) return;
    _end(const FlasherProblem(FlasherError.lost));
    _isClosed = true;
    _timer.cancel();
    await _input.cancel();
    await _sending;
    await _port.close();
    _native.free(_flasher);
    malloc.free(_out);
  }
}
