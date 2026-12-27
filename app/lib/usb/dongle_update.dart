import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'card_manager.dart';
import 'card_session.dart';
import 'firmware.dart';
import 'flasher.dart';
import 'usb.dart';

enum UpdateStage {
  looking,
  running,
  opening,
  ready,
  loading,
  writing,
  finishing,
  card,
  done,
  failed,
}

class DongleFacts {
  const DongleFacts({
    required this.flashSize,
    required this.hasSettings,
    this.installed,
    this.board,
  });

  final int flashSize;
  final bool hasSettings;
  final String? installed;
  final String? board;
}

class UpdateProblem implements Exception {
  const UpdateProblem(this.title, this.message);

  final String title;
  final String message;
}

typedef MakeFlasher = Flasher Function(UsbPort port);
typedef MakeCard = CardSession Function(UsbPort port);

class DongleUpdate extends ChangeNotifier {
  DongleUpdate(
    this._usb,
    this._source,
    this._makeFlasher, {
    this.makeCard,
    this.settle = const Duration(milliseconds: 1500),
    this.comeback = const Duration(seconds: 40),
    this.lockPeriod = const Duration(seconds: 1),
    this.pieceSize = 1 << 30,
    this.fresh = const Duration(minutes: 1),
  });

  final int pieceSize;

  final MakeCard? makeCard;

  final Duration settle;

  final Duration comeback;

  final Duration lockPeriod;

  final Duration fresh;

  static const flashMinimum = 4 * 1024 * 1024;
  static const _table = (offset: 0x8000, size: 0xc00);
  static const _description = (offset: 0x10020, size: 48);
  static const _descriptionMagic = 0xabcd5432;
  static const _settingsText = 2048;
  static const _erased = 0xff;
  static const _cardRequest = (offset: 3072, text: 'CARD');

  final UsbDongles _usb;
  final FirmwareSource _source;
  final MakeFlasher _makeFlasher;

  UpdateStage stage = UpdateStage.looking;
  DongleFacts? facts;
  FirmwareRelease? release;
  String? releaseProblem;
  List<BoardPreset>? boards;
  UpdateProblem? problem;
  FlasherPhase phase = FlasherPhase.resting;
  double progress = 0;
  String? written;
  CardManager? card;
  String? cardProblem;
  String? cardNote;
  bool cardWasChecked = false;

  StreamSubscription<List<UsbDongle>>? _watching;
  List<UsbDongle> _dongles = const [];
  Flasher? _flasher;
  UsbDongle? _open;
  UsbDongle? _refused;
  UsbDongle? _seen;
  ({int offset, int size})? _board;
  Uint8List? _settings;
  CardSession? _cardSession;
  Timer? _lockTimer;
  Timer? _comebackTimer;
  bool _isOpeningCard = false;
  bool _isLoadingRelease = false;
  final _sinceRelease = Stopwatch();
  bool _isAttentive = false;
  bool _isDisposed = false;

  bool get isBusy =>
      stage == UpdateStage.loading ||
      stage == UpdateStage.writing ||
      stage == UpdateStage.finishing;

  bool get canOpenCard => makeCard != null && _first(UsbMode.running) != null;

  bool get hasNetworkOn =>
      _first(UsbMode.running) == null && _first(UsbMode.network) != null;

  bool get hasImageIn =>
      _first(UsbMode.running) == null && _first(UsbMode.image) != null;

  bool get isLoadingRelease => _isLoadingRelease;

  void start() => _watching ??= _usb.watch().listen(_onDongles);

  Stream<void> get requests => _usb.requests;

  void attend(bool isAttentive) {
    if (_isAttentive == isAttentive) return;
    _isAttentive = isAttentive;
    if (isAttentive) {
      _refreshRelease();
      _onDongles(_dongles);
    } else if (!isBusy &&
        stage != UpdateStage.opening &&
        !_isOpeningCard &&
        !(card?.isBusy ?? false)) {
      unawaited(_close());
      unawaited(_closeCard());
      _refused = null;
      problem = null;
      cardProblem = null;
      stage = _idle;
      _changed();
    }
  }

  void _refreshRelease() {
    if (release == null || _sinceRelease.elapsed >= fresh) {
      unawaited(loadRelease());
    }
  }

  Future<void> loadRelease() async {
    if (_isLoadingRelease) return;
    _isLoadingRelease = true;
    releaseProblem = null;
    _changed();
    try {
      final newest = release = await _source.latest();
      _sinceRelease
        ..reset()
        ..start();
      try {
        boards = await _source.boards(newest.version);
      } on FirmwareProblem {
        boards = null;
      }
    } on FirmwareProblem catch (problem) {
      releaseProblem = problem.message;
    } finally {
      _isLoadingRelease = false;
      _changed();
    }
  }

  void _changed() {
    if (!_isDisposed) notifyListeners();
  }

  UsbDongle? _first(UsbMode mode) =>
      _dongles.where((dongle) => dongle.mode == mode).firstOrNull;

  UpdateStage get _idle =>
      _first(UsbMode.running) != null ||
          _first(UsbMode.network) != null ||
          _first(UsbMode.image) != null
      ? UpdateStage.running
      : UpdateStage.looking;

  void _onDongles(List<UsbDongle> dongles) {
    _dongles = dongles;
    if (_refused != null && !dongles.contains(_refused)) _refused = null;
    if (stage == UpdateStage.finishing) return _continueAfterRestart();
    if (isBusy || stage == UpdateStage.opening) return;
    final flashing = _first(UsbMode.flashing);
    if (stage == UpdateStage.card) {
      if (_isOpeningCard) return;
      if (_cardSession != null) {
        if (_first(UsbMode.running) == null) {
          unawaited(_closeCard());
          cardProblem = 'The dongle was unplugged.';
          _changed();
        }
        return;
      }
      if (flashing == null) return;
    }
    if (flashing != null && !_isAttentive) return;
    if (flashing != null) {
      if (flashing != _open && flashing != _refused && flashing != _seen) {
        unawaited(_consider(flashing));
      }
      return;
    }
    if (_open != null) unawaited(_close());
    if (stage == UpdateStage.done || stage == UpdateStage.failed) return;
    stage = _idle;
    facts = null;
    _changed();
  }

  Future<void> _consider(UsbDongle dongle) async {
    _seen = dongle;
    await Future<void>.delayed(settle);
    if (_seen != dongle) return;
    _seen = null;
    if (_isDisposed || !_isAttentive || isBusy) return;
    if (stage == UpdateStage.opening || !_dongles.contains(dongle)) return;
    if (_cardSession != null || _isOpeningCard) return;
    await _connect(dongle);
  }

  Future<void> _closeCard() async {
    final session = _cardSession;
    final manager = card;
    _lockTimer?.cancel();
    _lockTimer = null;
    _cardSession = null;
    card = null;
    manager?.dispose();
    await session?.close();
  }

  Future<CardManager?> _connectCard(UsbDongle dongle) async {
    _isOpeningCard = true;
    cardProblem = null;
    _changed();
    try {
      final session = _cardSession = makeCard!(await _usb.open(dongle));
      final manager = card = CardManager(
        session,
        _source,
        pieceSize: pieceSize,
        onOutOfStep: (problem) => unawaited(_reopenCard(problem)),
      );
      _changed();
      await manager.refresh();
      return manager;
    } on UsbProblem catch (found) {
      cardProblem = '${found.title}. ${found.message}';
      return null;
    } finally {
      _isOpeningCard = false;
      _changed();
    }
  }

  Future<void> _reopenCard(String problem) async {
    if (stage != UpdateStage.card) return;
    await _closeCard();
    cardProblem = problem;
    _changed();
    await Future<void>.delayed(settle);
    if (_isDisposed || stage != UpdateStage.card || _cardSession != null) {
      return;
    }
    final dongle = _first(UsbMode.running);
    if (dongle != null && !_isOpeningCard) {
      await _connectCard(dongle);
      _watchLock();
    }
  }

  void _watchLock() {
    _lockTimer?.cancel();
    _lockTimer = Timer.periodic(lockPeriod, (_) {
      final manager = card;
      if (manager == null || !(manager.info?.isLocked ?? false)) return;
      unawaited(manager.lookAtLock());
    });
  }

  Future<void> openCard() async {
    final dongle = _first(UsbMode.running);
    if (dongle == null || makeCard == null || isBusy || _isOpeningCard) return;
    if (stage != UpdateStage.running || _cardSession != null) return;
    stage = UpdateStage.card;
    _changed();
    await _connectCard(dongle);
    _watchLock();
  }

  void retryCard() {
    cardProblem = null;
    if (_first(UsbMode.running) == null) return again();
    stage = _idle;
    unawaited(openCard());
  }

  Future<void> finishCard() async {
    final manager = card;
    if (manager == null || !await manager.finish()) return;
    await _closeCard();
    again();
  }

  void _continueAfterRestart() {
    final dongle = _first(UsbMode.running);
    if (dongle == null || _isOpeningCard || _cardSession != null) return;
    unawaited(_updateCard(dongle));
  }

  Future<void> _updateCard(UsbDongle dongle) async {
    _comebackTimer?.cancel();
    final manager = await _connectCard(dongle);
    String? note;
    if (manager == null) {
      note = cardProblem;
    } else if (manager.problem != null) {
      note = manager.problem;
    } else if (manager.info?.kind == CardKind.missing) {
      note = 'There is no SD card in the dongle.';
    } else if (manager.info?.kind == CardKind.unreadable) {
      note =
          'The SD card has no FAT32 file system. Open the SD card here to '
          'format it.';
    } else if (manager.info?.isLocked ?? true) {
      note = 'The dongle did not allow changes to the SD card.';
    } else {
      await manager.updateFiles();
      note = manager.problem;
      if (note == null) await manager.finish();
    }
    await _closeCard();
    _finish(note, wasChecked: note == null);
  }

  void _finish(String? note, {required bool wasChecked}) {
    if (stage != UpdateStage.finishing) return;
    _comebackTimer?.cancel();
    cardProblem = null;
    cardNote = note;
    cardWasChecked = wasChecked;
    stage = UpdateStage.done;
    _changed();
  }

  Future<void> _close() async {
    final flasher = _flasher;
    _flasher = null;
    _open = null;
    _board = null;
    _settings = null;
    await flasher?.close();
  }

  void _fail(UpdateProblem found) {
    problem = found;
    stage = UpdateStage.failed;
    _changed();
  }

  Future<void> _connect(UsbDongle dongle) async {
    stage = UpdateStage.opening;
    problem = null;
    facts = null;
    _changed();
    await _close();
    try {
      final flasher = _flasher = _makeFlasher(await _usb.open(dongle));
      _open = dongle;
      await flasher.connect();
      if (flasher.flashSize < flashMinimum) {
        throw const UpdateProblem(
          'The flash memory is too small',
          'The firmware needs an ESP32-S3 with at least 4 MB of flash. '
              'Nothing was written.',
        );
      }
      final board = flasher.findBoard(
        await flasher.read(_table.offset, _table.size),
      );
      final settings = board == null
          ? null
          : await flasher.read(board.offset, board.size);
      _board = board;
      _settings = settings;
      facts = DongleFacts(
        flashSize: flasher.flashSize,
        hasSettings: settings != null,
        installed: _version(
          await flasher.read(_description.offset, _description.size),
        ),
        board: settings == null ? null : _boardName(settings),
      );
      stage = UpdateStage.ready;
      _refreshRelease();
      _changed();
    } on UsbProblem catch (found) {
      await _refuse(dongle, UpdateProblem(found.title, found.message));
    } on UpdateProblem catch (found) {
      await _refuse(dongle, found);
    } on FlasherProblem catch (found) {
      await _refuse(dongle, _describe(found, isWriting: false));
    }
  }

  Future<void> _refuse(UsbDongle dongle, UpdateProblem found) async {
    await _close();
    await Future<void>.delayed(settle);
    if (_isDisposed) return;
    if (_dongles.contains(dongle)) {
      _refused = dongle;
      return _fail(found);
    }
    stage = _idle;
    _changed();
    _onDongles(_dongles);
  }

  static String? _version(Uint8List description) {
    final view = ByteData.sublistView(description);
    if (view.getUint32(0, Endian.little) != _descriptionMagic) return null;
    final text = description.sublist(16);
    final end = text.indexOf(0);
    final version = utf8.decode(
      end < 0 ? text : text.sublist(0, end),
      allowMalformed: true,
    );
    return version.isEmpty ? null : version;
  }

  static String? _boardName(Uint8List settings) {
    final end = settings.indexOf(_erased);
    final length = end < 0 ? settings.length : end;
    if (length == 0 || length > _settingsText) return null;
    try {
      final json = jsonDecode(utf8.decode(settings.sublist(0, length)));
      if (json case {'name': final String name} when name.trim().isNotEmpty) {
        return name.trim();
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  static UpdateProblem _describe(
    FlasherProblem found, {
    required bool isWriting,
  }) => switch (found.error) {
    FlasherError.wrongChip => const UpdateProblem(
      'This is not an ESP32-S3',
      'The firmware only runs on the ESP32-S3. Nothing was written.',
    ),
    FlasherError.locked => const UpdateProblem(
      'This chip is locked',
      'Its maker has turned on secure download mode, so other firmware '
          'cannot be written.',
    ),
    FlasherError.mismatch => const UpdateProblem(
      'The written data is not correct',
      'What was read back differs from the file. Try another USB port or '
          'cable, then repeat.',
    ),
    FlasherError.lost when isWriting => const UpdateProblem(
      'The connection was lost while writing',
      'The dongle does not start in this state, but it is not damaged. '
          'Bring it into flashing mode again and repeat.',
    ),
    FlasherError.lost => const UpdateProblem(
      'The dongle was unplugged',
      'Plug it in again while you hold its button.',
    ),
    _ when isWriting => UpdateProblem(
      'Writing failed',
      'Bring the dongle into flashing mode again and repeat. '
          '(${found.error.name} ${found.detail})',
    ),
    _ => const UpdateProblem(
      'The dongle does not answer',
      'Unplug it, hold its button, plug it in again, then release the '
          'button.',
    ),
  };

  Future<void> write({BoardPreset? board}) async {
    final flasher = _flasher;
    final release = this.release;
    if (stage != UpdateStage.ready || flasher == null || release == null) {
      return;
    }
    final hasSettings = facts?.hasSettings ?? false;
    if (!hasSettings && (board == null || release.boardOffset == null)) return;
    stage = UpdateStage.loading;
    progress = 0;
    phase = FlasherPhase.resting;
    _changed();
    try {
      final parts = <FlashPart>[];
      var loaded = 0;
      for (final file in release.files) {
        var data = await _source.load(release.version, file);
        if (file.offset == 0) {
          final fitted = flasher.fitBootloader(data);
          if (fitted == null) {
            throw const FirmwareProblem(
              'The bootloader of this release is damaged. Nothing was written.',
            );
          }
          data = fitted;
        }
        parts.add(FlashPart(file.name, file.offset, data));
        loaded += file.size;
        progress = loaded / release.size;
        _changed();
      }
      final request = ascii.encode(_cardRequest.text);
      if (board != null && release.boardOffset != null) {
        final settings = Uint8List(release.boardSize!)
          ..fillRange(0, release.boardSize!, _erased)
          ..setAll(0, utf8.encode(board.settings));
        if (makeCard != null) settings.setAll(_cardRequest.offset, request);
        parts.add(FlashPart('board settings', release.boardOffset!, settings));
      } else if (makeCard != null && _settings != null && _board != null) {
        final settings = Uint8List.fromList(_settings!)
          ..setAll(_cardRequest.offset, request);
        parts.add(FlashPart('board settings', _board!.offset, settings));
      }
      stage = UpdateStage.writing;
      progress = 0;
      _changed();
      await flasher.write(
        parts,
        onProgress: (phase, part, done, total) {
          final share = total == 0 ? 0.0 : done / total;
          if (phase == this.phase && (share - progress).abs() < 0.005) return;
          this.phase = phase;
          progress = share;
          _changed();
        },
      );
      phase = FlasherPhase.restarting;
      _changed();
      try {
        await flasher.restart();
      } on FlasherProblem {
        phase = FlasherPhase.resting;
      }
      _refused = _open;
      await _close();
      written = release.version;
      cardNote = null;
      cardWasChecked = false;
      if (makeCard == null) {
        stage = UpdateStage.done;
        return _changed();
      }
      stage = UpdateStage.finishing;
      _changed();
      _comebackTimer = Timer(
        comeback,
        () => _finish(
          'The dongle did not come back after the restart, so the SD card '
          'was not checked.',
          wasChecked: false,
        ),
      );
      _continueAfterRestart();
    } on FirmwareProblem catch (found) {
      stage = UpdateStage.ready;
      releaseProblem = found.message;
      _changed();
    } on FlasherProblem catch (found) {
      final dongle = _open;
      await _close();
      _refused = dongle;
      _fail(_describe(found, isWriting: true));
    }
  }

  void again() {
    if (isBusy) return;
    _refused = null;
    cardProblem = null;
    cardNote = null;
    problem = null;
    unawaited(_closeCard());
    stage = _idle;
    _changed();
    _onDongles(_dongles);
  }

  @override
  void dispose() {
    _isDisposed = true;
    _comebackTimer?.cancel();
    unawaited(_watching?.cancel());
    unawaited(_close());
    unawaited(_closeCard());
    super.dispose();
  }
}
