import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import 'activity_page.dart';
import 'assistant_page.dart';
import 'common.dart';
import 'device_page.dart';
import 'files_page.dart';
import 'input_page.dart';
import 'screen_page.dart';
import 'settings_page.dart';
import 'shell_page.dart';
import 'theme.dart';

enum AppPage {
  device('Device', Icons.usb),
  shell('Shell', Icons.terminal),
  files('Files', Icons.folder_outlined),
  screen('Screen', Icons.desktop_windows_outlined),
  input('Input', Icons.keyboard_outlined),
  assistant('Assistant', Icons.chat_outlined),
  activity('Activity', Icons.list_alt),
  settings('Settings', Icons.settings_outlined);

  const AppPage(this.title, this.icon);

  final String title;
  final IconData icon;
}

class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  var _page = AppPage.device;

  /// Rotating a phone changes the layout around the pages, not the pages.
  final _pagesKey = GlobalKey();

  /// A phone shows nothing but the client's screen, sideways.
  bool _isFullScreen = false;

  void _open(AppPage page) {
    final screen = AppScope.read(context).screen;
    page == AppPage.screen ? screen.resume() : screen.pause();
    setState(() => _page = page);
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
  Widget _pages() => IndexedStack(
    key: _pagesKey,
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
    body: SafeArea(
      child: Column(
        children: [
          if (!_isCramped(context)) const _SimulatedBar(),
          Expanded(child: _pages()),
        ],
      ),
    ),
  );

  Widget _buildSide(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          if (!_isCramped(context)) const _SimulatedBar(),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: context.isWide ? 172 : 56,
                  color: context.colors.surfaceContainer,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      vertical: context.isPhone ? 4 : 8,
                    ),
                    child: Column(
                      children: [
                        for (final page in AppPage.values)
                          _SideItem(
                            page: page,
                            selected: page == _page,
                            onTap: () => _open(page),
                          ),
                      ],
                    ),
                  ),
                ),
                const VerticalDivider(),
                Expanded(
                  child: Column(
                    children: [
                      if (!_isCramped(context)) ...const [
                        _StatusLine(),
                        Divider(),
                      ],
                      Expanded(child: _pages()),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildBottom(BuildContext context) {
    const bottom = [
      AppPage.device,
      AppPage.shell,
      AppPage.files,
      AppPage.screen,
      AppPage.input,
      AppPage.assistant,
    ];
    final inBottom = bottom.contains(_page);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(_page.title),
        actions: [
          for (final page in [AppPage.activity, AppPage.settings])
            IconButton(
              tooltip: page.title,
              isSelected: page == _page,
              icon: Icon(page.icon),
              onPressed: () => _open(page),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          const _SimulatedBar(),
          const _StatusLine(),
          const Divider(),
          Expanded(child: _pages()),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: inBottom ? bottom.indexOf(_page) : 0,
        indicatorColor: inBottom ? null : Colors.transparent,
        labelBehavior: _fitLabels(context, bottom)
            ? NavigationDestinationLabelBehavior.alwaysShow
            : NavigationDestinationLabelBehavior.alwaysHide,
        onDestinationSelected: (index) => _open(bottom[index]),
        destinations: [
          for (final page in bottom)
            NavigationDestination(icon: Icon(page.icon), label: page.title),
        ],
      ),
    );
  }
}

/// Whether every title fits below its icon. If not, the icons stand alone, with
/// the title of the open page at the top.
bool _fitLabels(BuildContext context, List<AppPage> pages) {
  final style = NavigationBarTheme.of(context).labelTextStyle!.resolve({});
  final room = MediaQuery.sizeOf(context).width / pages.length - 4;
  return pages.every((page) {
    final label = TextPainter(
      text: TextSpan(
        text: page.title,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: TextDirection.ltr,
      // The largest size a navigation bar uses.
      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
    )..layout();
    final width = label.width;
    label.dispose();
    return width <= room;
  });
}

class _SideItem extends StatelessWidget {
  const _SideItem({
    required this.page,
    required this.selected,
    required this.onTap,
  });

  final AppPage page;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      page.icon,
      size: context.isPhone ? 20 : 18,
      color: context.colors.onSurfaceVariant,
    );
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: context.isPhone ? 40 : 36,
          color: selected ? context.colors.secondaryContainer : null,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: context.isWide
              ? Row(
                  children: [
                    icon,
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        page.title,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                  ],
                )
              : Center(
                  child: Tooltip(message: page.title, child: icon),
                ),
        ),
      ),
    );
  }
}

/// Cannot be missed while the simulator is in use.
class _SimulatedBar extends StatelessWidget {
  const _SimulatedBar();

  @override
  Widget build(BuildContext context) {
    if (!AppScope.of(context).isSimulated) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: context.states.simulated,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      child: Text(
        'Simulated device. Commands and file changes are real and happen on '
        'this ${context.host}.',
        style: TextStyle(
          color: context.states.onSimulated,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final running = state.running.length;
    final (deviceText, deviceColor) = switch (state.phase) {
      LinkPhase.disconnected => ('No device', context.states.off),
      LinkPhase.connecting => (
        'Connecting to ${state.device!.name}',
        context.states.busy,
      ),
      LinkPhase.connected => (state.device!.name, context.states.good),
    };
    final (agentText, agentColor) = switch (state.agent) {
      final agent? => (
        '${agent.name}, ${agent.user}, ${agent.rights}',
        context.states.good,
      ),
      null when state.agentIsConnecting => (
        'Connecting to agent',
        context.states.busy,
      ),
      null => ('No agent', context.states.off),
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 38),
      child: Padding(
        padding: const EdgeInsets.only(left: 14, right: 6),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(child: StateLabel(deviceText, deviceColor)),
                  if (state.phase == LinkPhase.connected) ...[
                    const SizedBox(width: 18),
                    Flexible(flex: 2, child: StateLabel(agentText, agentColor)),
                  ],
                ],
              ),
            ),
            if (running > 0)
              TextButton(
                onPressed: state.stopEverything,
                style: TextButton.styleFrom(
                  foregroundColor: context.states.bad,
                  minimumSize: const Size(56, 38),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(running == 1 ? 'Stop' : 'Stop all ($running)'),
              ),
          ],
        ),
      ),
    );
  }
}
