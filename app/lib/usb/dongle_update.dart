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
  card,
  opening,
  ready,
  switching,
  loading,
  writing,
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
  });

  final MakeCard? makeCard;

  final Duration settle;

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
  bool cardIsDone = false;

  StreamSubscription<List<UsbDongle>>? _watching;
  List<UsbDongle> _dongles = const [];
  Flasher? _flasher;
  UsbDongle? _open;
  UsbDongle? _refused;
  ({int offset, int size})? _board;
  Uint8List? _settings;
  CardSession? _cardSession;
  UsbDongle? _refusedCard;
  bool _isOpeningCard = false;
  bool _isLoadingRelease = false;
  bool _isAttentive = false;
  bool _isDisposed = false;

  bool get isBusy =>
      stage == UpdateStage.loading ||
      stage == UpdateStage.writing ||
      stage == UpdateStage.switching;

  bool get canOpenCard => makeCard != null && _settings != null;

  bool get isLoadingRelease => _isLoadingRelease;

  void start() => _watching ??= _usb.watch().listen(_onDongles);

  Stream<void> get requests => _usb.requests;

  void attend(bool isAttentive) {
    if (_isAttentive == isAttentive) return;
    _isAttentive = isAttentive;
    if (isAttentive) {
      if (release == null) unawaited(loadRelease());
      _onDongles(_dongles);
    } else if (!isBusy &&
        stage != UpdateStage.opening &&
        !(card?.isBusy ?? false)) {
      unawaited(_close());
      unawaited(_closeCard());
      _refused = null;
      problem = null;
      stage = _idle;
      _changed();
    }
  }

  Future<void> loadRelease() async {
    if (_isLoadingRelease) return;
    _isLoadingRelease = true;
    releaseProblem = null;
    _changed();
    try {
      release = await _source.latest();
      try {
        boards = await _source.boards();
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

  UpdateStage get _idle => _first(UsbMode.running) != null
      ? UpdateStage.running
      : _first(UsbMode.card) != null
      ? UpdateStage.card
      : UpdateStage.looking;

  void _onDongles(List<UsbDongle> dongles) {
    _dongles = dongles;
    if (_refused != null && !dongles.contains(_refused)) _refused = null;
    if (_refusedCard != null && !dongles.contains(_refusedCard)) {
      _refusedCard = null;
    }
    if (isBusy || stage == UpdateStage.opening) return;
    _watchCard();
    final flashing = _first(UsbMode.flashing);
    if (flashing != null && (!_isAttentive || _awaitsCard)) return;
    if (flashing != null) {
      if (flashing != _open && flashing != _refused && flashing != _seen) {
        unawaited(_consider(flashing));
      }
      return;
    }
    if (_open != null) unawaited(_close());
    if (stage == UpdateStage.done || stage == UpdateStage.failed) return;
    if (stage == UpdateStage.card &&
        (_awaitsCard ||
            card != null ||
            _isOpeningCard ||
            cardIsDone ||
            cardProblem != null)) {
      return;
    }
    stage = _idle;
    facts = null;
    _changed();
  }

  bool _awaitsCard = false;
  UsbDongle? _seen;

  Future<void> _consider(UsbDongle dongle) async {
    _seen = dongle;
    await Future<void>.delayed(settle);
    if (_seen != dongle) return;
    _seen = null;
    if (_isDisposed || !_isAttentive || isBusy) return;
    if (stage == UpdateStage.opening || !_dongles.contains(dongle)) return;
    await _connect(dongle);
  }

  void _watchCard() {
    final dongle = _first(UsbMode.card);
    if (dongle == null) {
      if (_cardSession != null && !_isOpeningCard) {
        unawaited(_closeCard());
        if (stage == UpdateStage.card && !cardIsDone) {
          cardProblem ??= 'The dongle was unplugged.';
        }
        _changed();
      }
      return;
    }
    _awaitsCard = false;
    if (!_isAttentive || makeCard == null || _isOpeningCard) return;
    if (_cardSession != null || dongle == _refusedCard || cardIsDone) return;
    unawaited(_connectCard(dongle));
  }

  Future<void> _closeCard() async {
    final session = _cardSession;
    final manager = card;
    _cardSession = null;
    card = null;
    manager?.dispose();
    await session?.close();
  }

  Future<void> _connectCard(UsbDongle dongle) async {
    _isOpeningCard = true;
    stage = UpdateStage.card;
    cardIsDone = false;
    _changed();
    try {
      final session = _cardSession = makeCard!(await _usb.open(dongle));
      final manager = card = CardManager(
        session,
        _source,
        onOutOfStep: (problem) => unawaited(_reopenCard(problem)),
      );
      cardProblem = null;
      _changed();
      await manager.refresh();
    } on UsbProblem catch (found) {
      _refusedCard = dongle;
      cardProblem = '${found.title}. ${found.message}';
    } finally {
      _isOpeningCard = false;
      _changed();
    }
  }

  Future<void> _reopenCard(String problem) async {
    await _closeCard();
    cardProblem = problem;
    _changed();
    await Future<void>.delayed(settle);
    if (!_isDisposed) _onDongles(_dongles);
  }

  void retryCard() {
    _refusedCard = null;
    cardProblem = null;
    _changed();
    _onDongles(_dongles);
  }

  Future<void> finishCard() async {
    final manager = card;
    if (manager == null || !await manager.finish()) return;
    cardIsDone = true;
    await _closeCard();
    _changed();
  }

  Future<void> openCard() async {
    final flasher = _flasher;
    final board = _board;
    final settings = _settings;
    if (stage != UpdateStage.ready || flasher == null || board == null) return;
    if (settings == null || makeCard == null) return;
    stage = UpdateStage.switching;
    cardProblem = null;
    cardIsDone = false;
    _changed();
    try {
      final asked = Uint8List.fromList(settings)
        ..setAll(_cardRequest.offset, ascii.encode(_cardRequest.text));
      await flasher.write([FlashPart('card request', board.offset, asked)]);
      try {
        await flasher.restart();
      } on FlasherProblem {
        phase = FlasherPhase.resting;
      }
      _refused = _open;
      await _close();
      _awaitsCard = true;
      stage = UpdateStage.card;
      _changed();
    } on FlasherProblem catch (found) {
      final dongle = _open;
      await _close();
      _refused = dongle;
      _fail(_describe(found, isWriting: true));
    }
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
        var data = await _source.load(file);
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
      if (board != null && release.boardOffset != null) {
        final settings = Uint8List(release.boardSize!)
          ..fillRange(0, release.boardSize!, _erased)
          ..setAll(0, utf8.encode(board.settings));
        parts.add(FlashPart('board settings', release.boardOffset!, settings));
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
      stage = UpdateStage.done;
      _changed();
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
    _refusedCard = null;
    _awaitsCard = false;
    cardIsDone = false;
    cardProblem = null;
    problem = null;
    stage = _idle;
    _changed();
    _onDongles(_dongles);
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(_watching?.cancel());
    unawaited(_close());
    unawaited(_closeCard());
    super.dispose();
  }
}
