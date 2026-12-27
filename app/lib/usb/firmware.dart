import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

const flashPage = 'https://burnyter123-blip.github.io/dbg/flash';

const firmwareFiles =
    'https://github.com/burnyter123-blip/dbg/releases';

class FirmwareProblem implements Exception {
  const FirmwareProblem(this.message);

  final String message;

  @override
  String toString() => message;
}

class FirmwareFile {
  const FirmwareFile(this.name, this.offset, this.size, this.sha256);

  final String name;
  final int offset;
  final int size;
  final String sha256;
}

class BoardPreset {
  const BoardPreset(this.name, this.settings, {required this.isTested});

  final String name;
  final String settings;
  final bool isTested;

  static const _longest = 2048;

  static List<BoardPreset> parse(String text) {
    const damaged = FirmwareProblem('The list of the boards is damaged.');
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw damaged;
    }
    if (json case {
      'boards': final List<Object?> boards,
    } when boards.isNotEmpty) {
      return [
        for (final entry in boards)
          if (entry
              case {
                'tested': final bool isTested,
                'board': final Map<String, Object?> board,
              }
              when board['name'] is String &&
                  utf8.encode(jsonEncode(board)).length <= _longest)
            BoardPreset(
              board['name']! as String,
              jsonEncode(board),
              isTested: isTested,
            )
          else
            throw damaged,
      ];
    }
    throw damaged;
  }
}

class FirmwareRelease {
  const FirmwareRelease(
    this.version,
    this.files, {
    this.boardOffset,
    this.boardSize,
  });

  final String version;
  final List<FirmwareFile> files;
  final int? boardOffset;
  final int? boardSize;

  int get size => files.fold(0, (sum, file) => sum + file.size);

  static const _chip = 'esp32s3';
  static final _name = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');
  static final _hash = RegExp(r'^[0-9a-f]{64}$');
  static const _largest = 8 * 1024 * 1024;

  static FirmwareRelease parse(String text) {
    const damaged = FirmwareProblem('The list of the release is damaged.');
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw damaged;
    }
    if (json case {
      'version': final String version,
      'chip': _chip,
      'parts': final List<Object?> parts,
    } when parts.isNotEmpty && _name.hasMatch(version)) {
      final files = <FirmwareFile>[];
      for (final part in parts) {
        if (part
            case {
              'file': final String name,
              'offset': final int offset,
              'size': final int size,
              'sha256': final String sha256,
            }
            when _name.hasMatch(name) &&
                _hash.hasMatch(sha256) &&
                offset >= 0 &&
                offset % 4096 == 0 &&
                size > 0 &&
                size <= _largest) {
          files.add(FirmwareFile(name, offset, size, sha256));
        } else {
          throw damaged;
        }
      }
      final place = switch (json) {
        {'board': {'offset': final int offset, 'size': final int size}}
            when offset > 0 && offset % 4096 == 0 && size == 4096 =>
          (offset, size),
        _ => null,
      };
      return FirmwareRelease(
        version,
        files,
        boardOffset: place?.$1,
        boardSize: place?.$2,
      );
    }
    throw damaged;
  }
}

class ReleaseCardFile {
  const ReleaseCardFile(this.path, this.file, this.size, this.sha256);

  final String path;
  final String file;
  final int size;
  final String sha256;

  static final _path = RegExp(
    r'^[A-Za-z0-9_-][A-Za-z0-9._-]*(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*$',
  );
  static const _largest = 0xffffffff;

  static List<ReleaseCardFile> parse(String text) {
    const damaged = FirmwareProblem(
      'The list of the files for the SD card is damaged.',
    );
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw damaged;
    }
    if (json case {'files': final List<Object?> files} when files.isNotEmpty) {
      return [
        for (final entry in files)
          if (entry
              case {
                'path': final String path,
                'file': final String file,
                'size': final int size,
                'sha256': final String sha256,
              }
              when _path.hasMatch(path) &&
                  path.length <= 64 &&
                  !path.split('/').any((part) => part.endsWith('.')) &&
                  FirmwareRelease._name.hasMatch(file) &&
                  FirmwareRelease._hash.hasMatch(sha256) &&
                  size >= 0 &&
                  size <= _largest)
            ReleaseCardFile(path, file, size, sha256)
          else
            throw damaged,
      ];
    }
    throw damaged;
  }
}

class FirmwareSource {
  FirmwareSource(this._client, {this.base = firmwareFiles});

  static const _time = Duration(seconds: 60);
  static const _listLimit = 64 * 1024;

  final http.Client _client;
  final String base;

  static const _newest = 'latest/download';

  static String _of(String version) => 'download/v$version';

  Future<Uint8List> _get(String release, String name, int limit) async {
    final http.StreamedResponse response;
    try {
      response = await _client
          .send(http.Request('GET', Uri.parse('$base/$release/$name')))
          .timeout(_time);
    } on Exception {
      throw const FirmwareProblem(
        'The release cannot be reached. Check the internet connection.',
      );
    }
    if (response.statusCode == 404) {
      throw const FirmwareProblem('There is no release with firmware yet.');
    }
    if (response.statusCode != 200) {
      throw FirmwareProblem(
        'The server of the release answered with ${response.statusCode}.',
      );
    }
    final bytes = BytesBuilder(copy: false);
    try {
      await for (final chunk in response.stream.timeout(_time)) {
        bytes.add(chunk);
        if (bytes.length > limit) {
          throw FirmwareProblem('$name of the release is too large.');
        }
      }
    } on FirmwareProblem {
      rethrow;
    } on Exception {
      throw const FirmwareProblem(
        'The connection ended while the firmware was loading.',
      );
    }
    return bytes.takeBytes();
  }

  Future<List<BoardPreset>> boards(String version) async => BoardPreset.parse(
    utf8.decode(
      await _get(_of(version), 'boards.json', _listLimit),
      allowMalformed: true,
    ),
  );

  Future<List<ReleaseCardFile>> cardFiles(String version) async =>
      ReleaseCardFile.parse(
        utf8.decode(
          await _get(_of(version), 'card.json', _listLimit),
          allowMalformed: true,
        ),
      );

  Future<Stream<List<int>>> open(String version, String name) async {
    final release = _of(version);
    final http.StreamedResponse response;
    try {
      response = await _client
          .send(http.Request('GET', Uri.parse('$base/$release/$name')))
          .timeout(_time);
    } on Exception {
      throw const FirmwareProblem(
        'The release cannot be reached. Check the internet connection.',
      );
    }
    if (response.statusCode != 200) {
      throw FirmwareProblem(
        '$name could not be loaded from the release '
        '(answer ${response.statusCode}).',
      );
    }
    return response.stream.timeout(_time);
  }

  Future<FirmwareRelease> latest() async => FirmwareRelease.parse(
    utf8.decode(
      await _get(_newest, 'firmware.json', _listLimit),
      allowMalformed: true,
    ),
  );

  Future<Uint8List> load(String version, FirmwareFile file) async {
    final data = await _get(_of(version), file.name, file.size);
    if (data.length != file.size ||
        sha256.convert(data).toString() != file.sha256) {
      throw FirmwareProblem(
        '${file.name} of the release arrived damaged. Try again.',
      );
    }
    return data;
  }
}
