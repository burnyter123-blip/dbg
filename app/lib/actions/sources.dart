import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'action.dart';
import 'remote.dart';
import 'risks.dart';

class ActionSource {
  ActionSource({
    required this.id,
    required this.name,
    required this.url,
    required this.fetched,
    required this.hashes,
    required this.actions,
    required this.broken,
  });

  final String id;
  final String name;
  final String url;
  final DateTime? fetched;
  final Map<String, String> hashes;
  final List<PcAction> actions;
  final Map<String, String> broken;

  static const _about = 'source.json';
  static const _files = 'files';
  static const unfinished = '.new';

  String get _prefix => 'source/$id/';

  bool holds(PcAction action) => action.id.startsWith(_prefix);

  String pathOf(PcAction action) =>
      '${action.id.substring(_prefix.length)}.yaml';

  static ActionSource read(Directory directory) {
    final id = directory.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
    final String name;
    final String url;
    final DateTime fetched;
    final Map<String, String> hashes;
    final Map<String, String> refused;
    try {
      final about =
          jsonDecode(File('${directory.path}/$_about').readAsStringSync())
              as Map<String, Object?>;
      name = about['name']! as String;
      url = about['url']! as String;
      fetched = DateTime.parse(about['fetched']! as String);
      hashes = Map.of((about['files']! as Map).cast<String, String>());
      refused = Map.of((about['refused']! as Map).cast<String, String>());
    } on Exception {
      return _unreadable(id);
    } on TypeError {
      return _unreadable(id);
    }
    final actions = <PcAction>[];
    final broken = {...refused};
    for (final path in hashes.keys) {
      final file = File('${directory.path}/$_files/$path');
      try {
        actions.add(
          PcAction.parse(
            utf8.decode(file.readAsBytesSync()),
            id: 'source/$id/${path.substring(0, path.length - 5)}',
          ),
        );
      } on ActionFormatException catch (problem) {
        broken[path] = problem.message;
      } on FormatException {
        broken[path] = 'The file is not text.';
      } on FileSystemException {
        broken[path] = 'The file is missing on this device.';
      }
    }
    return ActionSource(
      id: id,
      name: name,
      url: url,
      fetched: fetched,
      hashes: hashes,
      actions: actions
        ..sort(
          (left, right) =>
              left.name.toLowerCase().compareTo(right.name.toLowerCase()),
        ),
      broken: broken,
    );
  }

  static ActionSource _unreadable(String id) => ActionSource(
    id: id,
    name: id,
    url: '',
    fetched: null,
    hashes: const {},
    actions: const [],
    broken: const {
      _about: 'What this source is cannot be read. Remove it and add it again.',
    },
  );

  static void write(Directory directory, SourceContent content, DateTime now) {
    final fresh = Directory('${directory.path}$unfinished');
    if (fresh.existsSync()) fresh.deleteSync(recursive: true);
    for (final MapEntry(key: path, value: bytes) in content.files.entries) {
      File('${fresh.path}/$_files/$path')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes);
    }
    fresh.createSync(recursive: true);
    File('${fresh.path}/$_about').writeAsStringSync(
      jsonEncode({
        'name': content.name,
        'url': content.url,
        'fetched': now.toUtc().toIso8601String(),
        'files': content.hashes,
        'refused': content.refused,
      }),
    );
    if (directory.existsSync()) directory.deleteSync(recursive: true);
    fresh.renameSync(directory.path);
  }
}

class SourceContent {
  SourceContent({
    required this.name,
    required this.url,
    required this.files,
    required this.refused,
  });

  final String name;
  final String url;
  final Map<String, List<int>> files;
  final Map<String, String> refused;

  late final hashes = {
    for (final MapEntry(key: path, value: bytes) in files.entries)
      path: '${sha256.convert(bytes)}',
  };

  static const maxFiles = 200;
  static const maxSize = 16 * 1024 * 1024;
  static const _together = 6;

  static Future<SourceContent> fetch(
    ActionRemote remote,
    RemoteFolder folder,
  ) async {
    final listed = folder.actions;
    if (listed.isEmpty) {
      throw const ActionFormatException('There are no actions in this place.');
    }
    if (listed.length > maxFiles) {
      throw const ActionFormatException(
        'This place has more than $maxFiles actions. Add one of its folders '
        'instead.',
      );
    }
    final files = <String, List<int>>{};
    final refused = <String, String>{};
    var size = 0;
    Future<void> get(RemoteFile file) async {
      if (!ActionRemote.isSafePath(file.path)) {
        refused[file.path] = 'The name of this file is not allowed.';
        return;
      }
      if ((file.size ?? 0) > ActionRemote.maxFileSize) {
        refused[file.path] = 'The file is too large for an action.';
        return;
      }
      try {
        final bytes = await remote.download(
          file.url,
          limit: ActionRemote.maxFileSize,
        );
        files[file.path] = bytes;
        size += bytes.length;
      } on ActionFormatException catch (problem) {
        if (identical(problem, ActionRemote.unreachable)) rethrow;
        refused[file.path] = problem.message;
      }
    }

    for (var start = 0; start < listed.length; start += _together) {
      await Future.wait(listed.skip(start).take(_together).map(get));
      if (size > maxSize) {
        throw const ActionFormatException(
          'The actions of this place are too large together.',
        );
      }
    }
    return SourceContent(
      name: folder.name,
      url: folder.url,
      files: {for (final file in listed) file.path: ?files[file.path]},
      refused: {for (final file in listed) file.path: ?refused[file.path]},
    );
  }
}

class ChangedAction {
  const ChangedAction(this.path, this.name, this.risks);

  final String path;
  final String name;
  final List<String> risks;
}

class SourceChanges {
  SourceChanges(this.source, this.content) {
    final before = {
      for (final action in source.actions) source.pathOf(action): action.name,
    };
    for (final MapEntry(key: path, value: hash) in content.hashes.entries) {
      final known = source.hashes[path];
      if (known == hash) continue;
      (known == null ? added : changed).add(_describe(path, before[path]));
    }
    for (final path in source.hashes.keys) {
      if (!content.hashes.containsKey(path)) {
        removed.add(ChangedAction(path, before[path] ?? path, const []));
      }
    }
  }

  final ActionSource source;
  final SourceContent content;
  final added = <ChangedAction>[];
  final changed = <ChangedAction>[];
  final removed = <ChangedAction>[];

  bool get isEmpty => added.isEmpty && changed.isEmpty && removed.isEmpty;

  ChangedAction _describe(String path, String? earlier) {
    String problem;
    try {
      final action = PcAction.parse(utf8.decode(content.files[path]!), id: '');
      return ChangedAction(path, action.name, risksOf(action));
    } on ActionFormatException catch (exception) {
      problem = exception.message;
    } on FormatException {
      problem = 'The file is not text.';
    }
    return ChangedAction(path, earlier ?? path, [problem]);
  }
}
