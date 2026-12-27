import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'card_session.dart';
import 'firmware.dart';

class CardImage {
  const CardImage(this.name, this.size, {this.pieces = const []});

  final String name;
  final int size;
  final List<String> pieces;

  bool get isDisc => name.toLowerCase().endsWith('.iso');
}

class CardManager extends ChangeNotifier {
  CardManager(
    this._session,
    this._source, {
    required this.onOutOfStep,
    this.pieceSize = 1 << 30,
  });

  static const images = 'images';
  static const _stemRoom = 32;
  static const _mostPieces = 64;
  static final _unfit = RegExp('[^A-Za-z0-9_-]+');
  static final _piece = RegExp(r'^(.+\.(?:img|iso))\.([1-9][0-9]?)$');

  final int pieceSize;

  final CardSession _session;
  final FirmwareSource _source;
  final void Function(String problem) onOutOfStep;

  CardInfo? info;
  List<CardImage> found = const [];
  List<String> others = const [];
  int? differing;
  int? releaseFiles;
  String? activity;
  double? progress;
  String? problem;
  bool isFinished = false;
  bool _isDisposed = false;
  bool _isLooking = false;

  bool get isBusy => activity != null;

  void _changed() {
    if (!_isDisposed) notifyListeners();
  }

  static String imageName(String name) {
    final dot = name.lastIndexOf('.');
    final ending = dot < 0 ? '' : name.substring(dot).toLowerCase();
    var stem = (dot < 0 ? name : name.substring(0, dot)).replaceAll(
      _unfit,
      '-',
    );
    while (stem.startsWith('-')) {
      stem = stem.substring(1);
    }
    if (stem.length > _stemRoom) stem = stem.substring(0, _stemRoom);
    while (stem.endsWith('-')) {
      stem = stem.substring(0, stem.length - 1);
    }
    if (stem.isEmpty || stem == 'tools') stem = 'image';
    return '$stem$ending';
  }

  static bool isImage(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.img') || lower.endsWith('.iso');
  }

  Future<bool> _do(String what, Future<void> Function() work) async {
    if (isBusy || isFinished) return false;
    activity = what;
    progress = null;
    problem = null;
    _changed();
    try {
      await work();
      return true;
    } on CardProblem catch (found) {
      problem = switch (found.error) {
        CardError.lost => 'The dongle was unplugged.',
        CardError.silent =>
          'The dongle does not answer. Unplug it and start again.',
        _ => found.message.isEmpty ? 'The dongle refused it.' : found.message,
      };
      if (_session.isOutOfStep) onOutOfStep(problem!);
      return false;
    } on FirmwareProblem catch (found) {
      problem = found.message;
      return false;
    } on FileSystemException {
      problem = 'The file could not be read.';
      return false;
    } finally {
      activity = null;
      progress = null;
      _changed();
    }
  }

  void _show(String what, [double? share]) {
    activity = what;
    progress = share;
    _changed();
  }

  Future<void> _read() async {
    final info = this.info = await _session.info();
    if (info.isLocked) {
      try {
        await _session.list('');
      } on CardProblem catch (refusal) {
        if (refusal.error != CardError.refused) rethrow;
      }
    }
    if (info.isLocked || info.kind != CardKind.ready || !info.canList) {
      found = const [];
      others = const [];
      return;
    }
    final top = await _session.list('');
    others = [
      for (final entry in top)
        if (!const {'drive', 'images', 'layouts', 'tools'}.contains(entry.name))
          entry.name,
    ];
    found = top.any((entry) => entry.name == images && entry.isDirectory)
        ? _grouped(await _session.list(images))
        : const [];
  }

  static List<CardImage> _grouped(List<CardEntry> entries) {
    final sizes = <String, int>{};
    final pieces = <String, List<String>>{};
    for (final entry in entries) {
      if (entry.isDirectory) continue;
      final name = _piece.firstMatch(entry.name)?.group(1) ?? entry.name;
      sizes[name] = (sizes[name] ?? 0) + entry.size;
      if (name != entry.name) (pieces[name] ??= []).add(entry.name);
    }
    return [
      for (final MapEntry(key: name, value: size) in sizes.entries)
        CardImage(name, size, pieces: pieces[name] ?? const []),
    ];
  }

  Future<void> refresh() => _do('Reading the card', _read);

  Future<void> lookAtLock() async {
    if (isBusy || isFinished || _isLooking) return;
    _isLooking = true;
    try {
      final now = await _session.info();
      if (!now.isLocked) await refresh();
    } on CardProblem {
      await refresh();
    } finally {
      _isLooking = false;
    }
  }

  Future<void> updateFiles() => _do(
    'Loading the list of the release',
    () async {
      final version = (await _source.latest()).version;
      final files = await _source.cardFiles(version);
      final total = files.fold(0, (sum, file) => sum + file.size);
      final different = <ReleaseCardFile>[];
      var compared = 0;
      for (final file in files) {
        final present = await _session.hash(
          file.path,
          file.size,
          onProgress: (bytes) => _show(
            'Comparing ${file.file}',
            total == 0 ? null : (compared + bytes.clamp(0, file.size)) / total,
          ),
        );
        if (present?.size != file.size || present?.sha256 != file.sha256) {
          different.add(file);
        }
        compared += file.size;
      }
      releaseFiles = files.length;
      differing = different.length;
      different.sort((a, b) => a.size.compareTo(b.size));
      final toWrite = different.fold(0, (sum, file) => sum + file.size);
      var written = 0;
      for (final file in different) {
        _show('Writing ${file.file}', toWrite == 0 ? null : written / toWrite);
        await _session.write(
          file.path,
          file.size,
          file.sha256,
          await _source.open(version, file.file),
          onProgress: (bytes) => _show(
            bytes < file.size
                ? 'Writing ${file.file}'
                : 'Checking ${file.file}',
            (written + bytes.clamp(0, file.size)) / toWrite,
          ),
        );
        written += file.size;
        differing = differing! - 1;
      }
      await _read();
    },
  );

  Future<void> addImage(String name, String path) =>
      _do('Reading $name', () async {
        final file = File(path);
        final size = await file.length();
        final stored = imageName(name);
        final count = size == 0 ? 1 : (size + pieceSize - 1) ~/ pieceSize;
        if (count > _mostPieces) {
          throw const CardProblem(
            CardError.misused,
            'The image is too large for the dongle.',
          );
        }
        final before = found.where((image) => image.name == stored);
        final room =
            (info?.free ?? size) +
            before.fold(0, (sum, image) => sum + image.size);
        if (size > room) {
          throw const CardProblem(
            CardError.misused,
            'The SD card has too little free space for this image.',
          );
        }
        for (final old in before) {
          for (final piece in [...old.pieces, old.name]) {
            await _session.remove('$images/$piece');
          }
        }
        final written = <String>[];
        var done = 0;
        try {
          for (var piece = count - 1; piece >= 0; piece--) {
            final start = piece * pieceSize;
            final end = size < start + pieceSize ? size : start + pieceSize;
            final length = end - start;
            var read = 0;
            _show('Reading $name', size == 0 ? null : done / size);
            final digest = await sha256
                .bind(
                  file.openRead(start, end).map((chunk) {
                    read += chunk.length;
                    if (read % (8 << 20) < chunk.length) {
                      _show('Reading $name', (done + read / 2) / size);
                    }
                    return chunk;
                  }),
                )
                .first;
            final target = '$images/${piece == 0 ? stored : '$stored.$piece'}';
            written.add(target);
            final earlier = done;
            await _session.write(
              target,
              length,
              digest.toString(),
              file.openRead(start, end),
              onProgress: (bytes) => _show(
                bytes < length ? 'Writing $name' : 'Checking $name',
                size == 0
                    ? null
                    : (earlier + (length + bytes.clamp(0, length)) / 2) / size,
              ),
            );
            done += length;
          }
        } on CardProblem catch (problem) {
          if (problem.error == CardError.refused && !_session.isOutOfStep) {
            for (final target in written) {
              try {
                await _session.remove(target);
              } on CardProblem {
                break;
              }
            }
          }
          rethrow;
        }
        await _read();
      });

  Future<void> removeImage(String name) => _do('Removing $name', () async {
    final pieces = [
      for (final image in found)
        if (image.name == name) ...image.pieces,
    ];
    for (final piece in pieces.reversed) {
      await _session.remove('$images/$piece');
    }
    await _session.remove('$images/$name');
    await _read();
  });

  Future<void> format() => _do('Formatting the card', () async {
    await _session.format();
    differing = null;
    await _read();
  });

  Future<bool> finish() async {
    final done = await _do('Restarting the dongle', _session.finish);
    if (done) {
      isFinished = true;
      _changed();
    }
    return done;
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
