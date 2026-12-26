import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'card_native.dart';
import 'usb.dart';

enum CardError { silent, refused, garbled, misused, lost }

class CardProblem implements Exception {
  const CardProblem(this.error, [this.message = '']);

  final CardError error;
  final String message;

  @override
  String toString() => 'CardProblem(${error.name}, $message)';
}

enum CardKind { missing, unreadable, ready }

class CardInfo {
  const CardInfo({
    required this.kind,
    required this.bytes,
    required this.free,
    required this.protocol,
    required this.isLocked,
    required this.firmware,
    required this.board,
    required this.boardProblem,
  });

  final CardKind kind;
  final int bytes;
  final int free;
  final int protocol;
  final bool isLocked;
  final String firmware;
  final String board;
  final String boardProblem;

  bool get canList => protocol >= 2;
}

class CardEntry {
  const CardEntry(this.name, this.size, {required this.isDirectory});

  final String name;
  final int size;
  final bool isDirectory;
}

class CardFile {
  const CardFile(this.size, this.sha256);

  final int size;
  final String sha256;
}

class CardSession {
  CardSession(this._native, this._port, {this.period = _period}) {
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
  static const _room = 16 * 1024;
  static const _noNext = 0xffffffff;

  final CardNative _native;
  final UsbPort _port;
  final Duration period;

  late final Pointer<Void> _card = _native.create();
  late final Pointer<Uint8> _buffer = malloc<Uint8>(_room);
  final _clock = Stopwatch();
  late final StreamSubscription<Uint8List> _input;
  late final Timer _timer;

  Completer<void>? _job;
  void Function(int bytes)? _onProgress;
  void Function()? _feed;
  Future<void> _sending = Future.value();
  int _unsent = 0;
  bool _isLost = false;
  bool _isClosed = false;

  bool get isOutOfStep => _isOutOfStep;
  bool _isOutOfStep = false;

  void _receive(Uint8List bytes) {
    if (_isClosed) return;
    for (var at = 0; at < bytes.length; at += _room) {
      final count = bytes.length - at < _room ? bytes.length - at : _room;
      _buffer.asTypedList(count).setRange(0, count, bytes, at);
      _native.receive(_card, _buffer, count);
    }
    _step();
  }

  void _lose() {
    _isLost = true;
    _end(const CardProblem(CardError.lost));
  }

  void _step() {
    if (_job == null || _isClosed) return;
    _native.tick(_card, _clock.elapsedMilliseconds & 0xffffffff);
    if (_unsent < 2 * _room) _feed?.call();
    for (;;) {
      final count = _native.send(_card, _buffer, _room);
      if (count == 0) break;
      final bytes = Uint8List.fromList(_buffer.asTypedList(count));
      _unsent += count;
      _sending = _sending
          .then((_) => _port.write(bytes))
          .then(
            (_) {
              _unsent -= count;
            },
            onError: (_) {
              _lose();
            },
          );
    }
    _onProgress?.call(_native.progress(_card));
    final state = _native.state(_card);
    if (state == _busy) return;
    _end(
      state == _failed
          ? CardProblem(
              CardError.values[_native.error(_card) - 1],
              _native.problem(_card).toDartString(),
            )
          : null,
    );
  }

  void _end(CardProblem? problem) {
    final job = _job;
    if (job == null) return;
    _job = null;
    _onProgress = null;
    _feed = null;
    problem == null ? job.complete() : job.completeError(problem);
  }

  Future<void> _run(void Function() start) {
    if (_isLost) throw const CardProblem(CardError.lost);
    if (_job != null) throw const CardProblem(CardError.misused);
    final job = _job = Completer<void>();
    start();
    _step();
    return job.future;
  }

  Future<void> _withPath(
    String path,
    void Function(Pointer<Utf8> path) start,
  ) async {
    final text = path.toNativeUtf8();
    try {
      await _run(() => start(text));
    } finally {
      malloc.free(text);
    }
  }

  Future<CardInfo> info() async {
    await _run(() => _native.info(_card));
    return CardInfo(
      kind: CardKind.values[_native.kind(_card)],
      bytes: _native.bytes(_card),
      free: _native.freeBytes(_card),
      protocol: _native.protocol(_card),
      isLocked: _native.isLocked(_card),
      firmware: _native.firmware(_card).toDartString(),
      board: _native.board(_card).toDartString(),
      boardProblem: _native.boardProblem(_card).toDartString(),
    );
  }

  Future<List<CardEntry>> list(String path) async {
    final entries = <CardEntry>[];
    var from = 0;
    while (from != _noNext) {
      await _withPath(path, (text) => _native.list(_card, text, from));
      for (var index = 0; index < _native.entryCount(_card); index++) {
        entries.add(
          CardEntry(
            _native.entryName(_card, index).toDartString(),
            _native.entrySize(_card, index),
            isDirectory: _native.entryIsDirectory(_card, index),
          ),
        );
      }
      from = _native.next(_card);
    }
    return entries;
  }

  Future<CardFile?> hash(
    String path,
    int size, {
    void Function(int bytes)? onProgress,
  }) async {
    _onProgress = onProgress;
    await _withPath(path, (text) => _native.hash(_card, text, size));
    if (!_native.found(_card)) return null;
    return CardFile(
      _native.fileSize(_card),
      _native.fileHash(_card).toDartString(),
    );
  }

  Future<void> write(
    String path,
    int size,
    String sha256,
    Stream<List<int>> content, {
    void Function(int bytes)? onProgress,
  }) async {
    final pending = <Uint8List>[];
    var offset = 0;
    var given = 0;
    Object? failure;
    late final StreamSubscription<List<int>> reading;
    reading = content.listen(
      (chunk) {
        pending.add(chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
        if (pending.length > 4) reading.pause();
        _step();
      },
      onError: (Object error) {
        failure = error;
        _end(const CardProblem(CardError.misused));
      },
      onDone: () {
        if (given +
                pending.fold(0, (sum, chunk) => sum + chunk.length) -
                offset <
            size) {
          failure = const CardProblem(
            CardError.misused,
            'The file is shorter than it should be.',
          );
          _end(failure! as CardProblem);
        }
      },
    );
    void feed() {
      while (pending.isNotEmpty) {
        final room = _native.room(_card);
        if (room == 0) break;
        final chunk = pending.first;
        final wanted = chunk.length - offset < room
            ? chunk.length - offset
            : room;
        final count = wanted < _room ? wanted : _room;
        _buffer.asTypedList(count).setRange(0, count, chunk, offset);
        final taken = _native.give(_card, _buffer, count);
        given += taken;
        offset += taken;
        if (offset == chunk.length) {
          pending.removeAt(0);
          offset = 0;
        }
        if (taken == 0) break;
      }
      if (pending.length <= 2 && reading.isPaused) reading.resume();
    }

    final hashText = sha256.toNativeUtf8();
    try {
      _onProgress = onProgress;
      await _withPath(path, (text) {
        _native.write(_card, text, size, hashText);
        _feed = feed;
      });
    } on CardProblem {
      _isOutOfStep = given > 0 && given < size;
      if (failure case final Object other?) throw other;
      rethrow;
    } finally {
      malloc.free(hashText);
      await reading.cancel();
    }
  }

  Future<void> remove(String path) =>
      _withPath(path, (text) => _native.remove(_card, text));

  Future<void> format() => _run(() => _native.format(_card));

  Future<void> finish() => _run(() => _native.finish(_card));

  Future<void> close() async {
    if (_isClosed) return;
    _end(const CardProblem(CardError.lost));
    _isClosed = true;
    _timer.cancel();
    await _input.cancel();
    await _sending;
    await _port.close();
    _native.free(_card);
    malloc.free(_buffer);
  }
}
