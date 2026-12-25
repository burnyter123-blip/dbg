import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'model_api.dart';
import 'plan.dart';

/// "Sign in with ChatGPT" for open-source apps that run on the device of their
/// user: the ChatGPT plan pays for the requests. OpenAI registers the app
/// during the first sign-in, and the browser returns to a port of this device.
///
/// https://developers.openai.com/siwc/token-sharing-open-source
class ChatGptLogin implements PlanLogin {
  ChatGptLogin(this._client, {required this.host, Uri? server})
    : _server = server ?? Uri.parse('https://auth.openai.com');

  final http.Client _client;
  final Uri _server;

  /// Names this installation, and nothing about it or its user.
  final String host;

  static const _port = 1455;
  static const _path = '/auth/callback';
  static const _planScope = 'chatgpt.tokens.use.direct';
  static const _resource = 'https://api.openai.com/v1';

  @override
  Future<SignIn> start() async {
    HttpServer browser;
    try {
      browser = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
    } on SocketException {
      browser = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    }
    final verifier = randomWord();
    final state = randomWord();
    final redirect = 'http://127.0.0.1:${browser.port}$_path';
    final url = _server.replace(
      path: '/api/accounts/authorize',
      queryParameters: {
        'client_id': 'dynamic_agent_client',
        'agent_name_hint': 'rdbg',
        'ext_agent_host_id': host,
        'response_type': 'code',
        'redirect_uri': redirect,
        'scope':
            'openid profile email offline_access resource.invoke $_planScope',
        'resource': _resource,
        'state': state,
        'nonce': randomWord(),
        'code_challenge': challengeOf(verifier),
        'code_challenge_method': 'S256',
      },
    );
    return _ChatGptSignIn(this, browser, url, redirect, verifier, state);
  }

  @override
  Future<PlanTokens> refresh(PlanTokens tokens) async =>
      PlanTokens.fromResponse(
        await _post(
          {
            'grant_type': 'refresh_token',
            'client_id': tokens.client!,
            'refresh_token': tokens.refresh,
            'resource': _resource,
          },
          'The sign-in with ChatGPT has expired. Connect the plan again in the '
          'settings.',
        ),
        refresh: tokens.refresh,
        client: tokens.client,
      );

  @override
  Future<void> revoke(PlanTokens tokens) async {
    try {
      final about = await _client.get(
        _server.replace(path: '/.well-known/openid-configuration'),
      );
      if (jsonDecode(about.body) case {
        'revocation_endpoint': final String endpoint,
      }) {
        await _client.post(
          Uri.parse(endpoint),
          body: {
            'token': tokens.refresh,
            'token_type_hint': 'refresh_token',
            'client_id': tokens.client,
          },
        );
      }
    } on Exception {
      // It is forgotten here either way.
    }
  }

  Future<Map<String, Object?>> _post(
    Map<String, String> body,
    String failure,
  ) async {
    final http.Response response;
    try {
      response = await _client.post(
        _server.replace(path: '/api/accounts/oauth/token'),
        body: body,
      );
    } on http.ClientException catch (error) {
      throw AssistantException('Cannot reach OpenAI: ${error.message}');
    }
    if (response.statusCode == 200) {
      final json = jsonDecode(response.body) as Map<String, Object?>;
      if (json['access_token'] != null) return json;
    }
    throw AssistantException(failure);
  }
}

class _ChatGptSignIn implements SignIn {
  _ChatGptSignIn(
    this._login,
    this._browser,
    this.url,
    this._redirect,
    this._verifier,
    this._state,
  ) {
    _browser.listen(_answer);
  }

  final ChatGptLogin _login;
  final HttpServer _browser;
  final String _redirect;
  final String _verifier;
  final String _state;
  final _arrival = Completer<String>();

  @override
  final Uri url;

  @override
  Future<String> get arrival => _arrival.future;

  Future<void> _answer(HttpRequest request) async {
    final isAnswer =
        request.uri.path == ChatGptLogin._path &&
        request.uri.queryParameters['state'] == _state;
    request.response
      ..statusCode = isAnswer ? HttpStatus.ok : HttpStatus.notFound
      ..headers.contentType = ContentType.html
      ..write(isAnswer ? _page : '');
    await request.response.close();
    if (isAnswer && !_arrival.isCompleted) {
      _arrival.complete('${request.uri}');
    }
  }

  static const _page =
      '<!doctype html><meta name="viewport" content="width=device-width">'
      '<title>rdbg</title><style>body{font:18px system-ui;display:grid;'
      'place-items:center;height:90vh;color-scheme:light dark}</style>'
      '<p>You can close this page and go back to rdbg.';

  /// Takes the address that the browser ended on.
  @override
  Future<PlanTokens> complete(String answer) async {
    final query = Uri.tryParse(answer.trim())?.queryParameters ?? const {};
    if (query['state'] != _state) {
      throw const AssistantException(
        'This is not the address of this sign-in. Copy all of it.',
      );
    }
    final code = query['code'];
    final client = query['client_id'];
    if (code == null || client == null) {
      throw AssistantException(
        'ChatGPT did not allow it: '
        '${query['error_description'] ?? query['error'] ?? 'no reason given'}',
      );
    }
    final json = await _login._post({
      'grant_type': 'authorization_code',
      'client_id': client,
      'code': code,
      'code_verifier': _verifier,
      'redirect_uri': _redirect,
      'resource': ChatGptLogin._resource,
    }, 'The sign-in could not be finished. Start it again.');
    final scope = json['scope'] as String? ?? '';
    if (!scope.split(' ').contains(ChatGptLogin._planScope)) {
      throw const AssistantException(
        'ChatGPT signed you in, but did not allow the use of your plan.',
      );
    }
    return PlanTokens.fromResponse(json, client: client);
  }

  @override
  Future<void> close() => _browser.close(force: true);
}
