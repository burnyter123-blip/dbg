import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'assistant/claude_api.dart';
import 'assistant/plan.dart';
import 'assistant/providers.dart';

/// How the live view uses the slow link: many pictures or detailed ones.
enum ScreenQuality {
  smooth('Smooth', 10),
  balanced('Balanced', 5),
  sharp('Sharp', 2);

  const ScreenQuality(this.title, this.framesPerSecond);

  final String title;
  final int framesPerSecond;
}

/// Storage for keys and tokens.
abstract interface class SecretStore {
  Future<String?> read(String name);
  Future<void> write(String name, String? value);
}

/// Secret Service on Linux. On Android a file encrypted with a key that never
/// leaves the Keystore.
class SystemSecretStore implements SecretStore {
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String name) => _storage.read(key: name);

  @override
  Future<void> write(String name, String? value) =>
      _storage.write(key: name, value: value);
}

class Settings extends ChangeNotifier {
  Settings._(this._preferences, this._secrets);

  static const _mcpTokenName = 'mcp_token';
  static const defaultMcpPort = 47610;

  // The first two were there before the others.
  static String _keyName(Provider provider) => provider == Provider.claude
      ? 'anthropic_api_key'
      : '${provider.name}_key';
  static String _planName(Provider provider) => provider == Provider.claude
      ? 'claude_subscription'
      : '${provider.name}_plan';

  static Future<Settings> load(SecretStore secrets) async {
    final settings = Settings._(await SharedPreferences.getInstance(), secrets);
    try {
      settings._mcpToken = await secrets.read(_mcpTokenName);
      for (final provider in Provider.values) {
        final key = await secrets.read(_keyName(provider));
        if (key != null) settings._keys[provider] = key;
        if (provider.plan == null) continue;
        final plan = _readPlan(await secrets.read(_planName(provider)));
        if (plan != null) settings._plans[provider] = plan;
      }
    } on PlatformException {
      settings.secretProblem = _noKeyring;
    }
    return settings;
  }

  static PlanTokens? _readPlan(String? stored) {
    if (stored == null) return null;
    try {
      return PlanTokens.fromJson(jsonDecode(stored) as Map<String, Object?>);
    } on FormatException {
      return null;
    }
  }

  static const _noKeyring =
      'The system cannot store secrets right now. They are kept until the app '
      'closes.';

  final SharedPreferences _preferences;
  final SecretStore _secrets;
  final _keys = <Provider, String>{};
  final _plans = <Provider, PlanTokens>{};
  String? _mcpToken;

  /// Set when secrets cannot be stored. They are never written elsewhere.
  String? secretProblem;

  String? get mcpToken => _mcpToken;

  String? keyOf(Provider provider) => _keys[provider];
  PlanTokens? planOf(Provider provider) => _plans[provider];

  /// Whether the operator uses a key or a subscription.
  SignInMethod methodOf(Provider provider) => provider.plan == null
      ? SignInMethod.key
      : switch (_preferences.getString('${provider.name}_auth')) {
          'apiKey' => SignInMethod.key,
          'subscription' => SignInMethod.plan,
          _ =>
            _plans.containsKey(provider) || !_keys.containsKey(provider)
                ? SignInMethod.plan
                : SignInMethod.key,
        };

  /// Of the operator's own server.
  String? addressOf(Provider provider) =>
      _preferences.getString('${provider.name}_address');

  bool isConnected(Provider provider) => provider.hasOwnAddress
      ? addressOf(provider) != null
      : switch (methodOf(provider)) {
          SignInMethod.plan => _plans.containsKey(provider),
          SignInMethod.key => _keys.containsKey(provider),
        };

  Iterable<Provider> get connected => Provider.values.where(isConnected);

  /// The one that answers in the chat.
  Provider get provider {
    final chosen = _preferences.getString('provider');
    final connected = this.connected;
    return connected.where((p) => p.name == chosen).firstOrNull ??
        connected.where((p) => modelOf(p) != null).firstOrNull ??
        connected.firstOrNull ??
        Provider.claude;
  }

  /// Whether a message can be sent.
  bool get isAssistantReady =>
      isConnected(provider) && modelOf(provider) != null;

  Future<void> setKey(Provider provider, String? key, {String? address}) async {
    _preferences.setString('${provider.name}_auth', 'apiKey');
    if (address != null) {
      _preferences.setString('${provider.name}_address', address);
    }
    key == null ? _keys.remove(provider) : _keys[provider] = key;
    await _writeSecret(_keyName(provider), key);
  }

  Future<void> setPlan(Provider provider, PlanTokens tokens) async {
    _preferences.setString('${provider.name}_auth', 'subscription');
    _plans[provider] = tokens;
    await _writeSecret(_planName(provider), tokens.toJson());
  }

  Future<void> forget(Provider provider) async {
    for (final name in ['auth', 'address', 'model', 'models']) {
      _preferences.remove('${provider.name}_$name');
    }
    _keys.remove(provider);
    _plans.remove(provider);
    await _writeSecret(_keyName(provider), null);
    if (provider.plan != null) await _writeSecret(_planName(provider), null);
  }

  /// The models that the provider offered when it was last asked.
  List<ModelInfo> modelsOf(Provider provider) => [
    if (provider == Provider.claude)
      for (final MapEntry(:key, :value) in claudeModels.entries)
        ModelInfo(key, value)
    else
      for (final entry
          in _preferences.getStringList('${provider.name}_models') ?? const [])
        // Ids have no line breaks.
        switch (entry.split('\n')) {
          [final id, final name] => ModelInfo(id, name),
          final parts => ModelInfo(parts.first, parts.first),
        },
  ];

  Future<void> setModels(Provider provider, List<ModelInfo> models) async {
    await _preferences.setStringList('${provider.name}_models', [
      for (final model in models) '${model.id}\n${model.name}',
    ]);
    notifyListeners();
  }

  /// Null while the operator has not chosen one, except for Claude.
  ModelInfo? modelOf(Provider provider) {
    final isClaude = provider == Provider.claude;
    final id =
        _preferences.getString('${provider.name}_model') ??
        (isClaude ? _preferences.getString('model') : null);
    final models = modelsOf(provider);
    return models.where((model) => model.id == id).firstOrNull ??
        (isClaude
            ? models.first
            : id == null
            ? null
            : ModelInfo(id, id));
  }

  /// The model that answers from now on.
  void choose(Provider provider, String model) {
    _preferences
      ..setString('provider', provider.name)
      ..setString('${provider.name}_model', model);
    notifyListeners();
  }

  /// Stands for this installation where a provider wants to tell them apart.
  String get installation {
    final known = _preferences.getString('installation');
    if (known != null) return known;
    final made = 'urn:uuid:${randomUuid()}';
    _preferences.setString('installation', made);
    return made;
  }

  /// Whether chats are stored on this device.
  bool get keepsChats => _preferences.getBool('keep_chats') ?? true;

  set keepsChats(bool keeps) {
    _preferences.setBool('keep_chats', keeps);
    notifyListeners();
  }

  Future<void> _writeSecret(String name, String? value) async {
    // The first write can take a while on Android: it creates the key.
    notifyListeners();
    try {
      await _secrets.write(name, value);
      secretProblem = null;
    } on PlatformException {
      secretProblem = _noKeyring;
    }
    notifyListeners();
  }

  Future<void> setMcpToken(String value) {
    _mcpToken = value;
    return _writeSecret(_mcpTokenName, value);
  }

  static const _maxSystems = 4;

  /// What the operator chose from the catalog, the last one first: the id of
  /// the system and, if it matters, of the desktop.
  List<(String, String?)> get systems => [
    for (final entry in _preferences.getStringList('systems') ?? const [])
      switch (entry.split(' ')) {
        [final system, final desktop] => (system, desktop),
        final parts => (parts.first, null),
      },
  ];

  void rememberSystem(String system, String? desktop) {
    _preferences.setStringList(
      'systems',
      [
        (system, desktop),
        for (final entry in systems)
          if (entry.$1 != system) entry,
      ].take(_maxSystems).map((e) => [e.$1, ?e.$2].join(' ')).toList(),
    );
    notifyListeners();
  }

  ScreenQuality get screenQuality => ScreenQuality.values.firstWhere(
    (quality) => quality.name == _preferences.getString('screen_quality'),
    orElse: () => ScreenQuality.smooth,
  );

  set screenQuality(ScreenQuality quality) {
    _preferences.setString('screen_quality', quality.name);
    notifyListeners();
  }

  /// Whether the assistant may see the screen and use the pointer, in the app
  /// or as an MCP client.
  bool get screenAccess => _preferences.getBool('screen_access') ?? false;

  set screenAccess(bool allowed) {
    _preferences.setBool('screen_access', allowed);
    notifyListeners();
  }

  int get mcpPort => _preferences.getInt('mcp_port') ?? defaultMcpPort;

  set mcpPort(int port) {
    _preferences.setInt('mcp_port', port);
    notifyListeners();
  }

  bool get mcpEnabled => _preferences.getBool('mcp_enabled') ?? false;

  set mcpEnabled(bool enabled) {
    _preferences.setBool('mcp_enabled', enabled);
    notifyListeners();
  }
}
