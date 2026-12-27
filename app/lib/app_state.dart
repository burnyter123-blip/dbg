import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'actions/action.dart';
import 'actions/library.dart';
import 'actions/runner.dart';
import 'assistant/answer.dart';
import 'assistant/chat_store.dart';
import 'assistant/conversation.dart';
import 'assistant/providers.dart';
import 'catalog.dart';
import 'core/backend.dart';
import 'link/device_link.dart';
import 'link/simulated_link.dart';
import 'network.dart';
import 'platform/platform_services.dart';
import 'usb/dongle_update.dart';
import 'rescue/rescue.dart';
import 'screen/remote_screen.dart';
import 'settings.dart';

enum LinkPhase { disconnected, connecting, connected }

class DeviceStatus {
  const DeviceStatus({
    required this.os,
    required this.layout,
    required this.layouts,
    required this.agentConnected,
    required this.image,
    required this.imageIsDisc,
    required this.firmware,
    required this.cardPresent,
    required this.network,
  });

  factory DeviceStatus.fromJson(Map<String, Object?> json) => DeviceStatus(
    os: json['os'] as String,
    layout: json['layout'] as String,
    layouts: (json['layouts'] as List?)?.cast<String>() ?? const ['de', 'us'],
    agentConnected: json['agent_connected'] as bool,
    image: json['msc_image'] as String,
    imageIsDisc: json['msc_as'] == 'disc',
    firmware: json['firmware'] as String,
    cardPresent: json['sd_present'] as bool,
    network: switch (json['network']) {
      final Map<String, Object?> network => NetworkStatus.fromJson(network),
      _ => null,
    },
  );

  final String os;
  final String layout;
  final List<String> layouts;
  final bool agentConnected;
  final String image;
  final bool imageIsDisc;
  final String firmware;
  final bool cardPresent;

  final NetworkStatus? network;

  bool get isBootDrive =>
      image != 'agent' && image != 'tools' && image != 'none';

  bool get isRescueDrive => image == 'rescue';

  bool get hasImageIn => isBootDrive && !isRescueDrive;
}

class AgentInfo {
  const AgentInfo({
    required this.name,
    required this.os,
    required this.osVersion,
    required this.arch,
    required this.user,
    required this.elevated,
    required this.shells,
    required this.session,
  });

  factory AgentInfo.fromJson(Map<String, Object?> json) => AgentInfo(
    name: json['name'] as String,
    os: json['os'] as String,
    osVersion: json['os_version'] as String,
    arch: json['arch'] as String,
    user: json['user'] as String,
    elevated: json['elevated'] as bool,
    shells: (json['shells'] as List).cast<String>(),
    session: json['session'] as String,
  );

  final String name;
  final String os;
  final String osVersion;
  final String arch;
  final String user;
  final bool elevated;
  final List<String> shells;

  final String session;

  bool get isWindows => os == 'windows';
  String get rights => switch ((isWindows, elevated)) {
    (true, true) => 'administrator',
    (true, false) => 'not administrator',
    (false, true) => 'root',
    (false, false) => 'not root',
  };
}

enum ActivityState { running, done, failed, stopped }

class ActivityEntry {
  ActivityEntry(this.id, this.source, this.tool, this.arguments)
    : started = DateTime.now();

  final int id;

  final String source;
  final String tool;
  final Map<String, Object?> arguments;
  final DateTime started;
  ActivityState state = ActivityState.running;
  String result = '';
  Duration duration = Duration.zero;

  bool get isWatching => source == 'app';
}

class AppState extends ChangeNotifier {
  AppState({
    required this.backend,
    required this.settings,
    required this.platform,
    this.simulator,
    this.dongleUpdate,
    http.Client? httpClient,
    this.claudeEndpoint,
  }) : _httpClient = httpClient ?? http.Client(),
       bluetooth = platform.createBluetooth() {
    conversation = _createConversation();
    platform.disconnectRequests.listen((_) => disconnect());
    settings.addListener(notifyListeners);
    actions.addListener(notifyListeners);
    rescue.addListener(notifyListeners);
    unawaited(_loadFiles());
    backend.events.listen(_onEvent);
    simulator?.log.listen((line) {
      simulatorLog.add(line);
      if (simulatorLog.length > 200) simulatorLog.removeAt(0);
      notifyListeners();
    });
    unawaited(_startBackend());
  }

  Future<void> _loadFiles() async {
    final data = await platform.dataDirectory();
    unawaited(chats.load(Directory('${data.path}/chats')));
    actions.load(
      Directory('${data.path}/actions'),
      Directory('${data.path}/sources'),
    );
  }

  Future<void> _startBackend() async {
    try {
      final json = await backend.call('catalog') as Map<String, Object?>;
      catalog = Catalog.fromJson(json);
      notifyListeners();
      await _sendScreenAccess();
    } on BackendException catch (exception) {
      problem = exception.message;
      notifyListeners();
    }
    if (platform.offersMcpServer && settings.mcpEnabled) await startMcp();
  }

  static const _maxActivity = 500;
  static const _screenTools = {'screenshot', 'pointer'};

  final Backend backend;
  final Settings settings;
  final PlatformServices platform;
  final DeviceTransport bluetooth;

  final SimulatedTransport? simulator;

  final DongleUpdate? dongleUpdate;
  final Uri? claudeEndpoint;
  final http.Client _httpClient;
  late final providers = Providers(
    settings,
    _httpClient,
    claudeEndpoint: claudeEndpoint,
  );
  final chats = ChatStore();

  late final screen = RemoteScreen(
    backend,
    settings,
    isPhone: platform.isPhone,
  );

  Conversation _createConversation() => Conversation(
    backend,
    withoutTools: {
      if (platform.isPhone) ...const {'upload', 'download'},
      if (!settings.screenAccess) ..._screenTools,
    },
    mayUse: _mayUse,
    onChanged: _saveChat,
  );

  bool _mayUse(String tool) =>
      settings.screenAccess || !_screenTools.contains(tool);

  void _saveChat(Conversation chat) {
    if (settings.keepsChats) chats.save(chat);
  }

  Future<void> _sendScreenAccess() =>
      backend.call('set_screen_access', {'allowed': settings.screenAccess});

  Future<void> setScreenAccess(bool allowed) async {
    settings.screenAccess = allowed;
    if (conversation.items.isEmpty) conversation = _createConversation();
    notifyListeners();
    await _sendScreenAccess();
  }

  late final actions = ActionLibrary(_httpClient);

  late final rescue = Rescue(backend);

  PcAction? openAction;

  String? editedAction;

  ActionRun? run;

  String? get system => agent?.os ?? status?.os;

  void showAction(PcAction? action) {
    openAction = action;
    notifyListeners();
  }

  void editAction(String? id) {
    editedAction = id;
    notifyListeners();
  }

  void runAction(PcAction action, Map<String, Object> answers) {
    if (run?.isRunning ?? false) return;
    final started = run = ActionRun(
      action,
      answers,
      backend: backend,
      isWindows: () => system == 'windows',
      assistant: ProviderAssistant(providers.current),
    )..addListener(notifyListeners);
    unawaited(started.start());
  }

  void closeRun() {
    run = null;
    notifyListeners();
  }

  late Conversation conversation;
  LinkPhase phase = LinkPhase.disconnected;
  FoundDevice? device;
  bool isSimulated = false;
  DeviceLink? _link;
  bool _closing = false;
  DeviceStatus? status;
  AgentInfo? agent;
  Catalog? catalog;

  String? problem;

  String? connectionNote;

  final activity = <ActivityEntry>[];
  final simulatorLog = <String>[];

  bool mcpRunning = false;
  String? mcpProblem;

  bool get agentIsConnecting =>
      agent == null &&
      ((status?.agentConnected ?? false) || _agentAbsence != null);
  static const _reopenTime = Duration(seconds: 4);
  Timer? _agentAbsence;

  void _watchAgent({required bool was, required bool now}) {
    if (now || status == null) {
      _agentAbsence?.cancel();
      _agentAbsence = null;
    } else if (was) {
      _agentAbsence = Timer(_reopenTime, () {
        _agentAbsence = null;
        notifyListeners();
      });
    }
  }

  Iterable<ActivityEntry> get running => activity.where(
    (entry) => entry.state == ActivityState.running && !entry.isWatching,
  );

  Future<void> leaveRescue({required bool restart}) async {
    if (isSimulated) {
      throw const BackendException('The simulated PC cannot do this.');
    }
    await backend.operate('run_command', {
      'command': restart ? 'reboot' : 'poweroff',
    });
  }

  void _onEvent(Map<String, Object?> event) {
    switch (event['event']) {
      case 'screen' || 'screen_ended':
        return;
      case 'device':
        final json = event['status'] as Map<String, Object?>?;
        final hadStatus = status != null;
        final hadAgent = status?.agentConnected ?? false;
        status = json == null ? null : DeviceStatus.fromJson(json);
        _watchAgent(was: hadAgent, now: status?.agentConnected ?? false);
        if (!hadStatus && status != null) unawaited(_sendChoice());
      case 'agent':
        final json = event['agent'] as Map<String, Object?>?;
        agent = json == null ? null : AgentInfo.fromJson(json);
        rescue.agentChanged(agent);
        if (agent == null) screen.lost();
      case 'activity':
        _onActivity(event);
      case 'device_problem':
        problem = event['message'] as String;
      case 'link_broken':
        problem = event['message'] as String;
        unawaited(disconnect());
    }
    notifyListeners();
  }

  String _withoutSecrets(String text) => run?.hide(text) ?? text;

  void _onActivity(Map<String, Object?> event) {
    final id = event['id'] as int;
    final state = ActivityState.values.byName(event['state'] as String);
    if (state == ActivityState.running) {
      activity.insert(
        0,
        ActivityEntry(id, event['source'] as String, event['tool'] as String, {
          for (final MapEntry(:key, :value)
              in (event['arguments'] as Map<String, Object?>).entries)
            key: value is String ? _withoutSecrets(value) : value,
        }),
      );
      if (activity.length > _maxActivity) activity.removeLast();
      return;
    }
    for (final entry in activity) {
      if (entry.id == id) {
        entry
          ..state = state
          ..result = _withoutSecrets(event['result'] as String)
          ..duration = Duration(milliseconds: event['milliseconds'] as int);
        return;
      }
    }
  }

  Future<void> connect(DeviceTransport transport, FoundDevice found) async {
    phase = LinkPhase.connecting;
    device = found;
    problem = null;
    notifyListeners();
    try {
      final link = _link = await transport.connect(found);
      isSimulated = identical(transport, simulator);
      phase = LinkPhase.connected;
      backend.attach(link);
      unawaited(link.closed.then((_) => _onClosed()));
      unawaited(_keepConnection(found.name));
    } on LinkException catch (exception) {
      phase = LinkPhase.disconnected;
      problem = exception.message;
    }
    notifyListeners();
  }

  Future<void> _keepConnection(String name) async {
    final note = await platform.connectionStarted(name);
    if (phase != LinkPhase.connected) return;
    connectionNote = note;
    notifyListeners();
  }

  void _onClosed() {
    unawaited(platform.connectionEnded());
    connectionNote = null;
    if (!_closing) problem ??= 'The connection to ${device!.name} ended.';
    _closing = false;
    _link = null;
    phase = LinkPhase.disconnected;
    isSimulated = false;
    status = null;
    _watchAgent(was: false, now: false);
    agent = null;
    rescue.agentChanged(null);
    screen.lost();
    notifyListeners();
  }

  Future<void> disconnect() async {
    if (_link == null) return;
    _closing = true;
    await _link!.close();
  }

  List<PcChoice> get choices => [
    for (final (id, desktop) in settings.systems)
      if (catalog?.find(id) case final system?)
        PcChoice(
          system,
          system.desktops.where((other) => other.id == desktop).firstOrNull,
        ),
  ];

  PcChoice? get choice => choices.firstOrNull;

  KeyboardLayout? get keyboard => _keyboard(status?.layout);

  String get keyboardName =>
      keyboard?.name ?? status?.layout.toUpperCase() ?? 'unknown';

  List<KeyboardLayout> get keyboards => [
    for (final keyboard in catalog?.keyboards ?? const <KeyboardLayout>[])
      if (status?.layouts.contains(keyboard.id) ?? false) keyboard,
  ];

  List<KeyboardLayout> get recentKeyboards => [
    for (final id in settings.keyboards)
      if (status?.layouts.contains(id) ?? false) ?_keyboard(id),
  ];

  KeyboardLayout? _keyboard(String? id) =>
      catalog?.keyboards.where((keyboard) => keyboard.id == id).firstOrNull;

  Future<void> setKeyboard(KeyboardLayout keyboard) async {
    await backend.operate('set_layout', {'layout': keyboard.id});
    settings.rememberKeyboard(keyboard.id);
  }

  Future<void> choose(PcChoice choice) {
    settings.rememberSystem(choice.system.id, choice.desktop?.id);
    return _sendChoice();
  }

  Future<void> _sendChoice() async {
    final choice = this.choice;
    if (choice == null || status == null) return;
    try {
      await backend.call('choose_system', {
        'system': choice.system.id,
        'desktop': ?choice.desktop?.id,
      });
    } on BackendException catch (exception) {
      problem = exception.message;
      notifyListeners();
    }
  }

  void stopEverything() {
    run?.stop();
    conversation.stop();
    backend.request('stop_all').result.ignore();
  }

  void newConversation() {
    conversation.stop();
    conversation = _createConversation();
    notifyListeners();
  }

  Future<void> openChat(String id) async {
    final summary = chats[id];
    if (summary == null || id == conversation.id) return;
    try {
      final stored = await chats.read(id);
      final opened = Conversation.restore(
        backend,
        summary,
        stored,
        mayUse: _mayUse,
        onChanged: _saveChat,
      );
      conversation.stop();
      conversation = opened;
    } on Object catch (error) {
      debugPrint('$error');
      throw const BackendException('This chat cannot be read.');
    }
    notifyListeners();
  }

  void renameChat(String id, String title) {
    chats.rename(id, title);
    if (conversation.id == id) conversation.title = title;
    notifyListeners();
  }

  void deleteChat(String id) {
    chats.delete(id);
    if (conversation.id == id) newConversation();
  }

  void deleteAllChats() {
    final isKept = chats[conversation.id] != null;
    chats.deleteAll();
    if (isKept) newConversation();
  }

  Future<void> say(String text) =>
      conversation.say(text, providers.current(), client: agent?.name);

  Future<void> retry() => conversation.retry(providers.current());

  Future<void> startMcp() async {
    mcpProblem = null;
    if (settings.mcpToken == null) await renewMcpToken();
    try {
      await backend.call('mcp_start', {
        'port': settings.mcpPort,
        'token': settings.mcpToken,
      });
      mcpRunning = true;
    } on BackendException catch (exception) {
      mcpRunning = false;
      mcpProblem = exception.message;
    }
    notifyListeners();
  }

  Future<void> stopMcp() async {
    await backend.call('mcp_stop');
    mcpRunning = false;
    notifyListeners();
  }

  Future<void> renewMcpToken() async {
    await settings.setMcpToken(await backend.call('new_token') as String);
    if (mcpRunning) await startMcp();
  }

  String mcpCommand({required bool showToken}) =>
      'claude mcp add --transport http rdbg '
      'http://127.0.0.1:${settings.mcpPort}/mcp '
      '--header "Authorization: Bearer '
      '${showToken ? settings.mcpToken : '•' * 12}"';
}
