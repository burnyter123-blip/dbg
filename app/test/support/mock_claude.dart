import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A Messages API on localhost that plays back prepared replies.
class MockClaude {
  MockClaude._(this._server) {
    _server.listen(_answer);
  }

  static Future<MockClaude> start() async =>
      MockClaude._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final replies = <Future<void> Function(HttpResponse)>[];
  final bodies = <Map<String, Object?>>[];
  final headers = <Map<String, String?>>[];

  Uri get uri => Uri.parse('http://127.0.0.1:${_server.port}/v1/messages');

  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    bodies.add(
      jsonDecode(await utf8.decodeStream(request)) as Map<String, Object?>,
    );
    headers.add({
      for (final name in [
        'x-api-key',
        'authorization',
        'anthropic-version',
        'anthropic-beta',
      ])
        name: request.headers.value(name),
    });
    try {
      await replies.removeAt(0)(request.response);
    } on SocketException {
      // The app hung up, which some tests are about.
    }
  }

  void failWith(int status, {Map<String, String> headers = const {}}) =>
      replies.add((response) async {
        response.statusCode = status;
        headers.forEach(response.headers.set);
        response.write(
          jsonEncode({
            'type': 'error',
            'error': {'type': 'some_error', 'message': 'Problem $status'},
          }),
        );
        await response.close();
      });

  /// Stream [content] as events. With [hang], stop before the end.
  void replyWith(
    List<Map<String, Object?>> content,
    String stopReason, {
    bool hang = false,
    bool breakOff = false,
  }) => replies.add((response) async {
    response.headers.contentType = ContentType('text', 'event-stream');
    response.bufferOutput = false;
    void send(Map<String, Object?> event) => response.write(
      'event: ${event['type']}\ndata: ${jsonEncode(event)}\n\n',
    );
    send({'type': 'message_start', 'message': <String, Object?>{}});
    send({'type': 'ping'});
    for (final (index, block) in content.indexed) {
      final (start, deltas) = _split(block);
      send({
        'type': 'content_block_start',
        'index': index,
        'content_block': start,
      });
      for (final delta in deltas) {
        send({'type': 'content_block_delta', 'index': index, 'delta': delta});
      }
      send({'type': 'content_block_stop', 'index': index});
    }
    await response.flush();
    if (hang) {
      await response.done;
      return;
    }
    if (!breakOff) {
      send({
        'type': 'message_delta',
        'delta': {'stop_reason': stopReason},
      });
      send({'type': 'message_stop'});
    }
    await response.close();
  });

  static Iterable<String> _halves(String text) => [
    text.substring(0, text.length ~/ 2),
    text.substring(text.length ~/ 2),
  ];

  static (Map<String, Object?>, List<Map<String, Object?>>) _split(
    Map<String, Object?> block,
  ) => switch (block['type']) {
    'text' => (
      {'type': 'text', 'text': ''},
      [
        for (final piece in _halves(block['text'] as String))
          {'type': 'text_delta', 'text': piece},
      ],
    ),
    'thinking' => (
      {'type': 'thinking', 'thinking': '', 'signature': ''},
      [
        for (final piece in _halves(block['thinking'] as String))
          {'type': 'thinking_delta', 'thinking': piece},
        {'type': 'signature_delta', 'signature': block['signature']},
      ],
    ),
    'tool_use' => (
      {...block, 'input': <String, Object?>{}},
      [
        for (final piece in _halves(jsonEncode(block['input'])))
          {'type': 'input_json_delta', 'partial_json': piece},
      ],
    ),
    _ => (block, const []),
  };
}
