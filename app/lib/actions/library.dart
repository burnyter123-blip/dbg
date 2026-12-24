import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'action.dart';
import 'ducky.dart';

/// A file on the internet that may be an action.
class RemoteFile {
  const RemoteFile(this.path, this.url);

  /// Within its repository.
  final String path;
  final Uri url;
}

/// The actions of the app and those of the operator, which are files in
/// [directory].
class ActionLibrary extends ChangeNotifier {
  ActionLibrary(this._client);

  final http.Client _client;
  Directory? _directory;
  List<PcAction> builtIn = const [];
  List<PcAction> own = const [];

  /// Files that are there but cannot be read, with the reason.
  Map<String, String> broken = const {};

  static const _assets = 'assets/actions/';
  static const _maxSize = 512 * 1024;

  Future<void> load(Directory directory) async {
    _directory = directory;
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    builtIn = [
      for (final path in manifest.listAssets())
        if (path.startsWith(_assets))
          PcAction.parse(
            await rootBundle.loadString(path),
            id: 'app/${_withoutEnding(path)}',
            isBuiltIn: true,
          ),
    ]..sort(_byName);
    _readOwn();
  }

  static int _byName(PcAction left, PcAction right) =>
      left.name.toLowerCase().compareTo(right.name.toLowerCase());

  static String _withoutEnding(String path) =>
      path.split('/').last.replaceFirst(RegExp(r'\.\w+$'), '');

  void _readOwn() {
    final directory = _directory!;
    final actions = <PcAction>[];
    final problems = <String, String>{};
    if (directory.existsSync()) {
      for (final file in directory.listSync().whereType<File>()) {
        final name = file.uri.pathSegments.last;
        if (!name.endsWith('.yaml')) continue;
        try {
          actions.add(
            PcAction.parse(file.readAsStringSync(), id: _withoutEnding(name)),
          );
        } on ActionFormatException catch (problem) {
          problems[_withoutEnding(name)] = problem.message;
        }
      }
    }
    own = actions..sort(_byName);
    broken = problems;
    notifyListeners();
  }

  PcAction? find(String id) =>
      [...own, ...builtIn].where((action) => action.id == id).firstOrNull;

  File _file(String id) => File('${_directory!.path}/$id.yaml');

  /// Also for a file that cannot be read as an action.
  String sourceOf(String id) =>
      find(id)?.source ?? _file(id).readAsStringSync();

  /// Saves a new action, or a changed one under its [id].
  PcAction save(String source, {String? id}) {
    final name = PcAction.parse(source, id: '').name;
    final base = name
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final short = base.isEmpty
        ? 'action'
        : base.substring(0, base.length.clamp(0, 48));
    var free = short;
    for (var number = 2; id == null && _file(free).existsSync(); number++) {
      free = '$short-$number';
    }
    final file = _file(id ?? free);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(source);
    _readOwn();
    return find(id ?? free)!;
  }

  void delete(String id) {
    _file(id).deleteSync();
    _readOwn();
  }

  /// The text of an action from a file in either format.
  static String convert(String text, {required String fileName}) {
    final isAction = RegExp(r'^steps\s*:', multiLine: true).hasMatch(text);
    if (!isAction && looksLikeDucky(text)) {
      return actionFromDucky(
        text,
        name: _withoutEnding(fileName).replaceAll(RegExp('[_-]+'), ' '),
      );
    }
    return text;
  }

  /// Adds a file. Fails with [ActionFormatException].
  PcAction import(List<int> bytes, {required String fileName}) {
    if (bytes.length > _maxSize) {
      throw const ActionFormatException('The file is too large for an action.');
    }
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw const ActionFormatException('The file is not text.');
    }
    return save(convert(text, fileName: fileName));
  }

  PcAction importFile(String path, {required String name}) =>
      import(File(path).readAsBytesSync(), fileName: name);

  Future<List<int>> download(Uri url) async {
    final request = http.Request('GET', url);
    final http.StreamedResponse response;
    try {
      response = await _client
          .send(request)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw ActionFormatException(
          response.statusCode == 404
              ? 'There is nothing at this address.'
              : 'The server answered with ${response.statusCode}.',
        );
      }
      final bytes = <int>[];
      await for (final part in response.stream.timeout(
        const Duration(seconds: 20),
      )) {
        bytes.addAll(part);
        // The list of a large repository is longer than an action.
        if (bytes.length > 16 * _maxSize) {
          throw const ActionFormatException('The file is too large.');
        }
      }
      return bytes;
    } on ActionFormatException {
      rethrow;
    } on Exception {
      throw const ActionFormatException(
        'The address cannot be reached. Check the link and your connection.',
      );
    }
  }

  static final _github = RegExp(
    r'^/([\w.-]+)/([\w.-]+?)(?:\.git)?(?:/(tree|blob|raw)/([^/]+)(/.*)?)?/?$',
  );

  /// What a link leads to: one file, or the actions of a GitHub repository.
  Future<List<RemoteFile>> look(String link) async {
    final url = Uri.tryParse(link.trim());
    if (url == null || url.scheme != 'https' || url.host.isEmpty) {
      throw const ActionFormatException(
        'Enter a link that begins with https://',
      );
    }
    final match = url.host == 'github.com'
        ? _github.firstMatch(url.path)
        : null;
    if (match == null) {
      return [RemoteFile(url.pathSegments.lastOrNull ?? '', url)];
    }
    final repository = '${match[1]}/${match[2]}';
    final branch = match[4] ?? 'HEAD';
    final folder = Uri.decodeComponent(
      match[5] ?? '',
    ).replaceAll(RegExp(r'^/|/$'), '');
    Uri raw(String path) => Uri(
      scheme: 'https',
      host: 'raw.githubusercontent.com',
      pathSegments: [...repository.split('/'), branch, ...path.split('/')],
    );
    if (match[3] == 'blob' || match[3] == 'raw') {
      return [RemoteFile(folder, raw(folder))];
    }
    final list =
        jsonDecode(
              utf8.decode(
                await download(
                  Uri.https(
                    'api.github.com',
                    '/repos/$repository/git/trees/$branch',
                    {'recursive': '1'},
                  ),
                ),
              ),
            )
            as Map<String, Object?>;
    final files = [
      for (final item in (list['tree']! as List).cast<Map<String, Object?>>())
        if (item['type'] == 'blob' &&
            (item['size']! as int) <= _maxSize &&
            (folder.isEmpty || '${item['path']}'.startsWith('$folder/')) &&
            RegExp(
              r'\.(ya?ml|txt|duck|ducky|dd)$',
              caseSensitive: false,
            ).hasMatch('${item['path']}') &&
            !RegExp(
              r'(^|/)(\.|licen[cs]e|readme|requirements)',
              caseSensitive: false,
            ).hasMatch('${item['path']}'))
          RemoteFile('${item['path']}', raw('${item['path']}')),
    ];
    if (files.isEmpty) {
      throw const ActionFormatException('There are no actions in this place.');
    }
    return files;
  }
}
