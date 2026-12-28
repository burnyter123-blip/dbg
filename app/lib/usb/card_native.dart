import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../core/native.dart';
import 'usb_session.dart';

class CardNative extends UsbCore {
  CardNative(DynamicLibrary library) : super(library, 'rdbg_card');

  late final info = library.action('rdbg_card_info');

  late final list = library
      .lookupFunction<
        Void Function(Pointer<Void>, Pointer<Utf8>, Uint32),
        void Function(Pointer<Void>, Pointer<Utf8>, int)
      >('rdbg_card_list');

  late final hash = library
      .lookupFunction<
        Void Function(Pointer<Void>, Pointer<Utf8>, Uint32),
        void Function(Pointer<Void>, Pointer<Utf8>, int)
      >('rdbg_card_hash');

  late final write = library
      .lookupFunction<
        Void Function(Pointer<Void>, Pointer<Utf8>, Uint32, Pointer<Utf8>),
        void Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<Utf8>)
      >('rdbg_card_write');

  late final give = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>, Pointer<Uint8>, Uint32),
        int Function(Pointer<Void>, Pointer<Uint8>, int)
      >('rdbg_card_give');

  late final remove = library
      .lookupFunction<
        Void Function(Pointer<Void>, Pointer<Utf8>),
        void Function(Pointer<Void>, Pointer<Utf8>)
      >('rdbg_card_remove');

  late final entryName = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>, Uint32),
        Pointer<Utf8> Function(Pointer<Void>, int)
      >('rdbg_card_entry_name');

  late final entrySize = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>, Uint32),
        int Function(Pointer<Void>, int)
      >('rdbg_card_entry_size');

  late final entryIsDirectory = library
      .lookupFunction<
        Bool Function(Pointer<Void>, Uint32),
        bool Function(Pointer<Void>, int)
      >('rdbg_card_entry_is_directory');

  late final format = library.action('rdbg_card_format');
  late final finish = library.action('rdbg_card_finish');
  late final room = library.uint32('rdbg_card_room');
  late final problem = library.text('rdbg_card_problem');
  late final progress = library.uint32('rdbg_card_progress');
  late final kind = library.int32('rdbg_card_kind');
  late final bytes = library.uint64('rdbg_card_bytes');
  late final freeBytes = library.uint64('rdbg_card_free_bytes');
  late final protocol = library.uint32('rdbg_card_protocol');
  late final entryCount = library.uint32('rdbg_card_entry_count');
  late final next = library.uint32('rdbg_card_next');
  late final found = library.flag('rdbg_card_found');
  late final fileSize = library.uint32('rdbg_card_file_size');
  late final fileHash = library.text('rdbg_card_file_hash');
  late final isLocked = library.flag('rdbg_card_is_locked');
}
