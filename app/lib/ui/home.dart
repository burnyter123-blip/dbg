import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'activity_page.dart';
import 'assistant_page.dart';
import 'common.dart';
import 'connection.dart';
import 'device_page.dart';
import 'files_page.dart';
import 'input_page.dart';
import 'screen_page.dart';
import 'settings_page.dart';
import 'shell_page.dart';
import 'theme.dart';

enum AppPage {
  device('Device', Icons.usb, Icons.usb),
  shell('Shell', Icons.terminal, Icons.terminal),
  files('Files', Icons.folder_outlined, Icons.folder),
  screen('Screen', Icons.desktop_windows_outlined, Icons.desktop_windows),
  input('Input', Icons.keyboard_outlined, Icons.keyboard),
  assistant('Assistant', Icons.forum_outlined, Icons.forum),
  activity('Activity', Icons.history, Icons.history),
  settings('Settings', Icons.settings_outlined, Icons.settings);

  const AppPage(this.title, this.icon, this.openIcon);

  final String title;
  final IconData icon;
  final IconData openIcon;

  /// Where most of the work is done. On phones they are at the bottom, close to
  /// the thumb; the connection at the top leads to the Device page.
  static const work = [shell, files, screen, input, assistant];
  static const records = [activity, settings];
}

class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  var _page = AppPage.device;

  /// Rotating a phone changes the layout around the pages, not the pages.
  final _pagesKey = GlobalKey();

  /// A phone shows nothing but the client's screen, sideways.
  bool _isFullScreen = false;

  /// A new page fades in from the side it lies on.
  late final _switch = AnimationController(
    vsync: this,
    duration: Motion.medium,
    value: 1,
  );
  double _side = 1;

  /// How far the back gesture of Android has come.
  final _back = ValueNotifier<PredictiveBackEvent?>(null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _switch.dispose();
    _back.dispose();
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    final isOnTop = ModalRoute.isCurrentOf(context) ?? true;
    if (backEvent.isButtonEvent ||
        !isOnTop ||
        _isFullScreen ||
        _page == AppPage.device) {
      return false;
    }
    _back.value = backEvent;
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) =>
      _back.value = backEvent;

  @override
  void handleCancelBackGesture() => _back.value = null;

  @override
  void handleCommitBackGesture() {
    _back.value = null;
    _open(AppPage.device);
  }

  void _open(AppPage page) {
    final screen = AppScope.read(context).screen;
    page == AppPage.screen ? screen.resume() : screen.pause();
    if (page == _page) return;
    _side = page.index > _page.index ? 1 : -1;
    setState(() => _page = page);
    context.motion(Motion.medium) == Duration.zero
        ? _switch.value = 1
        : _switch.forward(from: 0);
  }

  void _choose(AppPage page) {
    context.tick();
    _open(page);
  }

  void _setFullScreen(bool on) {
    if (on == _isFullScreen) return;
    SystemChrome.setPreferredOrientations([
      if (on) ...[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ],
    ]);
    SystemChrome.setEnabledSystemUIMode(
      on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    setState(() => _isFullScreen = on);
  }

  /// All pages stay alive, so that a shell session or a half-typed message
  /// survives switching.
  Widget _pages() => _PageMotion(
    key: _pagesKey,
    arrival: _switch,
    side: () => _side,
    back: _back,
    child: IndexedStack(
      index: _page.index,
      sizing: StackFit.expand,
      children: [
        for (final page in AppPage.values)
          ExcludeFocus(
            excluding: page != _page,
            child: switch (page) {
              AppPage.device => const DevicePage(),
              AppPage.shell => ShellPage(
                openDevicePage: () => _open(AppPage.device),
              ),
              AppPage.files => FilesPage(
                openDevicePage: () => _open(AppPage.device),
              ),
              AppPage.screen => ScreenPage(
                isVisible: _page == AppPage.screen,
                isFullScreen: _isFullScreen,
                setFullScreen: _setFullScreen,
                openDevicePage: () => _open(AppPage.device),
              ),
              AppPage.input => InputPage(
                isVisible: _page == AppPage.input,
                openDevicePage: () => _open(AppPage.device),
              ),
              AppPage.assistant => AssistantPage(
                openSettings: () => _open(AppPage.settings),
              ),
              AppPage.activity => const ActivityPage(),
              AppPage.settings => const SettingsPage(),
            },
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    // The back button leads to the first page and only then out of the app.
    canPop: _page == AppPage.device,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) return;
      _isFullScreen ? _setFullScreen(false) : _open(AppPage.device);
    },
    child: _isFullScreen
        ? _buildFullScreen()
        : context.isWide
        ? _buildWide()
        : context.hasSideNavigation
        ? _buildSide(context)
        : _buildBottom(context),
  );

  /// Whether an on-screen keyboard leaves room for the page only, as it does on
  /// phones in landscape. The other parts are back once the keyboard is closed.
  static bool _isCramped(BuildContext context) {
    final view = MediaQuery.of(context);
    return view.viewInsets.bottom > 0 &&
        view.size.height - view.viewInsets.bottom < 240;
  }

  Widget _buildFullScreen() => Scaffold(
    backgroundColor: context.states.picture,
    body: SafeArea(
      child: Column(
        children: [
          if (!_isCramped(context)) const SimulatedBar(),
          Expanded(child: _pages()),
        ],
      ),
    ),
  );

  /// Everything about the connection has its place in the list at the side.
  Widget _buildWide() => Scaffold(
    body: SafeArea(
      bottom: false,
      child: Column(
        children: [
          const SimulatedBar(),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SideList(page: _page, onChoose: _choose),
                const VerticalDivider(),
                Expanded(child: _pages()),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildSide(BuildContext context) {
    final cutout = MediaQuery.paddingOf(context);
    return Material(
      color: context.colors.surface,
      child: Padding(
        padding: EdgeInsets.only(left: cutout.left, right: cutout.right),
        child: MediaQuery.removePadding(
          context: context,
          removeLeft: true,
          removeRight: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SideIcons(page: _page, onChoose: _choose),
              Expanded(
                child: Scaffold(
                  extendBodyBehindAppBar: true,
                  appBar: _isCramped(context)
                      ? null
                      : _Header(page: _page, onChoose: _choose, isNarrow: true),
                  body: _pages(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottom(BuildContext context) => Scaffold(
    extendBody: true,
    extendBodyBehindAppBar: true,
    appBar: _Header(page: _page, onChoose: _choose),
    body: _pages(),
    bottomNavigationBar: _BottomBar(page: _page, onChoose: _choose),
  );
}

/// Moves the pages: when another one opens, and with the back gesture.
class _PageMotion extends StatelessWidget {
  const _PageMotion({
    super.key,
    required this.arrival,
    required this.side,
    required this.back,
    required this.child,
  });

  final Animation<double> arrival;
  final double Function() side;
  final ValueNotifier<PredictiveBackEvent?> back;
  final Widget child;

  static const _distance = 20.0;
  static const _shrink = 0.08;

  @override
  Widget build(BuildContext context) {
    final isStill = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge([arrival, back]),
      builder: (context, child) {
        final arrived = Motion.curve.transform(arrival.value);
        final event = isStill ? null : back.value;
        final gone = event?.progress ?? 0;
        final from = event?.swipeEdge == SwipeEdge.right ? -1 : 1;
        return Opacity(
          opacity: arrived,
          child: Transform.translate(
            offset: Offset(
              side() * _distance * (1 - arrived) + from * gone * _distance,
              0,
            ),
            child: Transform.scale(
              scale: 1 - gone * _shrink,
              child: ClipRRect(
                borderRadius: BorderRadius.all(Corner.sheet * gone),
                clipBehavior: gone == 0 ? Clip.none : Clip.antiAlias,
                child: child,
              ),
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// The top of the app on phones: the connection, what runs, and the records.
class _Header extends StatelessWidget implements PreferredSizeWidget {
  const _Header({
    required this.page,
    required this.onChoose,
    this.isNarrow = false,
  });

  final AppPage page;
  final ValueChanged<AppPage> onChoose;

  /// The records are in the list at the side.
  final bool isNarrow;

  /// The most it may take. It is as high as its content.
  @override
  Size get preferredSize => const Size.fromHeight(400);

  @override
  Widget build(BuildContext context) {
    final stopsBelow =
        context.hasLargeText || MediaQuery.sizeOf(context).width < 360;
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SimulatedBar(),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.m,
                Space.xs,
                Space.s,
                Space.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: ConnectionButton(
                      isSelected: page == AppPage.device,
                      onTap: () => onChoose(AppPage.device),
                    ),
                  ),
                  const SizedBox(width: Space.xs),
                  if (!stopsBelow && AppScope.of(context).running.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: Space.xs),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 116),
                        child: const StopButton(),
                      ),
                    ),
                  if (!isNarrow)
                    for (final record in AppPage.records)
                      IconButton(
                        tooltip: record.title,
                        isSelected: record == page,
                        icon: Icon(record.icon),
                        selectedIcon: Icon(record.openIcon),
                        onPressed: () => onChoose(record),
                      ),
                ],
              ),
            ),
            if (stopsBelow)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: Space.m),
                child: StopButton(isExpanded: true),
              ),
          ],
        ),
      ),
    );
  }
}

/// The pages for the work on the client, without a bar of their own: the
/// content of the page fades out behind them.
class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.page, required this.onChoose});

  final AppPage page;
  final ValueChanged<AppPage> onChoose;

  static const _height = 64.0;
  static const _markWidth = 56.0;
  static const _markHeight = 32.0;

  @override
  Widget build(BuildContext context) {
    final style = context.text.labelSmall!;
    final scaler = _largestThatFits(context, style);
    final open = AppPage.work.indexOf(page);
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: Space.xs),
        child: SizedBox(
          height: _height + scaler.scale(style.fontSize!) - style.fontSize!,
          child: Stack(
            children: [
              Positioned(
                top: 6,
                left: 0,
                right: 0,
                height: _markHeight,
                child: AnimatedOpacity(
                  duration: context.motion(Motion.fast),
                  opacity: open < 0 ? 0 : 1,
                  child: AnimatedAlign(
                    duration: context.motion(Motion.medium),
                    curve: Motion.curve,
                    alignment: Alignment(
                      max(open, 0) * 2 / (AppPage.work.length - 1) - 1,
                      0,
                    ),
                    child: FractionallySizedBox(
                      widthFactor: 1 / AppPage.work.length,
                      child: Center(
                        child: Container(
                          width: _markWidth,
                          decoration: BoxDecoration(
                            color: context.colors.primaryContainer,
                            borderRadius: BorderRadius.circular(
                              _markHeight / 2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in AppPage.work)
                    Expanded(child: _item(context, item, style, scaler)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(
    BuildContext context,
    AppPage item,
    TextStyle style,
    TextScaler scaler,
  ) {
    final isOpen = item == page;
    final color = isOpen
        ? context.colors.onSurface
        : context.colors.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: isOpen,
      child: Tooltip(
        message: item.title,
        excludeFromSemantics: true,
        child: InkResponse(
          onTap: () => onChoose(item),
          radius: 40,
          child: Column(
            children: [
              SizedBox(
                height: _markHeight + 12,
                child: Icon(
                  isOpen ? item.openIcon : item.icon,
                  color: isOpen ? context.colors.onPrimaryContainer : color,
                ),
              ),
              Text(
                item.title,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                textScaler: scaler,
                style: style.copyWith(color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Every title stays below its icon, so they grow only as far as there is
  /// room. A long press shows them in full size.
  static TextScaler _largestThatFits(BuildContext context, TextStyle style) {
    final room = MediaQuery.sizeOf(context).width / AppPage.work.length - 4;
    var widest = 1.0;
    for (final page in AppPage.work) {
      final label = TextPainter(
        text: TextSpan(text: page.title, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      widest = max(widest, label.width);
      label.dispose();
    }
    return MediaQuery.textScalerOf(
      context,
    ).clamp(maxScaleFactor: (room / widest).clamp(1.0, 1.4));
  }
}

/// All pages as icons, for phones in landscape.
class _SideIcons extends StatelessWidget {
  const _SideIcons({required this.page, required this.onChoose});

  final AppPage page;
  final ValueChanged<AppPage> onChoose;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: SafeArea(
      right: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.s, Space.xs, 0, Space.xs),
        child: Column(
          children: [
            for (final item in [...AppPage.work, ...AppPage.records])
              Semantics(
                selected: item == page,
                child: IconButton(
                  tooltip: item.title,
                  isSelected: item == page,
                  icon: Icon(item.icon),
                  selectedIcon: Icon(item.openIcon),
                  onPressed: () => onChoose(item),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// The connection and all pages, for computers and tablets.
class _SideList extends StatelessWidget {
  const _SideList({required this.page, required this.onChoose});

  final AppPage page;
  final ValueChanged<AppPage> onChoose;

  @override
  Widget build(BuildContext context) => SizedBox(
    // A phone in landscape needs the room for the page.
    width: context.isPhone ? 212 : 248,
    child: Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConnectionButton(
              isSelected: false,
              isStacked: true,
              onTap: () => onChoose(AppPage.device),
            ),
            const SizedBox(height: Space.s),
            const StopButton(isExpanded: true),
            const SizedBox(height: Space.s),
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverList.list(
                    children: [
                      _item(context, AppPage.device),
                      for (final item in AppPage.work) _item(context, item),
                    ],
                  ),
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: EdgeInsets.only(
                        bottom: Space.m + MediaQuery.paddingOf(context).bottom,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          for (final item in AppPage.records)
                            _item(context, item),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _item(BuildContext context, AppPage item) {
    final isOpen = item == page;
    final color = isOpen
        ? context.colors.onPrimaryContainer
        : context.colors.onSurface;
    return Semantics(
      selected: isOpen,
      button: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Material(
          color: isOpen ? context.colors.primaryContainer : Colors.transparent,
          borderRadius: const BorderRadius.all(Corner.key),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onChoose(item),
            child: Container(
              constraints: BoxConstraints(
                minHeight: context.isPhone ? touchTarget : 38,
              ),
              padding: const EdgeInsets.symmetric(horizontal: Space.m),
              child: Row(
                children: [
                  Icon(
                    isOpen ? item.openIcon : item.icon,
                    size: 20,
                    color: isOpen ? color : context.colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: Space.m),
                  Expanded(
                    child: Text(
                      item.title,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelMedium!.copyWith(color: color),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
