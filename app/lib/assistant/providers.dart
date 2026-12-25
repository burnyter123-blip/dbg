import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../settings.dart';
import 'chatgpt_login.dart';
import 'claude_api.dart';
import 'claude_login.dart';
import 'completions_api.dart';
import 'model_api.dart';
import 'plan.dart';
import 'responses_api.dart';

/// Who runs the models of the assistant.
enum Provider {
  claude('Claude', 'Anthropic', plan: 'Claude subscription', site: 'claude.ai'),
  chatgpt('ChatGPT', 'OpenAI', plan: 'ChatGPT plan', site: 'openai.com'),
  gemini(
    'Gemini',
    'Google',
    address: 'https://generativelanguage.googleapis.com/v1beta/openai',
  ),
  mistral('Mistral', 'Mistral AI', address: 'https://api.mistral.ai/v1'),
  grok('Grok', 'xAI', address: 'https://api.x.ai/v1'),
  deepseek('DeepSeek', 'DeepSeek', address: 'https://api.deepseek.com/v1'),
  groq('Groq', 'Fast open models', address: 'https://api.groq.com/openai/v1'),
  openrouter(
    'OpenRouter',
    'Models of many providers',
    address: 'https://openrouter.ai/api/v1',
  ),
  ollama(
    'Ollama',
    'Models on your own computer',
    address: 'http://localhost:11434',
    hasOwnAddress: true,
  ),
  compatible(
    'OpenAI-compatible',
    'Any other server, such as LM Studio or vLLM',
    hasOwnAddress: true,
  );

  const Provider(
    this.title,
    this.about, {
    this.plan,
    this.site,
    this.address,
    this.hasOwnAddress = false,
  });

  final String title;
  final String about;

  /// The subscription that can be used instead of a key.
  final String? plan;
  final String? site;

  /// Where it is, or for an own server what is suggested.
  final String? address;

  /// The operator runs the server, and it may need no key.
  final bool hasOwnAddress;
}

enum SignInMethod { plan, key }

class ModelInfo {
  const ModelInfo(this.id, this.name);

  final String id;
  final String name;
}

/// An address as people write it, completed. Null if it is none.
Uri? completeAddress(String text) {
  var address = text.trim().replaceFirst(RegExp(r'/+$'), '');
  if (address.isEmpty) return null;
  if (!address.contains('://')) address = 'http://$address';
  final uri = Uri.tryParse(address);
  if (uri == null || uri.host.isEmpty || !uri.scheme.startsWith('http')) {
    return null;
  }
  return uri.path.isEmpty ? uri.replace(path: '/v1') : uri;
}

/// Connects the providers that the operator has set up.
class Providers {
  Providers(
    this._settings,
    this._client, {
    this.claudeEndpoint,
    Map<Provider, PlanLogin>? logins,
  }) : _logins =
           logins ??
           {
             Provider.claude: ClaudeLogin(_client),
             Provider.chatgpt: ChatGptLogin(
               _client,
               host: _settings.installation,
             ),
           };

  final Settings _settings;
  final http.Client _client;
  final Uri? claudeEndpoint;
  final Map<Provider, PlanLogin> _logins;
  final _refreshing = <Provider, Future<PlanTokens>>{};

  /// What the next message goes to. Only if the settings are ready for it.
  ModelApi current() {
    final provider = _settings.provider;
    final model = _settings.modelOf(provider)!;
    final key = _settings.keyOf(provider);
    final usesPlan = _settings.methodOf(provider) == SignInMethod.plan;
    return switch (provider) {
      Provider.claude => ClaudeApi(
        auth: usesPlan
            ? SubscriptionAuth(() => _token(provider))
            : ApiKeyAuth(key!),
        model: model.id,
        client: _client,
        endpoint: claudeEndpoint,
      ),
      Provider.chatgpt => ResponsesApi(
        token: () => _bearer(provider),
        isPlan: usesPlan,
        model: model.id,
        client: _client,
      ),
      _ => CompletionsApi(
        name: provider.title,
        address: _addressOf(provider),
        apiKey: key,
        model: model.id,
        client: _client,
        needsReply: provider == Provider.mistral,
      ),
    };
  }

  Uri _addressOf(Provider provider) => provider.hasOwnAddress
      ? completeAddress(_settings.addressOf(provider)!)!
      : Uri.parse(provider.address!);

  Future<String> _bearer(Provider provider) async =>
      _settings.methodOf(provider) == SignInMethod.plan
      ? await _token(provider)
      : _settings.keyOf(provider) ?? '';

  /// A valid access token, refreshed once if it has expired even when several
  /// requests ask at the same time.
  Future<String> _token(Provider provider) async {
    final tokens = _settings.planOf(provider);
    if (tokens == null) {
      throw AssistantException('Your ${provider.plan} is not connected.');
    }
    if (tokens.isFresh) return tokens.access;
    final renewed = await (_refreshing[provider] ??= _refresh(
      provider,
      tokens,
    ));
    return renewed.access;
  }

  Future<PlanTokens> _refresh(Provider provider, PlanTokens old) async {
    try {
      final tokens = await _logins[provider]!.refresh(old);
      await _settings.setPlan(provider, tokens);
      return tokens;
    } finally {
      // Not a future that anybody has to wait for.
      _refreshing.remove(provider)?.ignore();
    }
  }

  Future<SignIn> startSignIn(Provider provider) => _logins[provider]!.start();

  /// Finishes a sign-in with what the browser or the operator hands over.
  Future<void> connectPlan(
    Provider provider,
    SignIn signIn,
    String answer,
  ) async {
    await _settings.setPlan(provider, await signIn.complete(answer));
    await loadModels(provider);
  }

  /// Stores a key or an address only if the provider answers with it.
  Future<void> connectKey(
    Provider provider,
    String? key, {
    Uri? address,
  }) async {
    final models = provider == Provider.claude
        ? null
        : await _fetchModels(provider, address ?? _baseOf(provider), key ?? '');
    await _settings.setKey(provider, key, address: address?.toString());
    if (models != null) await _settings.setModels(provider, models);
  }

  Future<void> disconnect(Provider provider) async {
    final tokens = _settings.planOf(provider);
    if (tokens != null) unawaited(_logins[provider]!.revoke(tokens));
    await _settings.forget(provider);
  }

  /// Asks the provider which models it has now, and remembers them.
  Future<void> loadModels(Provider provider) async {
    if (provider == Provider.claude) return;
    final models = await _fetchModels(
      provider,
      provider.hasOwnAddress ? _addressOf(provider) : _baseOf(provider),
      await _bearer(provider),
    );
    await _settings.setModels(provider, models);
  }

  static Uri _baseOf(Provider provider) =>
      Uri.parse(provider.address ?? 'https://api.openai.com/v1');

  Future<List<ModelInfo>> _fetchModels(
    Provider provider,
    Uri base,
    String token,
  ) async {
    final http.Response response;
    try {
      response = await _client
          .get(
            base.replace(path: '${base.path}/models'),
            headers: {if (token.isNotEmpty) 'authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw AssistantException('${provider.title} does not answer.');
    } on http.ClientException catch (error) {
      throw AssistantException(
        'Cannot reach ${provider.title}: ${error.message}',
      );
    } on SocketException catch (error) {
      throw AssistantException(
        'Cannot reach ${provider.title}: ${error.message}',
      );
    }
    if (response.statusCode != 200) {
      final problem = problemIn(utf8.decode(response.bodyBytes));
      throw AssistantException(
        '${provider.title} refused: ${problem ?? 'HTTP ${response.statusCode}'}',
      );
    }
    return readModels(utf8.decode(response.bodyBytes));
  }
}

/// Models that do not chat.
final _otherModels = RegExp(
  'embed|whisper|tts|dall-e|image|audio|speech|transcribe|moderation|realtime|'
  'rerank|sora|veo|babbage|davinci|guard|ocr',
  caseSensitive: false,
);

/// From the answer to `/models`, without those that do not chat.
List<ModelInfo> readModels(String body) {
  final Object? json;
  try {
    json = jsonDecode(body);
  } on FormatException {
    throw const AssistantException(
      'This server does not answer like one of OpenAI. Check the address.',
    );
  }
  final List<Object?> entries = switch (json) {
    {'models': final List<Object?> models} => models,
    {'data': final List<Object?> models} => models,
    final List<Object?> models => models,
    _ => const [],
  };
  final all = {
    for (final entry in entries.whereType<Map<String, Object?>>())
      if (entry['visibility'] == null || entry['visibility'] == 'list')
        if ((entry['slug'] ?? entry['id'] ?? entry['name'])
            case final String id)
          // Gemini names its models like files.
          id.replaceFirst('models/', ''):
              (entry['display_name'] ?? entry['name']) as String? ??
              id.replaceFirst('models/', ''),
  };
  final chatting = {
    for (final MapEntry(:key, :value) in all.entries)
      if (!_otherModels.hasMatch(key)) key: value,
  };
  final models = [
    for (final MapEntry(:key, :value)
        in (chatting.isEmpty ? all : chatting).entries)
      ModelInfo(key, value.replaceFirst('models/', '')),
  ];
  return models
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}
