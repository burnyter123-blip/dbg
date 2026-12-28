import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'action.dart';
import 'ducky.dart';
import 'official.dart';
import 'remote.dart';
import 'sources.dart';

class ActionLibrary extends ChangeNotifier {
  ActionLibrary(http.Client client) : remote = ActionRemote(client);

  final ActionRemote remote;
  Directory? _directory;
  Directory? _sources;
  List<PcAction> own = const [];
  List<ActionSource> sources = const [];

  Map<String, String> broken = const {};

  void load(Directory directory, Directory sources) {
    _directory = directory;
    _sources = sources;
    _readSources();
    _readOwn();
  }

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
    own = actions..sort(PcAction.byName);
    broken = problems;
    notifyListeners();
  }

  Iterable<PcAction> get all => [
    ...own,
    for (final source in sources) ...source.actions,
  ];

  PcAction? find(String id) =>
      all.where((action) => action.id == id).firstOrNull;

  File _file(String id) => File('${_directory!.path}/$id.yaml');

  String sourceOf(String id) =>
      find(id)?.source ?? _file(id).readAsStringSync();

  PcAction save(String source, {String? id}) {
    final name = PcAction.parse(source, id: '').name;
    id ??= _freeId(name, 'action', _file);
    _file(id)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(source);
    _readOwn();
    return find(id)!;
  }

  static String _freeId(
    String name,
    String fallback,
    FileSystemEntity Function(String id) placeOf,
  ) {
    final words = name
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final short = words.isEmpty
        ? fallback
        : words.substring(0, words.length.clamp(0, 48));
    var id = short;
    for (var number = 2; placeOf(id).existsSync(); number++) {
      id = '$short-$number';
    }
    return id;
  }

  void delete(String id) {
    _file(id).deleteSync();
    _readOwn();
  }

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

  PcAction import(List<int> bytes, {required String fileName}) {
    if (bytes.length > ActionRemote.maxFileSize) {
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

  Future<List<int>> download(Uri url) => remote.download(url);

  Future<RemotePlace> look(String link) => remote.look(link);

  ActionSource? originOf(PcAction action) =>
      sources.where((source) => source.holds(action)).firstOrNull;

  bool get hasOfficialActions =>
      sources.any((source) => source.url == officialActions);

  void _readSources() {
    final directory = _sources!;
    final found = <ActionSource>[];
    if (directory.existsSync()) {
      for (final folder in directory.listSync().whereType<Directory>()) {
        if (folder.path.endsWith(ActionSource.unfinished)) {
          folder.deleteSync(recursive: true);
        } else {
          found.add(ActionSource.read(folder));
        }
      }
    }
    sources = found
      ..sort(
        (left, right) => '${left.name.toLowerCase()}\n${left.id}'.compareTo(
          '${right.name.toLowerCase()}\n${right.id}',
        ),
      );
    notifyListeners();
  }

  Directory _folder(String id) => Directory('${_sources!.path}/$id');

  Future<RemoteFolder> lookAtSource(String link) async {
    final place = await look(link);
    if (place is! RemoteFolder) {
      throw const ActionFormatException(
        'No actions were found there. A source is a repository or a folder '
        'on GitHub, GitLab or Forgejo, or a web folder with an index.yaml.',
      );
    }
    if (link != officialActions) return place;
    return RemoteFolder(name: officialName, url: place.url, files: place.files);
  }

  Future<ActionSource> addSource(RemoteFolder folder) async {
    if (sources.any((source) => source.url == folder.url)) {
      throw const ActionFormatException('This source is already added.');
    }
    final content = await SourceContent.fetch(remote, folder);
    final id = _freeId(content.name, 'source', _folder);
    ActionSource.write(_folder(id), content, DateTime.now());
    _readSources();
    return sources.firstWhere((source) => source.id == id);
  }

  Future<SourceChanges> checkSource(ActionSource source) async {
    final changes = SourceChanges(
      source,
      await SourceContent.fetch(remote, await lookAtSource(source.url)),
    );
    if (changes.isEmpty) applyChanges(changes);
    return changes;
  }

  void applyChanges(SourceChanges changes) {
    ActionSource.write(
      _folder(changes.source.id),
      changes.content,
      DateTime.now(),
    );
    _readSources();
  }

  void removeSource(ActionSource source) {
    _folder(source.id).deleteSync(recursive: true);
    _readSources();
  }
}
