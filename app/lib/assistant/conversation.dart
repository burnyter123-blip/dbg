import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/backend.dart';
import 'claude_api.dart';

/// What the chat shows, in order.
sealed class ChatItem {}

class OperatorMessage extends ChatItem {
  OperatorMessage(this.text);

  final String text;
}

class AssistantText extends ChatItem {
  String text = '';
}

/// A short note about what the model is doing.
class AssistantProgress extends ChatItem {
  String text = '';
}

enum ToolState { waiting, running, done, failed, stopped }

class ToolUse extends ChatItem {
  ToolUse(this.name, this.input);

  final String name;
  final Map<String, Object?> input;
  ToolState state = ToolState.waiting;
  String result = '';
  List<ToolPicture> pictures = const [];
}

/// A picture that a tool returned, as the API takes it.
class ToolPicture {
  ToolPicture(this.mediaType, this.data);

  factory ToolPicture.fromJson(Map<String, Object?> json) =>
      ToolPicture(json['media_type'] as String, json['data'] as String);

  final String mediaType;

  /// Base64.
  final String data;
  late final Uint8List bytes = base64Decode(data);

  Map<String, Object?> toJson() => {
    'type': 'image',
    'source': {'type': 'base64', 'media_type': mediaType, 'data': data},
  };
}

class Notice extends ChatItem {
  Notice(this.text);

  final String text;
}

const _stoppedResult = 'Stopped by the operator before it finished.';
const _noLocalFiles =
    'You cannot copy files between the client and the device this app runs on; '
    'the technician does that on the Files page.\n\n';
const _unknownToolResult = 'There is no such tool.';
const _notAllowedResult =
    'The technician has turned off access to the screen and the pointer.';
const _picturesFull =
    'The picture is not included: this chat cannot hold more pictures. Go on '
    'without seeing the screen, or ask the technician to start a new chat.';
const _notRunResult = 'Not run: the reply was cut off.';

/// One chat with Claude, which uses the tools of [Backend] in a loop.
///
/// The history only ever grows: the API rejects thinking blocks when anything
/// before them has changed.
class Conversation extends ChangeNotifier implements ReplyListener {
  Conversation(
    this._backend, {
    Set<String> withoutTools = const {},
    bool Function(String tool)? mayUse,
  }) : _mayUse = mayUse ?? ((_) => true),
       _system =
           '${_backend.instructions}\n\n'
           '${withoutTools.contains('upload') ? _noLocalFiles : ''}'
           'You are the assistant inside the app the technician operates the '
           'device with. The technician sees every tool call as it happens and '
           'can stop you at any time. Before input or a command that changes '
           'the client in a way that is hard to undo, say what you are about to '
           'do and wait for a yes. Answer briefly, in the language the '
           'technician writes in, without Markdown tables or headings.',
       _tools = [
         for (final tool in _backend.tools)
           if (!withoutTools.contains(tool['name']))
             {
               'name': tool['name'],
               'description': tool['description'],
               'input_schema': tool['inputSchema'],
             },
       ];

  /// Every request carries all pictures of the chat again. The API takes 100 to
  /// 600 in one, depending on the model, 10 MB each and 128 MB together; the
  /// total here is lower for the sake of a phone's connection.
  static const maxPictures = 100;
  static const maxPictureLength = 10 * 1000 * 1000;
  static const maxPicturesLength = 20 * 1000 * 1000;

  final Backend _backend;
  final bool Function(String tool) _mayUse;
  final String _system;
  final List<Map<String, Object?>> _tools;
  final _messages = <Map<String, Object?>>[];
  final items = <ChatItem>[];
  int _pictures = 0;
  int _picturesLength = 0;
  Completer<void>? _stop;
  PendingCall? _call;

  /// Items of the reply that is being written.
  final _draft = <ChatItem>[];

  bool get isRunning => _stop != null;

  bool hasTool(String name) => _tools.any((tool) => tool['name'] == name);

  /// The conversation as sent to the API.
  @visibleForTesting
  List<Map<String, Object?>> get messages => List.unmodifiable(_messages);

  void stop() {
    if (_stop case final stop? when !stop.isCompleted) stop.complete();
    _call?.stop();
  }

  Future<void> say(String text, ClaudeApi api, ClaudeModel model) async {
    assert(!isRunning);
    final stop = _stop = Completer<void>();
    items.add(OperatorMessage(text));
    _messages.add({'role': 'user', 'content': text});
    notifyListeners();
    try {
      while (await _turn(api, model, stop)) {}
    } on ClaudeStopped {
      _discardDraft();
      items.add(Notice('Stopped.'));
      _backend.request('release_mouse').result.ignore();
    } on ClaudeException catch (problem) {
      _discardDraft();
      items.add(Notice(problem.message));
    } finally {
      _stop = null;
      notifyListeners();
    }
  }

  /// One request and the tools it asks for. Returns whether to go on.
  Future<bool> _turn(
    ClaudeApi api,
    ClaudeModel model,
    Completer<void> stop,
  ) async {
    final reply = await api.send(
      model: model,
      system: _system,
      tools: _tools,
      messages: _messages,
      listener: this,
      stop: stop.future,
    );
    if (reply.stopReason == 'refusal') {
      _discardDraft();
      items.add(Notice('Claude declined this request. Start a new chat.'));
      return false;
    }
    _draft.clear();
    final content = _echo(reply.content);
    if (content.isEmpty) {
      items.add(Notice('Claude sent an empty reply.'));
      return false;
    }
    _messages.add({'role': 'assistant', 'content': content});
    final calls = [
      for (final block in content)
        if (block['type'] == 'tool_use') block,
    ];
    final cutOff = switch (reply.stopReason) {
      'max_tokens' => 'The reply was cut off because it became too long.',
      'model_context_window_exceeded' =>
        'This chat is full. Start a new one to go on.',
      _ => null,
    };
    if (calls.isNotEmpty) {
      await _runTools(calls, stop, run: reply.stopReason == 'tool_use');
    }
    if (cutOff != null) items.add(Notice(cutOff));
    if (stop.isCompleted) throw const ClaudeStopped();
    return reply.stopReason == 'tool_use' || reply.stopReason == 'pause_turn';
  }

  /// When the API switched to another model in the middle, the first model's
  /// unfinished thoughts and calls must not be sent back. The marker must.
  static List<Map<String, Object?>> _echo(List<Map<String, Object?>> content) {
    final boundary = content.lastIndexWhere((b) => b['type'] == 'fallback');
    return [
      for (final (index, block) in content.indexed)
        if (index >= boundary ||
            block['type'] == 'text' ||
            block['type'] == 'fallback')
          block,
    ];
  }

  /// One after the other: they act on a real machine and can depend on order.
  Future<void> _runTools(
    List<Map<String, Object?>> calls,
    Completer<void> stop, {
    required bool run,
  }) async {
    final uses = [
      for (final call in calls)
        ToolUse(
          call['name'] as String,
          (call['input'] as Map).cast<String, Object?>(),
        ),
    ];
    items.addAll(uses);
    notifyListeners();
    final results = <Map<String, Object?>>[];
    for (final (index, use) in uses.indexed) {
      if (!run) {
        use
          ..state = ToolState.failed
          ..result = _notRunResult;
      } else if (!hasTool(use.name)) {
        use
          ..state = ToolState.failed
          ..result = _unknownToolResult;
      } else if (!_mayUse(use.name)) {
        use
          ..state = ToolState.failed
          ..result = _notAllowedResult;
      } else if (stop.isCompleted) {
        use
          ..state = ToolState.stopped
          ..result = _stoppedResult;
      } else {
        await _runTool(use, stop);
      }
      notifyListeners();
      results.add({
        'type': 'tool_result',
        'tool_use_id': calls[index]['id'],
        'content': _content(use),
        if (use.state != ToolState.done) 'is_error': true,
      });
    }
    _messages.add({'role': 'user', 'content': results});
  }

  /// Pictures that no longer fit are left out before they are first sent, and
  /// both sides are told: what is in the history cannot be removed again.
  Object _content(ToolUse use) {
    if (use.pictures.isEmpty) return use.result;
    final fitting = <ToolPicture>[];
    for (final picture in use.pictures) {
      final length = picture.data.length;
      if (_pictures < maxPictures &&
          length <= maxPictureLength &&
          _picturesLength + length <= maxPicturesLength) {
        _pictures++;
        _picturesLength += length;
        fitting.add(picture);
      }
    }
    final isFull = fitting.length < use.pictures.length;
    if (isFull) {
      items.add(
        Notice(
          'Claude did not get this picture: the chat cannot hold more. Start a '
          'new chat to go on with pictures.',
        ),
      );
    }
    final text = [
      if (use.result.isNotEmpty) use.result,
      if (isFull) _picturesFull,
    ].join('\n\n');
    return [
      if (text.isNotEmpty) {'type': 'text', 'text': text},
      for (final picture in fitting) picture.toJson(),
    ];
  }

  Future<void> _runTool(ToolUse use, Completer<void> stop) async {
    use.state = ToolState.running;
    notifyListeners();
    final call = _call = _backend.tool('assistant', use.name, use.input);
    try {
      switch (await call.result) {
        case {'text': final String text, 'images': final List<Object?> images}:
          use.result = text;
          use.pictures = [
            for (final image in images)
              ToolPicture.fromJson(image as Map<String, Object?>),
          ];
        case final result:
          use.result = result as String;
      }
      use.state = ToolState.done;
    } on BackendException catch (problem) {
      use.result = stop.isCompleted ? _stoppedResult : problem.message;
      use.state = stop.isCompleted ? ToolState.stopped : ToolState.failed;
    } finally {
      _call = null;
    }
  }

  void _discardDraft() {
    items.removeWhere(_draft.contains);
    _draft.clear();
  }

  T _open<T extends ChatItem>(T Function() create) {
    if (_draft.lastOrNull case final T last) return last;
    final item = create();
    _draft.add(item);
    items.add(item);
    return item;
  }

  @override
  void restarted() {
    _discardDraft();
    notifyListeners();
  }

  @override
  void text(String delta) {
    _open(AssistantText.new).text += delta;
    notifyListeners();
  }

  @override
  void progress(String delta) {
    _open(AssistantProgress.new).text += delta;
    notifyListeners();
  }
}
