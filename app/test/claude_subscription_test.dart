import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rdbg_app/assistant/claude_api.dart';
import 'package:rdbg_app/assistant/claude_login.dart';
import 'package:rdbg_app/assistant/model_api.dart';
import 'package:rdbg_app/assistant/plan.dart';

import 'support/mock_claude.dart';

class _Collector implements ReplyListener {
  final buffer = StringBuffer();
  @override
  void restarted() {}
  @override
  void text(String delta) => buffer.write(delta);
  @override
  void progress(String delta) {}
}

/// A token endpoint that records the bodies it receives and replays answers.
class _TokenServer {
  _TokenServer._(this._server) {
    _server.listen(_answer);
  }

  static Future<_TokenServer> start() async =>
      _TokenServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final bodies = <Map<String, Object?>>[];
  final answers = <Map<String, Object?>>[];
  int status = 200;

  Uri get uri => Uri.parse('http://127.0.0.1:${_server.port}/v1/oauth/token');
  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    bodies.add(
      jsonDecode(await utf8.decodeStream(request)) as Map<String, Object?>,
    );
    request.response.statusCode = status;
    request.response.write(jsonEncode(answers.removeAt(0)));
    await request.response.close();
  }
}

void main() {
  test('the sign-in URL carries PKCE and the Claude Code client id', () async {
    final flow = await ClaudeLogin(http.Client()).start();
    expect(flow.url.host, 'claude.ai');
    final query = flow.url.queryParameters;
    expect(query['client_id'], '9d1c250a-e61b-44d9-88ed-5944d1962f5e');
    expect(query['code_challenge_method'], 'S256');
    expect(query['code_challenge'], isNotEmpty);
    expect(query['state'], isNotEmpty);
    expect(query['redirect_uri'], contains('console.anthropic.com'));
  });

  group('with a token server', () {
    late _TokenServer server;
    late ClaudeLogin login;

    setUp(() async {
      server = await _TokenServer.start();
      login = ClaudeLogin(http.Client(), tokenUrl: server.uri);
    });
    tearDown(() => server.close());

    test('exchange splits code#state and stores the tokens', () async {
      server.answers.add({
        'access_token': 'acc-1',
        'refresh_token': 'ref-1',
        'expires_in': 3600,
      });
      final flow = await login.start();
      final tokens = await flow.complete('the-code#the-state');
      expect(tokens.access, 'acc-1');
      expect(tokens.refresh, 'ref-1');
      expect(tokens.isFresh, true);
      final body = server.bodies.single;
      expect(body['grant_type'], 'authorization_code');
      expect(body['code'], 'the-code');
      expect(body['state'], 'the-state');
      expect(
        challengeOf(body['code_verifier']! as String),
        flow.url.queryParameters['code_challenge'],
      );
    });

    test('refresh keeps the old refresh token when none comes back', () async {
      server.answers.add({'access_token': 'acc-2', 'expires_in': 3600});
      final tokens = await login.refresh(
        PlanTokens(
          access: 'acc-1',
          refresh: 'ref-old',
          expiresAt: DateTime(2020),
        ),
      );
      expect(tokens.access, 'acc-2');
      expect(tokens.refresh, 'ref-old');
      expect(server.bodies.single['grant_type'], 'refresh_token');
    });

    test('a failing exchange is reported, not thrown raw', () async {
      server
        ..status = 400
        ..answers.add({'error': 'invalid_grant'});
      final flow = await login.start();
      await expectLater(
        flow.complete('bad#state'),
        throwsA(isA<AssistantException>()),
      );
    });
  });

  group('a subscription request', () {
    late MockClaude claude;
    late http.Client client;

    setUp(() async {
      claude = await MockClaude.start();
      client = http.Client();
      addTearDown(client.close);
    });
    tearDown(() => claude.close());

    Future<void> send(ClaudeAuth auth) {
      claude.replyWith([
        {'type': 'text', 'text': 'ok'},
      ], 'end_turn');
      return ClaudeApi(
        auth: auth,
        model: 'claude-opus-5-6',
        client: client,
        endpoint: claude.uri,
      ).send(
        const ModelRequest(
          chat: 'chat',
          system: 'BASE PROMPT',
          tools: [],
          messages: [
            {'role': 'user', 'content': 'hi'},
          ],
        ),
        listener: _Collector(),
        stop: Completer<void>().future,
      );
    }

    test('signs in with a Bearer token and both betas, not a key', () async {
      await send(SubscriptionAuth(() async => 'tok-abc'));
      expect(claude.headers.first['authorization'], 'Bearer tok-abc');
      expect(claude.headers.first['x-api-key'], isNull);
      final beta = claude.headers.first['anthropic-beta']!;
      expect(beta, contains('oauth-2025-04-20'));
      expect(beta, contains('server-side-fallback-2026-07-01'));
    });

    test('leads the system prompt with the Claude Code identity', () async {
      await send(SubscriptionAuth(() async => 'tok-abc'));
      final system = claude.bodies.first['system'] as List;
      expect(system.first, {
        'type': 'text',
        'text': "You are Claude Code, Anthropic's official CLI for Claude.",
      });
      expect(system[1], {'type': 'text', 'text': 'BASE PROMPT'});
    });

    test('the token closure is read for every attempt', () async {
      var calls = 0;
      await send(SubscriptionAuth(() async => 'tok-${++calls}'));
      expect(calls, 1);
      expect(claude.headers.first['authorization'], 'Bearer tok-1');
    });

    test('an API key still goes as x-api-key with a plain system', () async {
      await send(const ApiKeyAuth('sk-test'));
      expect(claude.headers.first['x-api-key'], 'sk-test');
      expect(claude.headers.first['authorization'], isNull);
      expect(claude.bodies.first['system'], 'BASE PROMPT');
    });
  });
}
