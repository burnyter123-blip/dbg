import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'assistant/claude_api.dart';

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
  static const _mcpTokenName = 'mcp_token';
  static const defaultMcpPort = 47610;

  static Future<Settings> load(SecretStore secrets) async {
    final settings = Settings._(await SharedPreferences.getInstance(), secrets);
    try {
      settings._apiKey = await secrets.read(_apiKeyName);
      settings._mcpToken = await secrets.read(_mcpTokenName);
    } on PlatformException {
      settings.secretProblem = _noKeyring;
    }
    return settings;
  }

  static const _noKeyring =
      'The system cannot store secrets right now. They are kept until the app '
      'closes.';

  final SharedPreferences _preferences;
  final SecretStore _secrets;
  String? _apiKey;
  String? _mcpToken;

  /// Set when secrets cannot be stored. They are never written elsewhere.
  String? secretProblem;

  String? get apiKey => _apiKey;
  String? get mcpToken => _mcpToken;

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
