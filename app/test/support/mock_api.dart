import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A server on localhost that plays back prepared answers, and streams a list
/// as events.
class MockApi {
  MockApi._(this._server) {
    _server.listen(_answer);
  }

  static Future<MockApi> start() async =>
      MockApi._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  /// A status and what is sent with it.
  final answers = <(int, Object)>[];
  final requests = <(String, String?)>[];
  final bodies = <Object?>[];

  Uri at(String path) => Uri.parse('http://127.0.0.1:${_server.port}$path');
  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    requests.add((
      '${request.method} ${request.uri.path}',
      request.headers.value('authorization'),
    ));
    final body = await utf8.decodeStream(request);
    final isForm = request.headers.contentType?.subType.contains('form');
    bodies.add(
      body.isEmpty
          ? null
          : isForm ?? false
          ? Uri.splitQueryString(body)
          : jsonDecode(body),
    );
    final (status, content) = answers.removeAt(0);
    final response = request.response..statusCode = status;
    if (content is List) {
      response.headers.contentType = ContentType('text', 'event-stream');
      for (final event in content) {
        response.write('data: ${jsonEncode(event)}\n\n');
      }
      response.write('data: [DONE]\n\n');
    } else {
      response.write(jsonEncode(content));
    }
    await response.close();
  }
}
