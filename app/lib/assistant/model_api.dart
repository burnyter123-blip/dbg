import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// A failed request. [message] is meant for the operator.
class AssistantException implements Exception {
  const AssistantException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The operator pressed stop.
class AssistantStopped implements Exception {
  const AssistantStopped();
}

/// What a model is asked. [messages] have the form of the Messages API of
/// Claude, which the others translate. A reply of a model carries two more
/// fields: `progress`, which is only shown, and `native`, see [ModelReply].
class ModelRequest {
  const ModelRequest({
    required this.chat,
    required this.system,
    required this.tools,
    required this.messages,
  });

  /// The same for all requests of a chat, for the cache of the provider.
  final String chat;
  final String system;
  final List<Map<String, Object?>> tools;
  final List<Map<String, Object?>> messages;
}

/// A complete reply, in the form of the Messages API.
class ModelReply {
  const ModelReply(this.content, this.stopReason, {this.native});

  final List<Map<String, Object?>> content;
  final String? stopReason;

  /// The reply as the provider sent it, with thoughts that only the same model
  /// can read. It goes back there instead of [content].
  final Object? native;
}

/// Receives the reply while it is written.
abstract interface class ReplyListener {
  /// A new attempt; forget what came before.
  void restarted();
  void text(String delta);

  /// A summary of what the model is doing.
  void progress(String delta);
}

/// Puts the streamed pieces of a reply together again.
abstract interface class ReplyReader {
  void add(Map<String, Object?> event);
  ModelReply finish();
}

/// Worth another try.
class Retryable implements Exception {
  const Retryable(this.message, {this.after});

  final String message;
  final Duration? after;
}

class ApiCall {
  const ApiCall(this.url, this.headers, this.body);

  final Uri url;
  final Map<String, String> headers;
  final Map<String, Object?> body;
}

/// One model of one provider over HTTP. Dart has no official SDKs.
abstract class ModelApi {
  ModelApi({
    required this.name,
    required this.model,
    required this.client,
    this.retryPause = const Duration(seconds: 2),
  });

  /// Of the provider, as the operator knows it.
  final String name;
  final String model;
  final http.Client client;
  final Duration retryPause;

  static const _attempts = 4;

  /// Whose `native` replies this one can read.
  String get origin;

  /// Built for every attempt, so that a token can be refreshed first.
  Future<ApiCall> prepare(ModelRequest request);
  ReplyReader read(ModelRequest request, ReplyListener listener);

  /// Shown when the provider rejects the identity.
  String get rejected;

  /// Whether the request can be sent differently after this problem. True only
  /// once for each reason.
  bool adapts(int status, String problem, ModelRequest request) => false;

  Future<ModelReply> send(
    ModelRequest request, {
    required ReplyListener listener,
    required Future<void> stop,
  }) async {
    for (var attempt = 1; ; attempt++) {
      listener.restarted();
      try {
        return await _attempt(request, listener, stop);
      } on Retryable catch (problem) {
        if (attempt == _attempts) throw AssistantException(problem.message);
        final pause = problem.after ?? retryPause * (1 << (attempt - 1));
        await Future.any([
          Future<void>.delayed(pause),
          stop.then((_) => throw const AssistantStopped()),
        ]);
      }
    }
  }

  Future<ModelReply> _attempt(
    ModelRequest request,
    ReplyListener listener,
    Future<void> stop,
  ) async {
    try {
      while (true) {
        final call = await prepare(request);
        final post = http.AbortableRequest('POST', call.url, abortTrigger: stop)
          ..headers.addAll({
            'content-type': 'application/json',
            ...call.headers,
          })
          ..body = jsonEncode(call.body);
        final response = await client.send(post);
        if (response.statusCode == 200) {
          return await _read(response, read(request, listener));
        }
        final body = await response.stream.bytesToString();
        if (adapts(response.statusCode, body, request)) continue;
        throw _httpProblem(response, body);
      }
    } on http.RequestAbortedException {
      throw const AssistantStopped();
    } on http.ClientException catch (error) {
      throw Retryable('Cannot reach $name: ${error.message}');
    } on SocketException catch (error) {
      throw Retryable('Cannot reach $name: ${error.message}');
    } on FormatException {
      throw Retryable('$name sent an answer that cannot be read.');
    }
  }

  Future<ModelReply> _read(
    http.StreamedResponse response,
    ReplyReader reader,
  ) async {
    final lines = response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data.isEmpty || data == '[DONE]') continue;
      reader.add(jsonDecode(data) as Map<String, Object?>);
    }
    return reader.finish();
  }

  Exception _httpProblem(http.StreamedResponse response, String body) {
    final status = response.statusCode;
    final text = problemIn(body);
    final message = text == null ? 'HTTP $status' : '$text (HTTP $status)';
    if (status == 401 || status == 403) {
      return AssistantException('$rejected: $message');
    }
    if (status == 408 || status == 409 || status == 429 || status >= 500) {
      final seconds = int.tryParse(response.headers['retry-after'] ?? '');
      return Retryable(
        '$name: $message',
        after: seconds == null ? null : Duration(seconds: seconds),
      );
    }
    return AssistantException('$name: $message');
  }
}

/// The words in the body of a failed request, which every provider wraps in its
/// own way.
String? problemIn(String body) {
  try {
    var json = jsonDecode(body);
    if (json case [final first, ...]) json = first;
    return switch (json) {
      {'error': {'message': final String text}} => text,
      {'error': final String text} => text,
      {'message': final String text} => text,
      {'detail': final String text} => text,
      _ => null,
    };
  } on FormatException {
    // A proxy answered with something else; the status has to do.
    return null;
  }
}

/// The arguments of a call as the model wrote them. Cut off they are not
/// complete: such a call is never run, but it stays in the history.
Map<String, Object?> readArguments(String text) {
  try {
    if (jsonDecode(text) case final Map<String, Object?> arguments) {
      return arguments;
    }
  } on FormatException {
    // Below.
  }
  return {};
}

String writeArguments(Object? arguments) => jsonEncode(arguments);

/// The parts of a message, also if it is only a text.
List<Map<String, Object?>> partsOf(Map<String, Object?> message) =>
    switch (message['content']) {
      final String text => [
        {'type': 'text', 'text': text},
      ],
      final Object? parts => (parts! as List).cast<Map<String, Object?>>(),
    };

/// What the provider itself wrote, if [api] is the one that can read it.
Object? nativeOf(Map<String, Object?> message, ModelApi api) =>
    switch (message['native']) {
      {'origin': final String origin, 'value': final Object value}
          when origin == api.origin =>
        value,
      _ => null,
    };

/// A picture as the APIs that came from OpenAI take it.
String pictureUrl(Map<String, Object?> image) {
  final source = image['source']! as Map<String, Object?>;
  return 'data:${source['media_type']};base64,${source['data']}';
}
