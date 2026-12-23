import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Kinds of callback, see `ffi.rs`.
abstract final class Kind {
  static const writeControl = 1;
  static const writeData = 2;
  static const startData = 3;
  static const event = 4;
  static const reply = 5;
  static const simulatedControl = 6;
  static const simulatedData = 7;
  static const simulatedWritten = 8;
  static const simulatedLog = 9;
  static const simulatedClosed = 10;
  static const screen = 11;
}

typedef NativeCallback =
    Void Function(Uint32 kind, Uint64 id, Pointer<Uint8> bytes, Size length);
typedef MessageHandler = void Function(int kind, int id, Uint8List bytes);

/// The C interface of the Rust library `rdbg_app_core`.
class NativeLibrary {
  NativeLibrary(this.library);

  /// The library that the build put next to the app.
  factory NativeLibrary.bundled() {
    final path = Platform.isLinux
        ? '${File(Platform.resolvedExecutable).parent.path}/lib/librdbg_app_core.so'
        : 'librdbg_app_core.so';
    return NativeLibrary(DynamicLibrary.open(path));
  }

  final DynamicLibrary library;

  /// Whether this build contains the simulated device.
  bool get hasSimulator => library.providesSymbol('rdbg_simulator_new');

  late final free = library
      .lookupFunction<
        Void Function(Pointer<Uint8>, Size),
        void Function(Pointer<Uint8>, int)
      >('rdbg_free');
  late final coreNew = library
      .lookupFunction<
        Pointer<Void> Function(Pointer<NativeFunction<NativeCallback>>),
        Pointer<Void> Function(Pointer<NativeFunction<NativeCallback>>)
      >('rdbg_core_new');
  late final coreFree = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('rdbg_core_free');
  late final linkUp = library
      .lookupFunction<
        Void Function(Pointer<Void>, Size),
        void Function(Pointer<Void>, int)
      >('rdbg_link_up');
  late final linkDown = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('rdbg_link_down');
  late final dataStarted = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('rdbg_data_started');
  late final written = library
      .lookupFunction<
        Void Function(Pointer<Void>, Uint64, Bool),
        void Function(Pointer<Void>, int, bool)
      >('rdbg_written');
  late final received = library
      .lookupFunction<
        Void Function(Pointer<Void>, Bool, Pointer<Uint8>, Size),
        void Function(Pointer<Void>, bool, Pointer<Uint8>, int)
      >('rdbg_received');
  late final request = library
      .lookupFunction<
        Void Function(Pointer<Void>, Uint64, Pointer<Uint8>, Size),
        void Function(Pointer<Void>, int, Pointer<Uint8>, int)
      >('rdbg_request');
  late final cancel = library
      .lookupFunction<
        Void Function(Pointer<Void>, Uint64),
        void Function(Pointer<Void>, int)
      >('rdbg_cancel');
  late final tools = library
      .lookupFunction<
        Pointer<Uint8> Function(Pointer<Void>, Pointer<Size>),
        Pointer<Uint8> Function(Pointer<Void>, Pointer<Size>)
      >('rdbg_tools');

  late final simulatorNew = library
      .lookupFunction<
        Pointer<Void> Function(
          Pointer<NativeFunction<NativeCallback>>,
          Size,
          Uint32,
        ),
        Pointer<Void> Function(
          Pointer<NativeFunction<NativeCallback>>,
          int,
          int,
        )
      >('rdbg_simulator_new');
  late final simulatorFree = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('rdbg_simulator_free');
  late final simulatorSubscribeData = library
      .lookupFunction<
        Void Function(Pointer<Void>, Bool),
        void Function(Pointer<Void>, bool)
      >('rdbg_simulator_subscribe_data');
  late final simulatorWrite = library
      .lookupFunction<
        Void Function(Pointer<Void>, Bool, Uint64, Pointer<Uint8>, Size),
        void Function(Pointer<Void>, bool, int, Pointer<Uint8>, int)
      >('rdbg_simulator_write');

  /// Wrap [handler] for the library, which calls from its own threads.
  NativeCallable<NativeCallback> callback(MessageHandler handler) =>
      NativeCallable<NativeCallback>.listener((
        int kind,
        int id,
        Pointer<Uint8> bytes,
        int length,
      ) {
        final copy = Uint8List.fromList(bytes.asTypedList(length));
        free(bytes, length);
        handler(kind, id, copy);
      });
}

/// Pass [bytes] to [use] as native memory that is valid during the call.
void withNativeBytes(
  Uint8List bytes,
  void Function(Pointer<Uint8> pointer, int length) use,
) {
  final pointer = malloc<Uint8>(bytes.isEmpty ? 1 : bytes.length);
  try {
    pointer.asTypedList(bytes.length).setAll(0, bytes);
    use(pointer, bytes.length);
  } finally {
    malloc.free(pointer);
  }
}
