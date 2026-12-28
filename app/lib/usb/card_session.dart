import 'dart:async';
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'card_native.dart';
import 'usb_session.dart';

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
  });

  final CardKind kind;
  final int bytes;
  final int free;
  final int protocol;
  final bool isLocked;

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

class CardSession extends UsbSession {
  CardSession(this._native, super.port, {super.period})
    : super(
        core: _native,
        room: 16 * 1024,
        lost: const CardProblem(CardError.lost),
        misused: const CardProblem(CardError.misused),
      );

  static const _noNext = 0xffffffff;

  final CardNative _native;

  bool get isOutOfStep => _isOutOfStep;
  bool _isOutOfStep = false;

  @override
  CardProblem get failure => CardProblem(
    CardError.values[_native.error(object) - 1],
    _native.problem(object).toDartString(),
  );

  Future<void> _withPath(
    String path,
    void Function(Pointer<Utf8> path) start, {
    void Function(int bytes)? onProgress,
    void Function()? feed,
  }) => using(
    (arena) => run(
      () => start(path.toNativeUtf8(allocator: arena)),
      onProgress: () => onProgress?.call(_native.progress(object)),
      feed: feed,
    ),
  );

  Future<CardInfo> info() async {
    await run(() => _native.info(object));
    return CardInfo(
      kind: CardKind.values[_native.kind(object)],
      bytes: _native.bytes(object),
      free: _native.freeBytes(object),
      protocol: _native.protocol(object),
      isLocked: _native.isLocked(object),
    );
  }

  Future<List<CardEntry>> list(String path) async {
    final entries = <CardEntry>[];
    var from = 0;
    while (from != _noNext) {
      await _withPath(path, (text) => _native.list(object, text, from));
      for (var index = 0; index < _native.entryCount(object); index++) {
        entries.add(
          CardEntry(
            _native.entryName(object, index).toDartString(),
            _native.entrySize(object, index),
            isDirectory: _native.entryIsDirectory(object, index),
          ),
        );
      }
      from = _native.next(object);
    }
    return entries;
  }

  Future<CardFile?> hash(
    String path,
    int size, {
    void Function(int bytes)? onProgress,
  }) async {
    await _withPath(
      path,
      (text) => _native.hash(object, text, size),
      onProgress: onProgress,
    );
    if (!_native.found(object)) return null;
    return CardFile(
      _native.fileSize(object),
      _native.fileHash(object).toDartString(),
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
        step();
      },
      onError: (Object error) {
        failure = error;
        end(const CardProblem(CardError.misused));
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
          end(failure! as CardProblem);
        }
      },
    );
    void feed() {
      while (pending.isNotEmpty) {
        final room = _native.room(object);
        if (room == 0) break;
        final chunk = pending.first;
        final count = min(chunk.length - offset, min(room, this.room));
        buffer.asTypedList(count).setRange(0, count, chunk, offset);
        final taken = _native.give(object, buffer, count);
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
      await _withPath(
        path,
        (text) => _native.write(object, text, size, hashText),
        onProgress: onProgress,
        feed: feed,
      );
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
      _withPath(path, (text) => _native.remove(object, text));

  Future<void> format() => run(() => _native.format(object));

  Future<void> finish() => run(() => _native.finish(object));
}
