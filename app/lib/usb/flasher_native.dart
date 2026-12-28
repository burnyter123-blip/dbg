import 'dart:ffi';

import '../core/native.dart';
import 'usb_session.dart';

class FlasherNative extends UsbCore {
  FlasherNative(DynamicLibrary library) : super(library, 'rdbg_flasher');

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

  late final write = library.action('rdbg_flasher_write');
  late final restart = library.action('rdbg_flasher_restart');
  late final detail = library.int32('rdbg_flasher_detail');
  late final phase = library.int32('rdbg_flasher_phase');
  late final done = library.uint32('rdbg_flasher_done');
  late final total = library.uint32('rdbg_flasher_total');
  late final flashSize = library.uint32('rdbg_flasher_flash_size');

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
