import 'dart:ffi';

class FlasherNative {
  FlasherNative(this.library);

  final DynamicLibrary library;

  late final create = library
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'rdbg_flasher_new',
      );

  late final free = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('rdbg_flasher_free');

  late final tick = library
      .lookupFunction<
        Void Function(Pointer<Void>, Uint32),
        void Function(Pointer<Void>, int)
      >('rdbg_flasher_tick');

  late final receive = library
      .lookupFunction<
        Void Function(Pointer<Void>, Pointer<Uint8>, Uint32),
        void Function(Pointer<Void>, Pointer<Uint8>, int)
      >('rdbg_flasher_receive');

  late final send = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>, Pointer<Uint8>, Uint32),
        int Function(Pointer<Void>, Pointer<Uint8>, int)
      >('rdbg_flasher_send');

  late final connect = library
      .lookupFunction<
        Void Function(Pointer<Void>, Uint32),
        void Function(Pointer<Void>, int)
      >('rdbg_flasher_connect');

  late final read = library
      .lookupFunction<
        Void Function(Pointer<Void>, Uint32, Pointer<Uint8>, Uint32),
        void Function(Pointer<Void>, int, Pointer<Uint8>, int)
      >('rdbg_flasher_read');

  late final add = library
      .lookupFunction<
        Bool Function(Pointer<Void>, Uint32, Pointer<Uint8>, Uint32),
        bool Function(Pointer<Void>, int, Pointer<Uint8>, int)
      >('rdbg_flasher_add');

  late final write = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('rdbg_flasher_write');

  late final restart = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('rdbg_flasher_restart');

  late final state = library
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_flasher_state');

  late final error = library
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_flasher_error');

  late final detail = library
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_flasher_detail');

  late final phase = library
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_flasher_phase');

  late final done = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_flasher_done');

  late final total = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_flasher_total');

  late final part = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_flasher_part');

  late final flashSize = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_flasher_flash_size');

  late final fitBootloader = library
      .lookupFunction<
        Bool Function(Pointer<Uint8>, Uint32, Uint32),
        bool Function(Pointer<Uint8>, int, int)
      >('rdbg_flasher_fit_bootloader');

  late final findBoard = library
      .lookupFunction<
        Bool Function(Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Uint32>),
        bool Function(Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Uint32>)
      >('rdbg_flasher_find_board');

  late final serialOpen = library
      .lookupFunction<
        Int32 Function(Pointer<Char>),
        int Function(Pointer<Char>)
      >('rdbg_serial_open');

  late final serialRead = library
      .lookupFunction<
        IntPtr Function(Int32, Pointer<Uint8>, Size),
        int Function(int, Pointer<Uint8>, int)
      >('rdbg_serial_read');

  late final serialWrite = library
      .lookupFunction<
        IntPtr Function(Int32, Pointer<Uint8>, Size),
        int Function(int, Pointer<Uint8>, int)
      >('rdbg_serial_write');

  late final serialClose = library
      .lookupFunction<Void Function(Int32), void Function(int)>(
        'rdbg_serial_close',
      );
}
