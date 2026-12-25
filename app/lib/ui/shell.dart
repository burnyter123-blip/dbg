import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../rescue/rescue.dart';
import 'action_editor.dart';
import 'action_page.dart';
import 'actions_page.dart';
import 'activity_page.dart';
import 'assistant_page.dart';
import 'chat_list.dart';
import 'connection_state.dart';
import 'console_page.dart';
import 'device_page.dart';
import 'files_page.dart';
import 'first_page.dart';
import 'input_page.dart';
import 'navigation.dart';
import 'rescue_check_page.dart';
import 'rescue_clone_page.dart';
import 'rescue_files_page.dart';
import 'rescue_password_page.dart';
import 'rescue_repair_page.dart';
import 'scope.dart';
import 'screen_page.dart';
import 'settings_page.dart';
import 'side_list.dart';
import 'start_page.dart';
import 'systems_page.dart';
import 'terminal_page.dart';
import 'theme.dart';
import 'window_frame.dart';

/// The window: one page after the other on phones; on computers a list at the
/// side, a page, and the chat next to it.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver
    implements PageControl {
  static const _chatWidth = 372.0;
  static const _needsDongle = {
    AppPage.start,
    AppPage.systems,
    AppPage.console,
    AppPage.device,
  };

  /// From the first page to the one that is shown.
  final _stack = [AppPage.first];
  AppPage get _page => _stack.last;

  /// Pages that were opened stay alive, so that a shell or a half-typed message
  /// survives leaving them.
  final _opened = {AppPage.first};

  /// Another layout moves the pages and the chat, it does not renew them.
  final _pagesKey = GlobalKey();
  final _chatKey = GlobalKey();

  /// The message that is being written.
  final _message = TextEditingController();
  bool _isAssistantOpen = false;
  bool _isFullScreen = false;
  bool _isWide = false;
  String? _session;

  /// Moves [_page] in above [_other], or [_other] away from it.
  late final _motion = AnimationController(
    vsync: this,
    duration: Motion.medium,
    value: 1,
  );
  AppPage? _other;
  bool _isLeaving = false;

  /// How far the back gesture of Android has come.
  final _gesture = ValueNotifier<PredictiveBackEvent?>(null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _motion.addStatusListener((status) {
      if (status.isCompleted) setState(() => _other = null);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _message.dispose();
    _motion.dispose();
    _gesture.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isWide = context.isWide;
    // The chat has its own place there.
    if (_isWide && _stack.contains(AppPage.assistant)) {
      _stack.remove(AppPage.chats);
      final wasShown = _page == AppPage.assistant;
      _stack.remove(AppPage.assistant);
      _isAssistantOpen = true;
      if (wasShown && _page == AppPage.screen) {
        AppScope.read(context).screen.resume();
      }
    }
    if (!_isWide && _isAssistantOpen) _opened.add(AppPage.assistant);
    final state = AppScope.of(context);
    final session = state.agent?.session;
    final hasNewAgent = session != null && session != _session;
    _session = session;
    // The operator started it and wants to use it now.
    final isObsolete =
        hasNewAgent && (_page == AppPage.start || _page == AppPage.systems) ||
        // The PC has started its own system.
        state.agent != null &&
            state.rescue.phase == RescuePhase.none &&
            AppPage.rescue.contains(_page) ||
        state.phase != LinkPhase.connected && _needsDongle.contains(_page);
    if (isObsolete) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _show(const [AppPage.first], isLeaving: true);
      });
    }
  }

  void _show(List<AppPage> stack, {required bool isLeaving}) {
    final before = _page;
    final after = stack.last;
    final screen = AppScope.read(context).screen;
    after == AppPage.screen ? screen.resume() : screen.pause();
    // On a computer there is no way between the pages, only another one.
    final moves =
        after != before &&
        !_isWide &&
        context.motion(Motion.medium) != Duration.zero;
    setState(() {
      _stack.replaceRange(0, _stack.length, stack);
      _opened.add(after);
      _other = moves ? before : null;
      _isLeaving = isLeaving;
    });
    if (moves) _motion.forward(from: 0);
  }

  @override
  void open(AppPage page) {
    if (page == AppPage.assistant && _isWide) return openAssistant();
    _show([
      for (final other in _stack)
        // The list has done its work when a chat opens.
        if (other != page &&
            !(page == AppPage.assistant && other == AppPage.chats))
          other,
      page,
    ], isLeaving: false);
  }

  @override
  void jump(AppPage page) {
    if (page == AppPage.assistant && _isWide) return openAssistant();
    _show([
      AppPage.first,
      if (page != AppPage.first) page,
    ], isLeaving: page == AppPage.first);
  }

  @override
  void back() {
    if (_isFullScreen) return setFullScreen(false);
    if (_stack.length > 1) {
      _show(_stack.sublist(0, _stack.length - 1), isLeaving: true);
    }
  }

  @override
  void openAssistant({String text = ''}) {
    if (text.isNotEmpty) _message.text = text;
    if (_isWide) {
      setState(() => _isAssistantOpen = true);
    } else {
      open(AppPage.assistant);
    }
  }

  @override
  void closeAssistant() => setState(() => _isAssistantOpen = false);

  @override
  void setFullScreen(bool on) {
    if (on == _isFullScreen) return;
    if (context.isPhone) {
      SystemChrome.setPreferredOrientations([
        if (on) ...[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      ]);
      SystemChrome.setEnabledSystemUIMode(
        on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    }
    setState(() => _isFullScreen = on);
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    final isOnTop = ModalRoute.isCurrentOf(context) ?? true;
    if (backEvent.isButtonEvent ||
        !isOnTop ||
        _isFullScreen ||
        _isWide ||
        _stack.length == 1) {
      return false;
    }
    setState(() => _other = _stack[_stack.length - 2]);
    _isLeaving = false;
    _motion.value = 1;
    _gesture.value = backEvent;
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) =>
      _gesture.value = backEvent;

  @override
  void handleCancelBackGesture() {
    _gesture.value = null;
    setState(() => _other = null);
  }

  @override
  void handleCommitBackGesture() {
    _gesture.value = null;
    back();
  }

  Widget _build(AppPage page) => switch (page) {
    AppPage.first => FirstPage(isVisible: _page == AppPage.first),
    AppPage.screen => ScreenPage(isVisible: _page == AppPage.screen),
    AppPage.terminal => const TerminalPage(),
    AppPage.files => const FilesPage(),
    AppPage.actions => const ActionsPage(),
    AppPage.action => const ActionPage(),
    AppPage.editor => const ActionEditor(),
    AppPage.input => InputPage(isVisible: _page == AppPage.input),
    AppPage.assistant => _assistant(),
    AppPage.chats => const ChatsPage(),
    AppPage.activity => const ActivityPage(),
    AppPage.device => const DevicePage(),
    AppPage.start => const StartPage(),
    AppPage.systems => const SystemsPage(),
    AppPage.console => ConsolePage(isVisible: _page == AppPage.console),
    AppPage.settings => const SettingsPage(),
    AppPage.rescueCheck => const RescueCheckPage(),
    AppPage.rescueFiles => const RescueFilesPage(),
    AppPage.rescueClone => const RescueClonePage(),
    AppPage.rescueRepair => const RescueRepairPage(),
    AppPage.rescuePassword => const RescuePasswordPage(),
  };

  Widget _assistant() => AssistantPage(key: _chatKey, message: _message);

  Widget _pages() {
    final visible = {_page, ?_other};
    // The one that moves is above the other one.
    final onTop = _isLeaving ? _other ?? _page : _page;
    final order = [
      for (final page in AppPage.values)
        if (_opened.contains(page) && page != onTop) page,
      onTop,
    ];
    return Stack(
      key: _pagesKey,
      fit: StackFit.expand,
      children: [
        for (final page in order)
          if (page != AppPage.assistant || !_isWide)
            Offstage(
              key: ValueKey(page),
              offstage: !visible.contains(page),
              child: TickerMode(
                enabled: visible.contains(page),
                child: ExcludeFocus(
                  excluding: page != _page,
                  child: IgnorePointer(
                    ignoring: page != _page,
                    child: ExcludeSemantics(
                      excluding: page != _page,
                      child: _PageMotion(
                        motion: _motion,
                        isLeaving: _isLeaving,
                        gesture: _gesture,
                        isMoving: page == onTop && _other != null,
                        child: _build(page),
                      ),
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _stack.length == 1 && !_isFullScreen && !_asksBeforeLeaving,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) return;
      _asksBeforeLeaving && _stack.length == 1 && !_isFullScreen
          ? askToDisconnect(context)
          : back();
    },
    child: Pages(
      control: this,
      page: _page,
      isAssistantOpen: _isWide && _isAssistantOpen,
      isFullScreen: _isFullScreen,
      child: Builder(
        // A phone in full screen is on its side, which can be wide.
        builder: (context) => _isWide && !(_isFullScreen && context.isPhone)
            ? _buildWide(context)
            : Scaffold(
                backgroundColor: _isFullScreen ? Palette.picture : null,
                body: _isFullScreen ? SafeArea(child: _pages()) : _pages(),
              ),
      ),
    ),
  );

  /// The arrow on that page does the same.
  bool get _asksBeforeLeaving {
    final state = AppScope.of(context);
    return !_isWide &&
        state.phase == LinkPhase.connected &&
        state.agent == null &&
        !state.agentIsConnecting;
  }

  Widget _buildWide(BuildContext context) {
    final showsAssistant = _isAssistantOpen && !_isFullScreen;
    final isBeside = showsAssistant && context.hasRoomForChat;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // At the top it would be in the way of the window's buttons.
            if (!context.hasOwnFrame) const SimulatedBar(),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_isFullScreen) const SideList(),
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          right: isBeside ? _chatWidth : 0,
                          // Tab stays on the page, not in the list next to it.
                          child: FocusTraversalGroup(child: _pages()),
                        ),
                        if (_isAssistantOpen)
                          Positioned(
                            top: 0,
                            right: 0,
                            bottom: 0,
                            width: _chatWidth,
                            child: Offstage(
                              offstage: !showsAssistant,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: context.palette.page,
                                  border: Border(
                                    left: BorderSide(
                                      color: context.palette.line,
                                    ),
                                  ),
                                  boxShadow: isBeside
                                      ? null
                                      : context.palette.shadow,
                                ),
                                child: _assistant(),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (context.hasOwnFrame) const SimulatedBar(),
          ],
        ),
      ),
    );
  }
}

/// Moves a page: when it is opened or left, and with the back gesture.
class _PageMotion extends StatelessWidget {
  const _PageMotion({
    required this.motion,
    required this.isLeaving,
    required this.gesture,
    required this.isMoving,
    required this.child,
  });

  final Animation<double> motion;
  final bool isLeaving;
  final ValueNotifier<PredictiveBackEvent?> gesture;
  final bool isMoving;
  final Widget child;

  static const _distance = 56.0;
  static const _shrink = 0.08;

  @override
  Widget build(BuildContext context) {
    final page = ColoredBox(color: context.palette.page, child: child);
    final isStill = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge([motion, gesture]),
      builder: (context, child) {
        final event = isMoving && !isStill ? gesture.value : null;
        final gone = event?.progress ?? 0;
        final from = event?.swipeEdge == SwipeEdge.right ? -1 : 1;
        final time = Motion.curve.transform(motion.value);
        final away = !isMoving
            ? 0.0
            : isLeaving
            ? time
            : 1 - time;
        return Opacity(
          opacity: 1 - away,
          child: Transform.translate(
            offset: Offset(away * _distance + from * gone * _distance / 2, 0),
            child: Transform.scale(
              scale: 1 - gone * _shrink,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(32 * gone),
                clipBehavior: gone == 0 ? Clip.none : Clip.antiAlias,
                child: child,
              ),
            ),
          ),
        );
      },
      child: page,
    );
  }
}
