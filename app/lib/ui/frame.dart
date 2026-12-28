import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app_state.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue/rescue_parts.dart';
import 'scope.dart';
import 'start/connection_state.dart';
import 'theme.dart';
import 'widgets.dart';
import 'window_frame.dart';

class PageFrame extends StatelessWidget {
  const PageFrame({
    super.key,
    required this.page,
    this.header,
    this.action,
    this.bar,
    this.top,
    this.bottom,
    this.hasBlur = true,
    this.stopsAbove = false,
    required this.child,
  });

  final AppPage page;

  final Widget? header;

  final Widget? action;

  final List<Widget>? bar;

  final Widget? top;
  final Widget? bottom;

  final bool hasBlur;

  final bool stopsAbove;
  final Widget child;

  static const _highestBar = 500.0;

  static const _lowest = 240.0;

  @override
  Widget build(BuildContext context) => context.isWide
      ? Column(
          children: [
            _WideBar(page: page, tools: bar),
            Expanded(child: _build(context, null)),
          ],
        )
      : LayoutBuilder(
          builder: (context, size) => _build(
            context,
            size.maxHeight < _lowest ? const SizedBox.shrink() : _bars(context),
          ),
        );

  Widget _bars(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const SimulatedBar(),
      header ?? PageHeader(page: page, action: action),
      if (!stopsAbove)
        AnimatedSize(
          duration: context.motion(Motion.fast),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StopPill(isChat: page == AppPage.assistant),
          ),
        ),
      ?top,
    ],
  );

  Widget _build(BuildContext context, Widget? top) {
    final bars = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: false,
      extendBody: bottom != null,
      extendBodyBehindAppBar: top != null,
      appBar: top == null
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(_highestBar),
              child: Padding(
                padding: EdgeInsets.only(top: bars.top),
                child: Material(type: MaterialType.transparency, child: top),
              ),
            ),
      bottomNavigationBar: switch (bottom) {
        final bottom? => Padding(
          padding: EdgeInsets.only(
            bottom: context.isTouch ? max(bars.bottom + 2, 12) : 14,
          ),
          child: Material(type: MaterialType.transparency, child: bottom),
        ),
        null => null,
      },
      body: _Edges(hasBlur: hasBlur, hasBottom: bottom != null, child: child),
    );
  }
}

class BarTitle extends StatelessWidget {
  const BarTitle(this.text, {super.key, this.hasBack = true});

  final String text;
  final bool hasBack;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Padding(
      padding: EdgeInsets.only(left: hasBack ? 0 : 8),
      child: Semantics(
        header: true,
        child: OneLine(text, style: context.text.titleMedium),
      ),
    ),
  );
}

List<Widget> barWithBack(
  String title, {
  String tooltip = 'Back',
  required VoidCallback onBack,
  List<Widget> end = const [],
}) => [
  IconButton(
    tooltip: tooltip,
    icon: const Icon(Lucide.arrowLeft),
    onPressed: onBack,
  ),
  BarTitle(title),
  ...end,
];

class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.page, this.action});

  final AppPage page;
  final Widget? action;

  @override
  Widget build(BuildContext context) => HeaderRow(
    start: RoundButton(
      icon: Lucide.arrowLeft,
      tooltip: 'Back',
      onPressed: context.pages.back,
    ),
    end: action,
    child: Semantics(
      button: true,
      child: Tooltip(
        message: 'Go to another page',
        child: Pressable(
          radius: 16,
          onTap: () => _choosePage(context, page),
          child: Container(
            constraints: const BoxConstraints(minHeight: touchTarget),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        page.titleIn(AppScope.of(context)),
                        maxLines: context.hasLargeText ? 3 : 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: context.text.titleMedium,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Lucide.chevronDown, size: 15),
                  ],
                ),
                const ConnectionLine(isCentered: true),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class HeaderRow extends StatelessWidget {
  const HeaderRow({super.key, this.start, this.end, this.child});

  final Widget? start;
  final Widget? end;
  final Widget? child;

  static const _room = SizedBox.square(dimension: touchTarget);

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: 16,
      vertical: context.isLow ? 4 : 10,
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        start ?? _room,
        const SizedBox(width: 6),
        Expanded(child: Center(child: child)),
        const SizedBox(width: 6),
        end ?? _room,
      ],
    ),
  );
}

Future<void> _choosePage(BuildContext context, AppPage current) async {
  final page = await showSheet<AppPage>(
    context,
    builder: (context) {
      final state = AppScope.of(context);
      return [
        if (state.rescue.isReady)
          for (final module in state.rescue.tools)
            LineButton(
              icon: rescueIcon(module),
              title: module.name,
              isSelected: module.isOpen(current, state.rescue),
              trailing: module.isOpen(current, state.rescue)
                  ? Lucide.check
                  : null,
              onTap: () {
                state.rescue.show(module);
                Navigator.pop(context, module.page);
              },
            ),
        for (final page in AppPage.values)
          if (!AppPage.inner.contains(page) &&
              (page != AppPage.device ||
                  state.device != null && state.status != null) &&
              (page != AppPage.usb || state.dongleUpdate != null))
            LineButton(
              icon: page.icon,
              title: page.titleIn(state),
              isSelected: page == current,
              isMuted: !page.isUsefulIn(state),
              trailing: page == current ? Lucide.check : null,
              onTap: () => Navigator.pop(context, page),
            ),
      ];
    },
  );
  if (page == null ||
      page == current && page != AppPage.rescueCheck ||
      !context.mounted) {
    return;
  }
  context.tick();
  context.pages.jump(page);
}

class ActivityAndSettings extends StatelessWidget {
  const ActivityAndSettings({super.key, this.hasActivity = true});

  final bool hasActivity;

  @override
  Widget build(BuildContext context) => HeaderRow(
    start: const SizedBox.shrink(),
    end: Row(
      spacing: 10,
      children: [
        for (final page in [
          if (hasActivity) AppPage.activity,
          AppPage.settings,
        ])
          RoundButton(
            icon: page.icon,
            tooltip: page.title,
            onPressed: () => context.pages.open(page),
          ),
      ],
    ),
  );
}

class _WideBar extends StatelessWidget {
  const _WideBar({required this.page, required this.tools});

  final AppPage page;
  final List<Widget>? tools;

  @override
  Widget build(BuildContext context) {
    final pages = Pages.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.palette.line)),
      ),
      child: Row(
        spacing: 8,
        children: [
          if (pages.isFullScreen) ...[
            for (final part in const [
              ConnectionLine(isCentered: true),
              StopPill(),
            ])
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: part,
              ),
          ],
          if (tools case final tools?)
            ...tools
          else
            BarTitle(page.titleIn(AppScope.of(context)), hasBack: false),
          if (!pages.isAssistantOpen && !pages.isFullScreen)
            IconButton(
              tooltip: 'Open the assistant',
              icon: const Icon(Lucide.panelRight),
              onPressed: context.pages.openAssistant,
            ),
          if (page == AppPage.assistant ||
              !pages.isAssistantOpen ||
              pages.isFullScreen)
            SizedBox(width: context.windowControlsRoom),
        ],
      ),
    );
  }
}

const onlyWhenLonger = ScrollPhysics();

extension EdgePadding on BuildContext {
  EdgeInsets edges({double vertical = 14}) {
    final bars = MediaQuery.paddingOf(this);
    return EdgeInsets.fromLTRB(
      bars.left,
      bars.top + vertical,
      bars.right,
      bars.bottom + vertical,
    );
  }
}

class PageScroll extends StatelessWidget {
  const PageScroll({super.key, this.maxWidth = 560, required this.children});

  final double maxWidth;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: context.edges(vertical: context.isWide ? 36 : 14),
    child: Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

class Missing extends StatelessWidget {
  const Missing({
    super.key,
    this.title,
    required this.text,
    this.actions = const [],
    this.isBusy = false,
  });

  final String? title;
  final String text;
  final List<Widget> actions;
  final bool isBusy;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) => SingleChildScrollView(
      padding: context.edges(),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: max(0, size.maxHeight - context.edges().vertical),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: context.isWide ? 400 : 420),
            child: Inset(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isBusy)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 14),
                      child: Center(child: Busy(size: 22)),
                    ),
                  if (title case final title?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: context.text.titleLarge,
                      ),
                    ),
                  Text(
                    text,
                    textAlign: TextAlign.center,
                    style: context.quietLarge,
                  ),
                  for (final (index, action) in actions.indexed)
                    Padding(
                      padding: EdgeInsets.only(top: index == 0 ? 24 : 10),
                      child: action,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class NoAgent extends StatelessWidget {
  const NoAgent({super.key, required this.page});

  final AppPage page;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final isConnected = state.phase == LinkPhase.connected;
    return PageFrame(
      page: page,
      child: state.agentIsConnecting
          ? const Missing(
              title: 'Connecting to the agent',
              text: 'This can take a few seconds.',
              isBusy: true,
            )
          : Missing(
              title: isConnected
                  ? 'The agent is not running'
                  : 'No device is connected',
              text: isConnected
                  ? '${page.title} needs the agent on the PC.'
                  : 'Plug the dongle into the PC and connect to it.',
              actions: [
                MainButton(
                  AppPage.first.titleIn(state),
                  () => context.pages.jump(AppPage.first),
                ),
                if (isConnected)
                  SideButton(
                    'Use keyboard and mouse',
                    () => context.pages.jump(AppPage.input),
                  ),
              ],
            ),
    );
  }
}

class _Edges extends StatefulWidget {
  const _Edges({
    required this.hasBlur,
    required this.hasBottom,
    required this.child,
  });

  final bool hasBlur;
  final bool hasBottom;
  final Widget child;

  @override
  State<_Edges> createState() => _EdgesState();
}

class _EdgesState extends State<_Edges> {
  final _above = ValueNotifier(0.0);
  final _below = ValueNotifier(0.0);

  static const _fullAfter = 16.0;

  @override
  void dispose() {
    _above.dispose();
    _below.dispose();
    super.dispose();
  }

  bool _measure(ScrollMetrics metrics, int depth, BuildContext? source) {
    if (depth != 0 || metrics.axis != Axis.vertical) return false;
    if (source?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }
    final before = (metrics.extentBefore / _fullAfter).clamp(0.0, 1.0);
    final after = (metrics.extentAfter / _fullAfter).clamp(0.0, 1.0);
    final isReversed = metrics.axisDirection == AxisDirection.up;
    _above.value = isReversed ? after : before;
    _below.value = isReversed ? before : after;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final bars = MediaQuery.paddingOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (event) =>
              _measure(event.metrics, event.depth, event.context),
          child: NotificationListener<ScrollUpdateNotification>(
            onNotification: (event) =>
                _measure(event.metrics, event.depth, event.context),
            child: widget.child,
          ),
        ),
        if (bars.top > 0)
          Align(
            alignment: Alignment.topCenter,
            child: _Edge(
              bar: bars.top,
              fade: 24,
              amount: _above,
              isTop: true,
              hasBlur: widget.hasBlur,
            ),
          ),
        if (bars.bottom > 0)
          Align(
            alignment: Alignment.bottomCenter,
            child: _Edge(
              bar: bars.bottom,
              fade: widget.hasBottom ? 64 : 24,
              amount: _below,
              isTop: false,
              hasBlur: false,
            ),
          ),
      ],
    );
  }
}

class _Edge extends StatelessWidget {
  const _Edge({
    required this.bar,
    required this.fade,
    required this.amount,
    required this.isTop,
    required this.hasBlur,
  });

  final double bar;

  final double fade;
  final ValueNotifier<double> amount;
  final bool isTop;
  final bool hasBlur;

  static const _sigma = 10.0;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isPlain = palette.hasOutlines;
    final paint = CustomPaint(
      painter: _EdgePainter(
        amount: amount,
        color: palette.page,
        line: isPlain ? palette.line : null,
        bar: bar,
        isTop: isTop,
        hasBlur: hasBlur,
      ),
    );
    return IgnorePointer(
      child: SizedBox(
        height: bar + (isPlain ? 0 : fade),
        width: double.infinity,
        child: isPlain || !hasBlur
            ? paint
            : ClipRect(
                child: ValueListenableBuilder(
                  valueListenable: amount,
                  builder: (context, value, child) => BackdropFilter(
                    enabled: value > 0,
                    filter: ui.ImageFilter.blur(sigmaX: _sigma, sigmaY: _sigma),
                    child: child,
                  ),
                  child: paint,
                ),
              ),
      ),
    );
  }
}

class _EdgePainter extends CustomPainter {
  _EdgePainter({
    required this.amount,
    required this.color,
    required this.line,
    required this.bar,
    required this.isTop,
    required this.hasBlur,
  }) : super(repaint: amount);

  final ValueNotifier<double> amount;
  final Color color;
  final Color? line;
  final double bar;
  final bool isTop;
  final bool hasBlur;

  static const _cover = 0.88;

  @override
  void paint(Canvas canvas, Size size) {
    final value = amount.value;
    if (value == 0) return;
    final area = Offset.zero & size;
    if (line case final line?) {
      canvas.drawRect(area, Paint()..color = color);
      final y = isTop ? size.height - 0.5 : 0.5;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        Paint()..color = line,
      );
      return;
    }
    final from = isTop ? Offset.zero : Offset(0, size.height);
    final to = isTop ? Offset(0, size.height) : Offset.zero;
    final solid = max(0.0, bar - 8) / size.height;
    ui.Gradient fade(Color color, double opacity) {
      Color at(double part) => color.withValues(alpha: opacity * value * part);
      return ui.Gradient.linear(
        from,
        to,
        [at(1), at(1), at(0.55), at(0.15), at(0)],
        [0, solid, solid + (1 - solid) * 0.4, solid + (1 - solid) * 0.75, 1],
      );
    }

    if (hasBlur) {
      canvas.drawRect(
        area,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = fade(Colors.black, 1),
      );
    }
    canvas.drawRect(area, Paint()..shader = fade(color, hasBlur ? _cover : 1));
  }

  @override
  bool shouldRepaint(_EdgePainter old) =>
      old.amount != amount ||
      old.color != color ||
      old.line != line ||
      old.bar != bar ||
      old.isTop != isTop ||
      old.hasBlur != hasBlur;
}
