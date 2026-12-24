import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'actions/action.dart';
import 'actions/library.dart';
import 'actions/runner.dart';
import 'assistant/claude_api.dart';
import 'assistant/claude_oauth.dart';
import 'assistant/conversation.dart';
import 'catalog.dart';
import 'core/backend.dart';
import 'link/device_link.dart';
import 'link/simulated_link.dart';
import 'platform/platform_services.dart';
import 'rescue/rescue.dart';
import 'screen/remote_screen.dart';
import 'settings.dart';

enum LinkPhase { disconnected, connecting, connected }

class DeviceStatus {
  const DeviceStatus({
    required this.os,
    required this.layout,
    required this.agentConnected,
    required this.image,
    required this.firmware,
    required this.cardPresent,
  });

  factory DeviceStatus.fromJson(Map<String, Object?> json) => DeviceStatus(
    os: json['os'] as String,
    layout: json['layout'] as String,
    agentConnected: json['agent_connected'] as bool,
    image: json['msc_image'] as String,
    firmware: json['firmware'] as String,
    cardPresent: json['sd_present'] as bool,
  );

  final String os;
  final String layout;
  final bool agentConnected;
  final String image;
  final String firmware;
  final bool cardPresent;

  /// The drive is an image that the PC can start from.
  bool get isBootDrive => image != 'agent' && image != 'none';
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

  /// Changes with every start of the agent.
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

  /// `operator`, `assistant`, `mcp` or `app`.
  final String source;
  final String tool;
  final Map<String, Object?> arguments;
  final DateTime started;
  ActivityState state = ActivityState.running;
  String result = '';
  Duration duration = Duration.zero;

  /// The app itself, which only looks at what happens on the PC.
  bool get isWatching => source == 'app';
}

/// The state behind all pages.
class AppState extends ChangeNotifier {
  AppState({
    required this.backend,
    required this.settings,
    required this.platform,
    this.simulator,
    http.Client? httpClient,
    this.claudeEndpoint,
  }) : _httpClient = httpClient ?? http.Client(),
       bluetooth = platform.createBluetooth() {
    conversation = _createConversation();
    platform.disconnectRequests.listen((_) => disconnect());
    settings.addListener(notifyListeners);
    actions.addListener(notifyListeners);
    rescue.addListener(notifyListeners);
    unawaited(_loadActions());
    backend.events.listen(_onEvent);
    simulator?.log.listen((line) {
      simulatorLog.add(line);
      if (simulatorLog.length > 200) simulatorLog.removeAt(0);
      notifyListeners();
    });
    unawaited(_startBackend());
  }

  Future<void> _loadActions() async {
    final data = await platform.dataDirectory();
    await actions.load(Directory('${data.path}/actions'));
  }

  /// External clients come after the setting that limits them.
  Future<void> _startBackend() async {
    try {
      final json = await backend.call('catalog') as Map<String, Object?>;
      catalog = Catalog.fromJson(json);
      notifyListeners();
      await _sendScreenAccess();
    } on BackendException catch (exception) {
      // Without the setting the core does not allow access.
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

  /// Only in builds with the simulated device.
  final SimulatedTransport? simulator;
  final Uri? claudeEndpoint;
  final http.Client _httpClient;
  late final ClaudeOAuth _oauth = ClaudeOAuth(_httpClient);
  Future<String>? _refreshing;

  late final screen = RemoteScreen(
    backend,
    settings,
    isPhone: platform.isPhone,
  );

  /// The assistant must not read or write the app's own files, which are the
  /// only ones a path can name on a phone.
  Conversation _createConversation() => Conversation(
    backend,
    withoutTools: {
      if (platform.isPhone) ...const {'upload', 'download'},
      if (!settings.screenAccess) ..._screenTools,
    },
    // A chat keeps the tools it began with, but access ends at once.
    mayUse: (tool) => settings.screenAccess || !_screenTools.contains(tool),
  );

  Future<void> _sendScreenAccess() =>
      backend.call('set_screen_access', {'allowed': settings.screenAccess});

  Future<void> setScreenAccess(bool allowed) async {
    settings.screenAccess = allowed;
    if (conversation.items.isEmpty) conversation = _createConversation();
    notifyListeners();
    await _sendScreenAccess();
  }

  late final actions = ActionLibrary(_httpClient);

  /// The tools of the rescue system, while the PC runs it.
  late final rescue = Rescue(backend);

  /// The one that its page shows.
  PcAction? openAction;

  /// The one that the editor changes, or null for a new one.
  String? editedAction;

  /// The action that runs, or the last one until its page is closed.
  ActionRun? run;

  /// The system of the PC as far as it is known.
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

  /// The last thing that went wrong with the device, until the next connection.
  String? problem;

  /// What limits the connection while the operator uses another app.
  String? connectionNote;

  /// Newest first.
  final activity = <ActivityEntry>[];
  final simulatorLog = <String>[];

  bool mcpRunning = false;
  String? mcpProblem;

  /// The agent has the port open but the session is not up yet. When the app
  /// connects, the device makes a waiting agent reopen the port, so a short
  /// absence belongs to it.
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

  /// What somebody does on the PC and can be stopped.
  Iterable<ActivityEntry> get running => activity.where(
    (entry) => entry.state == ActivityState.running && !entry.isWatching,
  );

  /// Ends the rescue system. The simulated one runs on this computer, which
  /// must not be switched off.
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
        // For [screen], which has its own listeners.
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

  void _onActivity(Map<String, Object?> event) {
    final id = event['id'] as int;
    final state = ActivityState.values.byName(event['state'] as String);
    if (state == ActivityState.running) {
      activity.insert(
        0,
        ActivityEntry(
          id,
          event['source'] as String,
          event['tool'] as String,
          event['arguments'] as Map<String, Object?>,
        ),
      );
      if (activity.length > _maxActivity) activity.removeLast();
      return;
    }
    for (final entry in activity) {
      if (entry.id == id) {
        entry
          ..state = state
          ..result = event['result'] as String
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

  /// What the operator chose from the catalog, the last one first.
  List<PcChoice> get choices => [
    for (final (id, desktop) in settings.systems)
      if (catalog?.find(id) case final system?)
        PcChoice(
          system,
          system.desktops.where((other) => other.id == desktop).firstOrNull,
        ),
  ];

  /// What the PC runs, as far as the operator has said it.
  PcChoice? get choice => choices.firstOrNull;

  Future<void> choose(PcChoice choice) {
    settings.rememberSystem(choice.system.id, choice.desktop?.id);
    return _sendChoice();
  }

  /// The dongle shows the system, and Claude can ask for it.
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

  /// Stop every running call, the assistant and external clients included.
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

  Future<void> say(String text) => conversation.say(
    text,
    ClaudeApi(
      auth: _claudeAuth(),
      client: _httpClient,
      endpoint: claudeEndpoint,
    ),
    settings.model,
  );

  /// How the next request signs in, from the operator's choice.
  ClaudeAuth _claudeAuth() => switch (settings.claudeAuthMethod) {
    ClaudeAuthMethod.subscription => SubscriptionAuth(_freshToken),
    ClaudeAuthMethod.apiKey => ApiKeyAuth(settings.apiKey!),
  };

  /// A valid subscription access token, refreshed once if it has expired even
  /// when several requests ask at the same time.
  Future<String> _freshToken() {
    final subscription = settings.subscription;
    if (subscription == null) {
      return Future.error(
        const ClaudeException('The Claude subscription is not connected.'),
      );
    }
    if (subscription.fresh) return Future.value(subscription.access);
    return _refreshing ??= _refresh(subscription.refresh);
  }

  Future<String> _refresh(String refreshToken) async {
    try {
      final tokens = await _oauth.refresh(refreshToken);
      await settings.setSubscription(tokens);
      return tokens.access;
    } finally {
      _refreshing = null;
    }
  }

  /// Begins connecting a Claude subscription: the page to sign in on.
  ClaudeAuthFlow startClaudeSignIn() => _oauth.start();

  /// Opens the sign-in page in the browser.
  Future<void> openSignIn(ClaudeAuthFlow flow) => platform.openUrl(flow.url);

  /// Finishes the sign-in with the code the operator pasted back.
  Future<void> completeClaudeSignIn(ClaudeAuthFlow flow, String pasted) async {
    final tokens = await _oauth.exchange(flow, pasted);
    await settings.setSubscription(tokens);
    settings.claudeAuthMethod = ClaudeAuthMethod.subscription;
  }

  /// Disconnects the Claude subscription.
  Future<void> disconnectClaude() => settings.setSubscription(null);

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
