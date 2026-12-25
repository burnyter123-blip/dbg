import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'conversation.dart';

/// What the list of chats shows without reading all of a chat.
class ChatSummary {
  const ChatSummary({
    required this.id,
    required this.title,
    required this.updated,
    this.client,
    this.questions = '',
  });

  factory ChatSummary.fromJson(Map<String, Object?> json) => ChatSummary(
    id: json['id']! as String,
    title: json['title']! as String,
    updated: DateTime.fromMillisecondsSinceEpoch(json['updated']! as int),
    client: json['client'] as String?,
    questions: json['questions'] as String? ?? '',
  );

  final String id;
  final String title;
  final DateTime updated;

  /// The PC that was connected last.
  final String? client;

  /// All that the operator wrote, for the search.
  final String questions;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'updated': updated.millisecondsSinceEpoch,
    'client': ?client,
    'questions': questions,
  };

  bool matches(String search) => '$title\n${client ?? ''}\n$questions'
      .toLowerCase()
      .contains(search.trim().toLowerCase());
}

/// The chats on this device: for each one a file with its summary and one with
/// its content.
class ChatStore extends ChangeNotifier {
  final _directory = Completer<Directory>();
  final _chats = <String, ChatSummary>{};
  final _changed = <String, Conversation>{};
  final _deleted = <String>{};
  Future<void> _work = Future.value();

  /// Set when the last write failed.
  String? problem;

  /// The last one first.
  List<ChatSummary> get chats =>
      _chats.values.toList()..sort((a, b) => b.updated.compareTo(a.updated));

  ChatSummary? operator [](String id) => _chats[id];

  @visibleForTesting
  void add(ChatSummary summary) => _chats[summary.id] = summary;

  Future<void> load(Directory directory) async {
    try {
      await directory.create(recursive: true);
      if (Platform.isLinux) {
        // What a command printed on a client is nobody else's business.
        await Process.run('chmod', ['700', directory.path]);
      }
      await for (final file in directory.list()) {
        if (file is File && file.path.endsWith(_summary)) await _load(file);
      }
      _directory.complete(directory);
    } on FileSystemException catch (error) {
      problem = 'The chats cannot be read: ${error.message}';
      _directory
        ..future.ignore()
        ..completeError(error);
    }
    notifyListeners();
  }

  Future<void> _load(File file) async {
    try {
      final summary = ChatSummary.fromJson(
        jsonDecode(await file.readAsString()) as Map<String, Object?>,
      );
      _chats.putIfAbsent(summary.id, () => summary);
    } on Object catch (error) {
      debugPrint('Skipped ${file.path}: $error');
    }
  }

  static const _summary = '.summary.json';
  static const _content = '.chat.json';

  Future<File> _file(String id, String kind) async =>
      File('${(await _directory.future).path}/$id$kind');

  /// Writes the chat soon, and only once if it changes again until then.
  void save(Conversation chat) {
    if (_deleted.contains(chat.id)) return;
    _chats[chat.id] = chat.summary;
    notifyListeners();
    final isQueued = _changed.containsKey(chat.id);
    _changed[chat.id] = chat;
    if (!isQueued) _enqueue(() => _write(chat.id));
  }

  Future<void> _write(String id) async {
    final chat = _changed.remove(id);
    if (chat == null) return;
    final content = chat.toJson();
    final path = (await _file(id, _content)).path;
    // Pictures make this large.
    await Isolate.run(() => _replace(path, jsonEncode(content)));
    await _writeSummary(chat.summary);
  }

  Future<void> _writeSummary(ChatSummary summary) async =>
      _replace((await _file(summary.id, _summary)).path, jsonEncode(summary));

  /// Never leaves half a file behind.
  static void _replace(String path, String text) => File('$path.new')
    ..writeAsStringSync(text, flush: true)
    ..renameSync(path);

  void _enqueue(Future<void> Function() task) => _work = _work.then((_) async {
    try {
      await task();
      if (problem == null) return;
      problem = null;
    } on FileSystemException catch (error) {
      problem = 'The chat could not be saved: ${error.message}';
    }
    notifyListeners();
  });

  /// Everything that was asked for so far is on the disk.
  Future<void> get settled => _work;

  Future<Map<String, Object?>> read(String id) async {
    await _work;
    final text = await (await _file(id, _content)).readAsString();
    return jsonDecode(text) as Map<String, Object?>;
  }

  void rename(String id, String title) {
    final old = _chats[id];
    if (old == null) return;
    final summary = _chats[id] = ChatSummary(
      id: id,
      title: title,
      updated: old.updated,
      client: old.client,
      questions: old.questions,
    );
    notifyListeners();
    _enqueue(() => _writeSummary(summary));
  }

  void delete(String id) {
    _deleted.add(id);
    _changed.remove(id);
    _chats.remove(id);
    notifyListeners();
    _enqueue(() async {
      for (final kind in const [_summary, _content]) {
        final file = await _file(id, kind);
        if (file.existsSync()) await file.delete();
      }
    });
  }

  void deleteAll() => _chats.keys.toList().forEach(delete);
}
