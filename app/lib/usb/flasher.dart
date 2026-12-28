import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../core/native.dart';
import 'flasher_native.dart';
import 'usb_session.dart';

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
  const FlashPart(this.address, this.data);

  final int address;
  final Uint8List data;
}

typedef FlashProgress = void Function(FlasherPhase phase, int done, int total);

class Flasher extends UsbSession {
  Flasher(this._native, super.port, {super.period})
    : super(
        core: _native,
        room: 4096,
        lost: const FlasherProblem(FlasherError.lost),
        misused: const FlasherProblem(FlasherError.misused),
      );

  final FlasherNative _native;

  int get flashSize => _native.flashSize(object);

  @override
  FlasherProblem get failure => FlasherProblem(
    FlasherError.values[_native.error(object) - 1],
    _native.detail(object),
  );

  Future<void> connect() => run(() => _native.connect(object, 0));

  Future<Uint8List> read(int address, int length) => using((arena) async {
    final into = arena<Uint8>(length);
    await run(() => _native.read(object, address, into, length));
    return Uint8List.fromList(into.asTypedList(length));
  });

  Future<void> write(List<FlashPart> parts, {FlashProgress? onProgress}) =>
      using(
        (arena) => run(
          () {
            for (final FlashPart(:address, :data) in parts) {
              final copy = arena<Uint8>(data.length);
              copy.asTypedList(data.length).setAll(0, data);
              _native.add(object, address, copy, data.length);
            }
            _native.write(object);
          },
          onProgress: () => onProgress?.call(
            FlasherPhase.values[_native.phase(object)],
            _native.done(object),
            _native.total(object),
          ),
        ),
      );

  Future<void> restart() => run(() => _native.restart(object));

  Uint8List? fitBootloader(Uint8List image) => withNativeBytes(
    image,
    (copy, length) => _native.fitBootloader(copy, length, flashSize)
        ? Uint8List.fromList(copy.asTypedList(length))
        : null,
  );

  ({int offset, int size})? findBoard(Uint8List table) => using((arena) {
    final place = arena<Uint32>(2);
    final isFound = withNativeBytes(
      table,
      (copy, length) => _native.findBoard(copy, length, place, place + 1),
    );
    return isFound ? (offset: place[0], size: place[1]) : null;
  });
}
