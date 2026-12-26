import 'dart:ffi';

import 'package:ffi/ffi.dart';

class CardNative {
  CardNative(this.library);

  final DynamicLibrary library;

  late final create = library
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'rdbg_card_new',
      );

  late final free = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('rdbg_card_free');

  late final tick = library
      .lookupFunction<
        Void Function(Pointer<Void>, Uint32),
        void Function(Pointer<Void>, int)
      >('rdbg_card_tick');

  late final receive = library
      .lookupFunction<
        Void Function(Pointer<Void>, Pointer<Uint8>, Uint32),
        void Function(Pointer<Void>, Pointer<Uint8>, int)
      >('rdbg_card_receive');

  late final send = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>, Pointer<Uint8>, Uint32),
        int Function(Pointer<Void>, Pointer<Uint8>, int)
      >('rdbg_card_send');

  late final info = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('rdbg_card_info');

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

  late final room = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_card_room');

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

  late final format = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('rdbg_card_format');

  late final finish = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('rdbg_card_finish');

  late final state = library
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_card_state');

  late final error = library
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_card_error');

  late final problem = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>),
        Pointer<Utf8> Function(Pointer<Void>)
      >('rdbg_card_problem');

  late final progress = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_card_progress');

  late final kind = library
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_card_kind');

  late final bytes = library
      .lookupFunction<
        Uint64 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_card_bytes');

  late final freeBytes = library
      .lookupFunction<
        Uint64 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_card_free_bytes');

  late final protocol = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_card_protocol');

  late final firmware = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>),
        Pointer<Utf8> Function(Pointer<Void>)
      >('rdbg_card_firmware');

  late final board = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>),
        Pointer<Utf8> Function(Pointer<Void>)
      >('rdbg_card_board');

  late final boardProblem = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>),
        Pointer<Utf8> Function(Pointer<Void>)
      >('rdbg_card_board_problem');

  late final entryCount = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_card_entry_count');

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

  late final next = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_card_next');

  late final found = library
      .lookupFunction<
        Bool Function(Pointer<Void>),
        bool Function(Pointer<Void>)
      >('rdbg_card_found');

  late final fileSize = library
      .lookupFunction<
        Uint32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('rdbg_card_file_size');

  late final fileHash = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>),
        Pointer<Utf8> Function(Pointer<Void>)
      >('rdbg_card_file_hash');

  late final isLocked = library
      .lookupFunction<
        Bool Function(Pointer<Void>),
        bool Function(Pointer<Void>)
      >('rdbg_card_is_locked');
}
