import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'claude_api.dart';

/// The tokens of a connected Claude subscription. Kept as one secret.
class ClaudeTokens {
  const ClaudeTokens({
    required this.access,
    required this.refresh,
    required this.expiresAt,
  });

  factory ClaudeTokens.fromJson(Map<String, Object?> json) => ClaudeTokens(
    access: json['access'] as String,
    refresh: json['refresh'] as String,
    expiresAt: DateTime.fromMillisecondsSinceEpoch(json['expires_at'] as int),
  );

  /// Builds the tokens from a token endpoint response.
  factory ClaudeTokens.fromResponse(
    Map<String, Object?> json, {
    String? previousRefresh,
  }) {
    final seconds = (json['expires_in'] as num?)?.toInt();
    return ClaudeTokens(
      access: json['access_token'] as String,
      refresh: json['refresh_token'] as String? ?? previousRefresh!,
      expiresAt: DateTime.now().add(Duration(seconds: seconds ?? 3600)),
    );
  }

  final String access;
  final String refresh;
  final DateTime expiresAt;

  /// Whether the access token is still good, with a minute to spare.
  bool get fresh =>
      expiresAt.isAfter(DateTime.now().add(const Duration(seconds: 60)));

  String toJson() => jsonEncode({
    'access': access,
    'refresh': refresh,
    'expires_at': expiresAt.millisecondsSinceEpoch,
  });
}

/// A started sign-in: the page to open, and the secret that completes it.
class ClaudeAuthFlow {
  ClaudeAuthFlow(this.url, this.verifier, this.state);

  final Uri url;
  final String verifier;
  final String state;
}

/// The OAuth flow that lets the app use a Claude Pro or Max subscription
/// without an API key, the same way the Claude Code CLI does. Anthropic shows
/// the operator a code to paste back, so no redirect server is needed.
class ClaudeOAuth {
  ClaudeOAuth(this._client, {Uri? tokenUrl})
    : _tokenUrl = tokenUrl ?? _defaultToken;

  final http.Client _client;
  final Uri _tokenUrl;

  // The public identifier the Claude Code CLI uses for this flow.
  static const _clientId = '9d1c250a-e61b-44d9-88ed-5944d1962f5e';
  static final _authorize = Uri.parse('https://claude.ai/oauth/authorize');
  static final _defaultToken = Uri.parse(
    'https://console.anthropic.com/v1/oauth/token',
  );
  static const _redirect = 'https://console.anthropic.com/oauth/code/callback';
  static const _scope = 'org:create_api_key user:profile user:inference';

  /// Opens a flow: a page the operator signs in on and then copies a code from.
  ClaudeAuthFlow start() {
    final verifier = _randomUrlSafe(32);
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    final state = _randomUrlSafe(32);
    final url = _authorize.replace(
      queryParameters: {
        'code': 'true',
        'client_id': _clientId,
        'response_type': 'code',
        'redirect_uri': _redirect,
        'scope': _scope,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
        'state': state,
      },
    );
    return ClaudeAuthFlow(url, verifier, state);
  }

  /// Trades the pasted `code#state` for tokens.
  Future<ClaudeTokens> exchange(ClaudeAuthFlow flow, String pasted) async {
    final parts = pasted.trim().split('#');
    final code = parts.first;
    if (code.isEmpty) {
      throw const ClaudeException('That code is empty.');
    }
    final state = parts.length > 1 ? parts[1] : flow.state;
    return _post({
      'grant_type': 'authorization_code',
      'code': code,
      'state': state,
      'client_id': _clientId,
      'redirect_uri': _redirect,
      'code_verifier': flow.verifier,
    }, 'The code could not be used. It may be wrong or expired.');
  }

  /// Gets a new access token from the refresh token.
  Future<ClaudeTokens> refresh(String refreshToken) => _post(
    {
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
      'client_id': _clientId,
    },
    'The subscription session expired. Reconnect it in the settings.',
    previousRefresh: refreshToken,
  );

  Future<ClaudeTokens> _post(
    Map<String, Object?> body,
    String failure, {
    String? previousRefresh,
  }) async {
    final http.Response response;
    try {
      response = await _client.post(
        _tokenUrl,
        headers: const {'content-type': 'application/json'},
        body: jsonEncode(body),
      );
    } on http.ClientException catch (error) {
      throw ClaudeException('Cannot reach Claude sign-in: ${error.message}');
    }
    if (response.statusCode != 200) {
      throw ClaudeException(failure);
    }
    final json = jsonDecode(response.body) as Map<String, Object?>;
    if (json['access_token'] == null) {
      throw ClaudeException(failure);
    }
    return ClaudeTokens.fromResponse(json, previousRefresh: previousRefresh);
  }

  static final _random = Random.secure();

  static String _randomUrlSafe(int bytes) => base64Url
      .encode(List.generate(bytes, (_) => _random.nextInt(256)))
      .replaceAll('=', '');
}
