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

/// How a request proves who it is: either an API key, or the operator's Claude
/// subscription over OAuth. The subscription path mirrors the Claude Code CLI.
abstract interface class ClaudeAuth {
  /// The headers that carry the identity, read fresh for every attempt so an
  /// OAuth token can be refreshed first. Throws [ClaudeException] when it
  /// cannot be obtained.
  Future<Map<String, String>> headers();

  /// Beta flags this way of signing in needs, besides the model's own.
  List<String> get betas;

  /// What goes into the request's `system` field. The subscription path has to
  /// lead with the Claude Code identity, so it turns the prompt into blocks.
  Object buildSystem(String system);

  /// Shown when the server rejects the identity with 401.
  String get rejected;
}

/// A normal `sk-ant-…` key against api.anthropic.com.
class ApiKeyAuth implements ClaudeAuth {
  const ApiKeyAuth(this.apiKey);

  final String apiKey;

  @override
  Future<Map<String, String>> headers() async => {'x-api-key': apiKey};

  @override
  List<String> get betas => const [];

  @override
  Object buildSystem(String system) => system;

  @override
  String get rejected => 'The API key was not accepted';
}

/// The operator's Claude subscription over OAuth. The access token is fetched
/// through [token], which refreshes it when needed. The request looks like the
/// Claude Code CLI: a Bearer token, the OAuth beta, and the identity block
/// first in the system prompt. Anthropic rejects the token otherwise.
class SubscriptionAuth implements ClaudeAuth {
  const SubscriptionAuth(this.token);

  /// Returns a valid access token, refreshing it first if it has expired.
  final Future<String> Function() token;

  static const beta = 'oauth-2025-04-20';
  static const identity =
      "You are Claude Code, Anthropic's official CLI for Claude.";

  @override
  Future<Map<String, String>> headers() async =>
      {'authorization': 'Bearer ${await token()}'};

  @override
  List<String> get betas => const [beta];

  @override
  Object buildSystem(String system) => [
    {'type': 'text', 'text': identity},
    {'type': 'text', 'text': system},
  ];

  @override
  String get rejected =>
      'The Claude subscription was not accepted. Reconnect it in the settings';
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
    String? apiKey,
    ClaudeAuth? auth,
    required this.client,
    Uri? endpoint,
    this.retryPause = const Duration(seconds: 2),
  }) : assert(
         (apiKey == null) != (auth == null),
         'Pass exactly one of apiKey or auth.',
       ),
       auth = auth ?? ApiKeyAuth(apiKey!),
       endpoint =
           endpoint ?? Uri.parse('https://api.anthropic.com/v1/messages');

  final ClaudeAuth auth;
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
      'system': auth.buildSystem(system),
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
    final betas = [if (model.hasFallback) _fallbackBeta, ...auth.betas];
    final request = http.AbortableRequest('POST', endpoint, abortTrigger: stop)
      ..headers.addAll({
        'content-type': 'application/json',
        ...await auth.headers(),
        'anthropic-version': _version,
        if (betas.isNotEmpty) 'anthropic-beta': betas.join(','),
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

  Exception _httpProblem(http.StreamedResponse response, String body) {
    final status = response.statusCode;
    var message = 'HTTP $status';
    try {
      if (jsonDecode(body) case {'error': {'message': final String text}}) {
        message = '$text (HTTP $status)';
      }
    } on FormatException {
      // A proxy answered with something else; the status has to do.
    }
    if (status == 401 || status == 403) {
      return ClaudeException('${auth.rejected}: $message');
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
