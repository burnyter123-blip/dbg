import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'assistant/claude_api.dart';
import 'assistant/claude_oauth.dart';

/// How the app proves who it is to the Claude API.
enum ClaudeAuthMethod { apiKey, subscription }

/// How the live view uses the slow link: many pictures or detailed ones.
enum ScreenQuality {
  smooth('Smooth', 10),
  balanced('Balanced', 5),
  sharp('Sharp', 2);

  const ScreenQuality(this.title, this.framesPerSecond);

  final String title;
  final int framesPerSecond;
}

/// Storage for the API key and the MCP token.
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

  static const _apiKeyName = 'anthropic_api_key';
  static const _subscriptionName = 'claude_subscription';
  static const _mcpTokenName = 'mcp_token';
  static const defaultMcpPort = 47610;

  static Future<Settings> load(SecretStore secrets) async {
    final settings = Settings._(await SharedPreferences.getInstance(), secrets);
    try {
      settings._apiKey = await secrets.read(_apiKeyName);
      settings._subscription = _readSubscription(
        await secrets.read(_subscriptionName),
      );
      settings._mcpToken = await secrets.read(_mcpTokenName);
    } on PlatformException {
      settings.secretProblem = _noKeyring;
    }
    return settings;
  }

  static ClaudeTokens? _readSubscription(String? stored) {
    if (stored == null) return null;
    try {
      return ClaudeTokens.fromJson(jsonDecode(stored) as Map<String, Object?>);
    } on FormatException {
      return null;
    }
  }

  static const _noKeyring =
      'The system cannot store secrets right now. They are kept until the app '
      'closes.';

  final SharedPreferences _preferences;
  final SecretStore _secrets;
  String? _apiKey;
  ClaudeTokens? _subscription;
  String? _mcpToken;

  /// Set when secrets cannot be stored. They are never written elsewhere.
  String? secretProblem;

  String? get apiKey => _apiKey;
  String? get mcpToken => _mcpToken;

  /// The connected Claude subscription, if any.
  ClaudeTokens? get subscription => _subscription;

  /// Whether the operator chose the API key or their Claude subscription.
  ClaudeAuthMethod get claudeAuthMethod => ClaudeAuthMethod.values.firstWhere(
    (method) => method.name == _preferences.getString('claude_auth'),
    orElse: () => ClaudeAuthMethod.apiKey,
  );

  set claudeAuthMethod(ClaudeAuthMethod method) {
    _preferences.setString('claude_auth', method.name);
    notifyListeners();
  }

  /// Whether the chosen way of reaching Claude is ready to use.
  bool get claudeReady => switch (claudeAuthMethod) {
    ClaudeAuthMethod.apiKey => _apiKey != null,
    ClaudeAuthMethod.subscription => _subscription != null,
  };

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

  Future<void> setApiKey(String? value) {
    _apiKey = value;
    return _writeSecret(_apiKeyName, value);
  }

  Future<void> setSubscription(ClaudeTokens? tokens) {
    _subscription = tokens;
    return _writeSecret(_subscriptionName, tokens?.toJson());
  }

  Future<void> setMcpToken(String value) {
    _mcpToken = value;
    return _writeSecret(_mcpTokenName, value);
  }

  ClaudeModel get model => claudeModels.firstWhere(
    (model) => model.id == _preferences.getString('model'),
    orElse: () => claudeModels.first,
  );

  set model(ClaudeModel model) {
    _preferences.setString('model', model.id);
    notifyListeners();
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

  /// Whether Claude may see the screen and use the pointer, through the
  /// assistant or as an MCP client.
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
