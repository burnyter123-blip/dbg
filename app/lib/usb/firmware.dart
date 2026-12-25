import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

const flashPage = 'https://burnyter123-blip.github.io/dbg/flash';

const firmwareFiles =
    'https://github.com/burnyter123-blip/dbg/releases/latest/download';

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

class FirmwareRelease {
  const FirmwareRelease(this.version, this.files);

  final String version;
  final List<FirmwareFile> files;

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
    } when parts.isNotEmpty) {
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
      return FirmwareRelease(version, files);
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

  Future<Uint8List> _get(String name, int limit) async {
    final http.StreamedResponse response;
    try {
      response = await _client
          .send(http.Request('GET', Uri.parse('$base/$name')))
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

  Future<FirmwareRelease> latest() async => FirmwareRelease.parse(
    utf8.decode(await _get('firmware.json', _listLimit), allowMalformed: true),
  );

  Future<Uint8List> load(FirmwareFile file) async {
    final data = await _get(file.name, file.size);
    if (data.length != file.size ||
        sha256.convert(data).toString() != file.sha256) {
      throw FirmwareProblem(
        '${file.name} of the release arrived damaged. Try again.',
      );
    }
    return data;
  }
}
