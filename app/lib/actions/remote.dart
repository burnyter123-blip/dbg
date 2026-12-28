import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:yaml/yaml.dart';

import 'action.dart';

final _importable = RegExp(
  r'\.(ya?ml|txt|duck|ducky|dd)$',
  caseSensitive: false,
);
final _unrelated = RegExp(
  r'(^|/)(\.|licen[cs]e|readme|requirements)',
  caseSensitive: false,
);

typedef _Found = (String path, int? size);

sealed class RemotePlace {
  const RemotePlace();
}

class RemoteFile extends RemotePlace {
  const RemoteFile(this.path, this.url, {this.size});

  final String path;
  final Uri url;
  final int? size;

  bool get isAction =>
      path.endsWith('.yaml') &&
      path.split('/').last != ActionRemote.indexName &&
      !path.split('/').any((part) => part.startsWith('.'));

  bool get mayBeAction =>
      (size ?? 0) <= ActionRemote.maxFileSize &&
      _importable.hasMatch(path) &&
      !_unrelated.hasMatch(path);
}

class RemoteFolder extends RemotePlace {
  const RemoteFolder({
    required this.name,
    required this.url,
    required this.files,
  });

  final String name;
  final String url;
  final List<RemoteFile> files;

  List<RemoteFile> get actions => [
    for (final file in files)
      if (file.isAction) file,
  ];

  List<RemoteFile> get importable => [
    for (final file in files)
      if (file.mayBeAction) file,
  ];
}

class ActionRemote {
  ActionRemote(this._client);

  final http.Client _client;

  static const indexName = 'index.yaml';
  static const maxFileSize = 512 * 1024;
  static const maxListSize = 8 * 1024 * 1024;
  static const _wait = Duration(seconds: 20);
  static const _pageSize = 100;
  static const _maxPages = 50;

  static const unreachable = ActionFormatException(
    'The address cannot be reached. Check the link and your connection.',
  );
  static const _strange = ActionFormatException(
    'The server sent a list that cannot be read.',
  );
  static const _tooMany = ActionFormatException(
    'This place has too many files to list. Add one of its folders instead.',
  );

  Future<(int, List<int>)> _get(Uri url, int limit) async {
    try {
      final response = await _client
          .send(http.Request('GET', url))
          .timeout(_wait);
      if (response.statusCode != 200) {
        unawaited(response.stream.drain<void>().catchError((_) {}));
        return (response.statusCode, const <int>[]);
      }
      final bytes = <int>[];
      final end = Completer<void>();
      final parts = response.stream.listen(
        (part) {
          bytes.addAll(part);
          if (bytes.length > limit && !end.isCompleted) {
            end.completeError(
              const ActionFormatException('The file is too large.'),
            );
          }
        },
        onError: (Object problem) {
          if (!end.isCompleted) end.completeError(problem);
        },
        onDone: () {
          if (!end.isCompleted) end.complete();
        },
      );
      try {
        await end.future.timeout(_wait);
      } finally {
        unawaited(parts.cancel());
      }
      return (200, bytes);
    } on ActionFormatException {
      rethrow;
    } on Exception {
      throw unreachable;
    }
  }

  static String problemOf(int status) => status == 404
      ? 'There is nothing at this address.'
      : 'The server answered with $status.';

  Future<List<int>> download(Uri url, {int limit = maxListSize}) async {
    final (status, bytes) = await _get(url, limit);
    if (status != 200) throw ActionFormatException(problemOf(status));
    return bytes;
  }

  Future<List<int>?> downloadIfThere(Uri url, {required int limit}) async {
    final (status, bytes) = await _get(url, limit);
    return status == 200 ? bytes : null;
  }

  Future<Object?> _json(Uri url) async {
    final bytes = await downloadIfThere(url, limit: maxListSize);
    if (bytes == null) return null;
    try {
      return jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return null;
    }
  }

  Future<Object?> _list(Uri url) async {
    final bytes = await download(url);
    try {
      return jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw _strange;
    }
  }

  static Uri _at(
    Uri url,
    Iterable<String> parts, [
    Map<String, String>? query,
  ]) => Uri(
    scheme: 'https',
    host: url.host,
    port: url.hasPort ? url.port : null,
    pathSegments: parts,
    queryParameters: query,
  );

  static T _read<T>(T Function() read) {
    try {
      return read();
    } on TypeError {
      throw _strange;
    }
  }

  static final _github = RegExp(
    r'^/([\w.-]+)/([\w.-]+?)(?:\.git)?(?:/(tree|blob|raw)/([^/]+)(/.*)?)?/?$',
  );
  static final _gitlab = RegExp(
    r'^/(.+?)(?:\.git)?(?:/-/(tree|blob|raw)/([^/]+)(/.*)?)?/?$',
  );
  static final _forgejo = RegExp(
    r'^/([\w.-]+)/([\w.-]+?)(?:\.git)?'
    r'(?:/(src|raw)/(branch|tag|commit)/([^/]+)(/.*)?)?/?$',
  );

  static String _folderOf(String? path) =>
      Uri.decodeComponent(path ?? '').replaceAll(RegExp(r'^/+|/+$'), '');

  static List<RemoteFile> _below(
    String folder,
    Iterable<_Found> files,
    Uri Function(String path) raw,
  ) => [
    for (final (path, size) in files)
      if (folder.isEmpty)
        RemoteFile(path, raw(path), size: size)
      else if (path.startsWith('$folder/'))
        RemoteFile(path.substring(folder.length + 1), raw(path), size: size),
  ];

  static String _named(String repository, String folder) =>
      folder.isEmpty ? repository : '$repository/$folder';

  Future<RemotePlace> look(String link) async {
    final url = Uri.tryParse(link.trim());
    if (url == null || url.scheme != 'https' || url.host.isEmpty) {
      throw const ActionFormatException(
        'Enter a link that begins with https://',
      );
    }
    final address =
        '${_at(url, url.pathSegments.where((part) => part.isNotEmpty))}';
    if (url.host == 'github.com') {
      final match = _github.firstMatch(url.path);
      if (match != null) return _lookAtGitHub(address, match);
    }
    if (url.host == 'gitlab.com' || url.path.contains('/-/')) {
      final match = _gitlab.firstMatch(url.path);
      if (match != null && match[1]!.contains('/')) {
        final place = await _lookAtGitLab(address, url, match);
        if (place != null) return place;
        throw ActionFormatException(problemOf(404));
      }
    }
    final forgejo = _forgejo.firstMatch(url.path);
    final isFile = _importable.hasMatch(url.path);
    if (isFile && forgejo?[3] != null) {
      return RemoteFile(
        url.pathSegments.last,
        _at(url, [
          forgejo![1]!,
          forgejo[2]!,
          'raw',
          forgejo[4]!,
          Uri.decodeComponent(forgejo[5]!),
          ..._folderOf(forgejo[6]).split('/'),
        ]),
      );
    }
    if (isFile) return RemoteFile(url.pathSegments.last, url);
    final (folder, isStrange) = await _lookAtIndex(address, url);
    if (folder != null) return folder;
    if (forgejo != null) {
      final place = await _lookAtForgejo(address, url, forgejo);
      if (place != null) return place;
    }
    final gitlab = _gitlab.firstMatch(url.path);
    if (gitlab != null && gitlab[1]!.contains('/')) {
      final place = await _lookAtGitLab(address, url, gitlab);
      if (place != null) return place;
    }
    if (isStrange) {
      throw const ActionFormatException(
        'The $indexName of this folder is not a list of actions.',
      );
    }
    return RemoteFile(url.pathSegments.lastOrNull ?? '', url);
  }

  Future<RemotePlace> _lookAtGitHub(String address, RegExpMatch match) async {
    final repository = '${match[1]}/${match[2]}';
    final branch = match[4] ?? 'HEAD';
    final folder = _folderOf(match[5]);
    Uri raw(String path) => Uri(
      scheme: 'https',
      host: 'raw.githubusercontent.com',
      pathSegments: [...repository.split('/'), branch, ...path.split('/')],
    );
    if (match[3] == 'blob' || match[3] == 'raw') {
      return RemoteFile(folder, raw(folder));
    }
    final list = await _list(
      Uri.https('api.github.com', '/repos/$repository/git/trees/$branch', {
        'recursive': '1',
      }),
    );
    final (files, isCut) = _read(() => _tree(list));
    if (isCut) throw _tooMany;
    return RemoteFolder(
      name: _named(match[2]!, folder),
      url: address,
      files: _below(folder, files, raw),
    );
  }

  static List<_Found> _blobs(Object? items) => [
    for (final item in (items! as List).cast<Map>())
      if (item['type'] == 'blob')
        (item['path']! as String, item['size'] as int?),
  ];

  static (List<_Found>, bool) _tree(Object? list) {
    final map = list! as Map;
    return (_blobs(map['tree']), map['truncated'] == true);
  }

  static Future<List<_Found>> _allPages(
    Future<(List<_Found>, bool)> Function(int page) read,
  ) async {
    final found = <_Found>[];
    for (var page = 1; page <= _maxPages; page++) {
      final (files, hasMore) = await read(page);
      found.addAll(files);
      if (!hasMore) return found;
    }
    throw _tooMany;
  }

  Future<RemotePlace?> _lookAtForgejo(
    String address,
    Uri url,
    RegExpMatch match,
  ) async {
    final repository = '${match[1]}/${match[2]}';
    final api = 'api/v1/repos/$repository';
    final about = await _json(_at(url, api.split('/')));
    if (about is! Map || about['default_branch'] is! String) return null;
    final kind = match[4] ?? 'branch';
    final reference = match[5] == null
        ? about['default_branch'] as String
        : Uri.decodeComponent(match[5]!);
    final folder = _folderOf(match[6]);
    final found = await _allPages((page) async {
      final list = await _list(
        _at(
          url,
          [...api.split('/'), 'git', 'trees', reference],
          {'recursive': 'true', 'per_page': '1000', 'page': '$page'},
        ),
      );
      final (files, isCut) = _read(() => _tree(list));
      return (files, isCut && files.isNotEmpty);
    });
    return RemoteFolder(
      name: _named(match[2]!, folder),
      url: address,
      files: _below(
        folder,
        found,
        (path) => _at(url, [
          ...repository.split('/'),
          'raw',
          kind,
          reference,
          ...path.split('/'),
        ]),
      ),
    );
  }

  Future<RemotePlace?> _lookAtGitLab(
    String address,
    Uri url,
    RegExpMatch match,
  ) async {
    final project = match[1]!;
    final api =
        'https://${url.authority}/api/v4/projects/'
        '${Uri.encodeComponent(project)}';
    final about = await _json(Uri.parse(api));
    if (about is! Map || about['path_with_namespace'] is! String) return null;
    final given = match[3] == null ? null : Uri.decodeComponent(match[3]!);
    final reference = given ?? about['default_branch'];
    if (reference is! String) {
      throw const ActionFormatException('This project has no files.');
    }
    final folder = _folderOf(match[4]);
    Uri raw(String path) => _at(url, [
      ...project.split('/'),
      '-',
      'raw',
      reference,
      ...path.split('/'),
    ]);
    if (match[2] == 'blob' || match[2] == 'raw') {
      return RemoteFile(folder.split('/').last, raw(folder));
    }
    final found = await _allPages((page) async {
      final list = await _list(
        Uri.parse('$api/repository/tree').replace(
          queryParameters: {
            'recursive': 'true',
            'per_page': '$_pageSize',
            'page': '$page',
            'ref': reference,
            if (folder.isNotEmpty) 'path': folder,
          },
        ),
      );
      return _read(() => (_blobs(list), (list! as List).length >= _pageSize));
    });
    return RemoteFolder(
      name: _named(project.split('/').last, folder),
      url: address,
      files: _below(folder, found, raw),
    );
  }

  Future<(RemoteFolder?, bool)> _lookAtIndex(String address, Uri url) async {
    final parts = [
      for (final part in url.pathSegments)
        if (part.isNotEmpty) part,
    ];
    final bytes = await downloadIfThere(
      _at(url, [...parts, indexName]),
      limit: maxFileSize,
    );
    if (bytes == null) return (null, false);
    final Object? index;
    try {
      index = loadYaml(utf8.decode(bytes));
    } on FormatException {
      return (null, true);
    }
    if (index is! YamlMap) return (null, true);
    const place = 'The $indexName of this folder';
    for (final key in index.keys) {
      if (key != 'name' && key != 'actions') {
        throw ActionFormatException('$place has an unknown entry "$key".');
      }
    }
    final name = index['name'];
    final actions = index['actions'];
    if (name is! String?) {
      throw const ActionFormatException('$place needs a text as "name".');
    }
    if (actions is! YamlList || actions.any((path) => path is! String)) {
      throw const ActionFormatException(
        '$place needs a list of paths as "actions".',
      );
    }
    final paths = actions.cast<String>();
    for (final path in paths) {
      if (!path.endsWith('.yaml') || !isSafePath(path)) {
        throw ActionFormatException(
          '$place names "$path", which is not the path of a .yaml file '
          'below it.',
        );
      }
    }
    if (paths.toSet().length != paths.length) {
      throw const ActionFormatException('$place names a file twice.');
    }
    return (
      RemoteFolder(
        name: name ?? [url.host, ...parts].join('/'),
        url: address,
        files: [
          for (final path in paths)
            RemoteFile(path, _at(url, [...parts, ...path.split('/')])),
        ],
      ),
      false,
    );
  }

  static final _unsafe = RegExp(r'[\\<>:"|?*\x00-\x1f\x7f]');

  static bool isSafePath(String path) =>
      path.length <= 200 &&
      !_unsafe.hasMatch(path) &&
      path
          .split('/')
          .every((part) => part.isNotEmpty && part != '.' && part != '..');
}
