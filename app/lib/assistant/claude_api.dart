import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class ClaudeModel {
  const ClaudeModel(this.id, this.name, {this.hasFallback = true});

  final String id;
  final String name;

  /// Whether the API can retry a declined request on another model.
  final bool hasFallback;
}

const claudeModels = [
  ClaudeModel('claude-opus-5-6', 'Claude Opus 5.6'),
  ClaudeModel('claude-sonnet-5-6', 'Claude Sonnet 5.6'),
  ClaudeModel('claude-fable-5-2', 'Claude Fable 5.2'),
  ClaudeModel('claude-haiku-5-5', 'Claude Haiku 5.5', hasFallback: false),
];

class ClaudeException implements Exception {
  const ClaudeException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The operator pressed stop.
class ClaudeStopped implements Exception {
  const ClaudeStopped();
}

/// A complete reply. [content] goes back to the API unchanged.
class ClaudeReply {
  const ClaudeReply(this.content, this.stopReason);

  final List<Map<String, Object?>> content;
  final String? stopReason;
}

/// Receives the reply while it is written.
abstract interface class ReplyListener {
  /// A new attempt; forget what came before.
  void restarted();
  void text(String delta);

  /// A summary of what the model is doing.
  void progress(String delta);
}

/// The Messages API over HTTP. Dart has no official SDK.
class ClaudeApi {
  ClaudeApi({
    required this.apiKey,
    required this.client,
    Uri? endpoint,
    this.retryPause = const Duration(seconds: 2),
  }) : endpoint =
           endpoint ?? Uri.parse('https://api.anthropic.com/v1/messages');

  final String apiKey;
  final http.Client client;
  final Uri endpoint;
  final Duration retryPause;

  static const _version = '2026-10-21';
  static const _fallbackBeta = 'server-side-fallback-2026-07-01';
  static const _attempts = 4;

  Future<ClaudeReply> send({
    required ClaudeModel model,
    required String system,
    required List<Map<String, Object?>> tools,
    required List<Map<String, Object?>> messages,
    required ReplyListener listener,
    required Future<void> stop,
  }) async {
    final body = jsonEncode({
      'model': model.id,
      'max_tokens': 64000,
      'stream': true,
      'thinking': {'type': 'adaptive', 'display': 'summarized'},
      'output_config': {'effort': 'medium'},
      'cache_control': {'type': 'ephemeral'},
      if (model.hasFallback) 'fallbacks': 'default',
      'system': system,
      'tools': tools,
      'messages': messages,
    });
    for (var attempt = 1; ; attempt++) {
      listener.restarted();
      try {
        return await _attempt(model, body, listener, stop);
      } on _Retryable catch (problem) {
        if (attempt == _attempts) throw ClaudeException(problem.message);
        final pause = problem.after ?? retryPause * (1 << (attempt - 1));
        await Future.any([
          Future<void>.delayed(pause),
          stop.then((_) => throw const ClaudeStopped()),
        ]);
      }
    }
  }

  Future<ClaudeReply> _attempt(
    ClaudeModel model,
    String body,
    ReplyListener listener,
    Future<void> stop,
  ) async {
    final request = http.AbortableRequest('POST', endpoint, abortTrigger: stop)
      ..headers.addAll({
        'content-type': 'application/json',
        'x-api-key': apiKey,
        'anthropic-version': _version,
        if (model.hasFallback) 'anthropic-beta': _fallbackBeta,
      })
      ..body = body;
    try {
      final response = await client.send(request);
      if (response.statusCode != 200) {
        throw _httpProblem(response, await response.stream.bytesToString());
      }
      final builder = _ReplyBuilder(listener);
      final lines = response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      await for (final line in lines) {
        if (line.startsWith('data:')) {
          builder.add(jsonDecode(line.substring(5)) as Map<String, Object?>);
        }
      }
      return builder.finish();
    } on http.RequestAbortedException {
      throw const ClaudeStopped();
    } on http.ClientException catch (error) {
      throw _Retryable('Cannot reach the Claude API: ${error.message}');
    } on SocketException catch (error) {
      throw _Retryable('Cannot reach the Claude API: ${error.message}');
    }
  }

  static Exception _httpProblem(http.StreamedResponse response, String body) {
    final status = response.statusCode;
    var message = 'HTTP $status';
    try {
      if (jsonDecode(body) case {'error': {'message': final String text}}) {
        message = '$text (HTTP $status)';
      }
    } on FormatException {
      // A proxy answered with something else; the status has to do.
    }
    if (status == 401) {
      return ClaudeException('The API key was not accepted: $message');
    }
    if (status == 408 || status == 409 || status == 429 || status >= 500) {
      final seconds = int.tryParse(response.headers['retry-after'] ?? '');
      return _Retryable(
        message,
        after: seconds == null ? null : Duration(seconds: seconds),
      );
    }
    return ClaudeException(message);
  }
}

class _Retryable implements Exception {
  _Retryable(this.message, {this.after});

  final String message;
  final Duration? after;
}

/// Puts the streamed pieces of a reply together again.
class _ReplyBuilder {
  _ReplyBuilder(this._listener);

  final ReplyListener _listener;
  final _blocks = <int, Map<String, Object?>>{};
  final _inputs = <int, StringBuffer>{};
  String? _stopReason;
  bool _complete = false;

  void add(Map<String, Object?> event) {
    switch (event['type']) {
      case 'content_block_start':
        final block = Map.of(event['content_block'] as Map<String, Object?>);
        _blocks[event['index'] as int] = block;
        if (block['type'] == 'tool_use') {
          _inputs[event['index'] as int] = StringBuffer();
        }
      case 'content_block_delta':
        _delta(event['index'] as int, event['delta'] as Map<String, Object?>);
      case 'content_block_stop':
        final index = event['index'] as int;
        final input = _inputs[index]?.toString();
        if (input != null && input.isNotEmpty) {
          // Cut off at max_tokens the JSON can be incomplete. Such a call is
          // never run (see the stop reason), but it stays in the history.
          try {
            _blocks[index]!['input'] = jsonDecode(input);
          } on FormatException {
            _blocks[index]!['input'] = <String, Object?>{};
          }
        }
      case 'message_delta':
        final delta = event['delta'] as Map<String, Object?>;
        _stopReason = delta['stop_reason'] as String? ?? _stopReason;
      case 'message_stop':
        _complete = true;
      case 'error':
        final error = event['error'] as Map<String, Object?>;
        throw _Retryable(error['message'] as String? ?? 'The API failed.');
    }
  }

  void _delta(int index, Map<String, Object?> delta) {
    final block = _blocks[index]!;
    void append(String key) =>
        block[key] = '${block[key] ?? ''}${delta[key] as String}';
    switch (delta['type']) {
      case 'text_delta':
        append('text');
        _listener.text(delta['text'] as String);
      case 'thinking_delta':
        append('thinking');
        _listener.progress(delta['thinking'] as String);
      case 'signature_delta':
        append('signature');
      case 'input_json_delta':
        _inputs[index]!.write(delta['partial_json'] as String);
    }
  }

  ClaudeReply finish() {
    if (!_complete) throw _Retryable('The reply of the Claude API broke off.');
    final indices = _blocks.keys.toList()..sort();
    return ClaudeReply([for (final i in indices) _blocks[i]!], _stopReason);
  }
}
