import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'card_session.dart';
import 'firmware.dart';

class CardImage {
  const CardImage(this.name, this.size);

  final String name;
  final int size;

  bool get canStart => name.toLowerCase().endsWith('.img');
}

class CardManager extends ChangeNotifier {
  CardManager(this._session, this._source, {required this.onOutOfStep});

  static const images = 'images';
  static const _nameRoom = 64 - images.length - 1;
  static final _unfit = RegExp('[^A-Za-z0-9._-]+');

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
    var fit = name.replaceAll(_unfit, '-');
    while (fit.startsWith('.') || fit.startsWith('-')) {
      fit = fit.substring(1);
    }
    final dot = fit.lastIndexOf('.');
    final ending = dot > 0 ? fit.substring(dot) : '';
    var stem = dot > 0 ? fit.substring(0, dot) : fit;
    if (stem.length + ending.length > _nameRoom) {
      stem = stem.substring(0, _nameRoom - ending.length);
    }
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
        ? [
            for (final entry in await _session.list(images))
              if (!entry.isDirectory) CardImage(entry.name, entry.size),
          ]
        : const [];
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
      final files = await _source.cardFiles();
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
          await _source.open(file.file),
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
        if (size > 0xffffffff) {
          throw const CardProblem(
            CardError.misused,
            'The card cannot hold files of 4 GB or more.',
          );
        }
        var read = 0;
        final digest = await sha256
            .bind(
              file.openRead().map((chunk) {
                read += chunk.length;
                if (read % (8 << 20) < chunk.length) {
                  _show('Reading $name', size == 0 ? null : read / size);
                }
                return chunk;
              }),
            )
            .first;
        final target = '$images/${imageName(name)}';
        _show('Writing $name', 0);
        await _session.write(
          target,
          size,
          digest.toString(),
          file.openRead(),
          onProgress: (bytes) => _show(
            bytes < size ? 'Writing $name' : 'Checking $name',
            size == 0 ? null : bytes.clamp(0, size) / size,
          ),
        );
        await _read();
      });

  Future<void> removeImage(String name) => _do('Removing $name', () async {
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
