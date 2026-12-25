import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'model_api.dart';
import 'plan.dart';

/// Lets the app use a Claude Pro or Max subscription without an API key, the
/// same way the Claude Code CLI does. Anthropic shows the operator a code to
/// paste back.
class ClaudeLogin implements PlanLogin {
  ClaudeLogin(this._client, {Uri? tokenUrl})
    : _tokenUrl =
          tokenUrl ?? Uri.parse('https://console.anthropic.com/v1/oauth/token');

  final http.Client _client;
  final Uri _tokenUrl;

  // The public identifier the Claude Code CLI uses for this flow.
  static const _clientId = '9d1c250a-e61b-44d9-88ed-5944d1962f5e';
  static final _authorize = Uri.parse('https://claude.ai/oauth/authorize');
  static const _redirect = 'https://console.anthropic.com/oauth/code/callback';
  static const _scope = 'org:create_api_key user:profile user:inference';

  @override
  Future<SignIn> start() async {
    final verifier = randomWord();
    final state = randomWord();
    final url = _authorize.replace(
      queryParameters: {
        'code': 'true',
        'client_id': _clientId,
        'response_type': 'code',
        'redirect_uri': _redirect,
        'scope': _scope,
        'code_challenge': challengeOf(verifier),
        'code_challenge_method': 'S256',
        'state': state,
      },
    );
    return _ClaudeSignIn(this, url, verifier, state);
  }

  @override
  Future<PlanTokens> refresh(PlanTokens tokens) => _post(
    {
      'grant_type': 'refresh_token',
      'refresh_token': tokens.refresh,
      'client_id': _clientId,
    },
    'The subscription session expired. Reconnect it in the settings.',
    refresh: tokens.refresh,
  );

  @override
  Future<void> revoke(PlanTokens tokens) async {}

  Future<PlanTokens> _post(
    Map<String, Object?> body,
    String failure, {
    String? refresh,
  }) async {
    final http.Response response;
    try {
      response = await _client.post(
        _tokenUrl,
        headers: const {'content-type': 'application/json'},
        body: jsonEncode(body),
      );
    } on http.ClientException catch (error) {
      throw AssistantException('Cannot reach Claude sign-in: ${error.message}');
    }
    if (response.statusCode != 200) throw AssistantException(failure);
    final json = jsonDecode(response.body) as Map<String, Object?>;
    if (json['access_token'] == null) throw AssistantException(failure);
    return PlanTokens.fromResponse(json, refresh: refresh);
  }
}

class _ClaudeSignIn implements SignIn {
  _ClaudeSignIn(this._login, this.url, this._verifier, this._state);

  final ClaudeLogin _login;
  final String _verifier;
  final String _state;

  @override
  final Uri url;

  @override
  Future<String> get arrival => Completer<String>().future;

  /// Takes `code#state`.
  @override
  Future<PlanTokens> complete(String answer) async {
    final [code, ...rest] = answer.trim().split('#');
    if (code.isEmpty) throw const AssistantException('That code is empty.');
    return _login._post({
      'grant_type': 'authorization_code',
      'code': code,
      'state': rest.firstOrNull ?? _state,
      'client_id': ClaudeLogin._clientId,
      'redirect_uri': ClaudeLogin._redirect,
      'code_verifier': _verifier,
    }, 'The code could not be used. It may be wrong or expired.');
  }

  @override
  Future<void> close() async {}
}
