import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../app_state.dart';
import '../core/backend.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

class TerminalPage extends StatefulWidget {
  const TerminalPage({super.key});

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  static const _modes = {true: 'Open shell', false: 'Single commands'};

  bool _keepsShell = true;

  String? _shell;

  String? _agentSession;
  _ShellSession? _session;
  final _runs = <_Run>[];

  final _input = TextEditingController();
  final _focus = FocusNode();
  final _keys = FocusNode();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final agent = AppScope.of(context).agent;
    if (agent == null || agent.session == _agentSession) return;
    _agentSession = agent.session;
    _session?.dispose();
    _session = _ShellSession(AppScope.read(context).backend)
      ..addListener(_onChange);
    _runs.clear();
  }

  @override
  void dispose() {
    _session?.dispose();
    _input.dispose();
    _focus.dispose();
    _keys.dispose();
    super.dispose();
  }

  void _onChange() => setState(() {});

  Future<void> _open(String shell) async {
    context.tick();
    final session = _session!;
    await guarded(context, session.open(shell));
    if (mounted && session.isOpen) _keys.requestFocus();
  }

  void _submit(String shell) {
    _run(shell);
    _input.clear();
    _focus.requestFocus();
  }

  Future<void> _run(String shell) async {
    final command = _input.text.trim();
    if (command.isEmpty) return;
    context.tick();
    final run = _Run(
      command,
      AppScope.read(context).backend.tool('operator', 'run_command', {
        'command': command,
        'shell': shell,
      }),
    );
    setState(() => _runs.add(run));
    String output;
    try {
      output = await run.call.result as String;
    } on BackendException catch (problem) {
      output = problem.message;
    }
    if (mounted) setState(() => run.output = output.trimRight());
  }

  @override
  Widget build(BuildContext context) {
    final agent = AppScope.of(context).agent;
    if (agent == null) return const NoAgent(page: AppPage.terminal);
    if (agent.shells.isEmpty) {
      return const PageFrame(
        page: AppPage.terminal,
        child: Missing(text: 'The agent found no shell on the PC.'),
      );
    }
    final shell = agent.shells.contains(_shell) ? _shell! : agent.shells.first;
    final session = _session!;
    return PageFrame(
      page: AppPage.terminal,
      hasBlur: false,
      action: RoundButton(
        icon: Lucide.ellipsis,
        tooltip: 'Shell and mode',
        onPressed: () => _openOptions(agent),
      ),
      bar: [
        Expanded(
          child: Row(
            spacing: 8,
            children: [
              SizedBox(
                width: 250,
                child: Segments(
                  options: _modes,
                  selected: _keepsShell,
                  onSelected: _setMode,
                ),
              ),
              Flexible(
                child: Choice(
                  tooltip: 'Shell',
                  value: shell,
                  options: {
                    for (final name in agent.shells) name: shellName(name),
                  },
                  onChanged: (shell) => setState(() => _shell = shell),
                ),
              ),
            ],
          ),
        ),
        if (session.isOpen)
          Pill(label: 'Close the shell', onPressed: session.close),
      ],
      bottom: _buildBottom(context, session, shell),
      child: _keepsShell
          ? _buildShell(context, session, shell)
          : Builder(builder: _buildRuns),
    );
  }

  void _setMode(bool keepsShell) => setState(() => _keepsShell = keepsShell);

  Future<void> _openOptions(AgentInfo agent) => showSheet<void>(
    context,
    title: 'Terminal',
    builder: (context) => StatefulBuilder(
      builder: (context, rebuild) {
        final chosen = agent.shells.contains(_shell)
            ? _shell
            : agent.shells.first;
        final session = _session!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Inset(
              top: 8,
              child: Segments(
                options: _modes,
                selected: _keepsShell,
                onSelected: (mode) {
                  _setMode(mode);
                  rebuild(() {});
                },
              ),
            ),
            Inset(
              top: 10,
              child: Text(
                _keepsShell ? _shellNote : _runNote,
                style: context.text.bodySmall,
              ),
            ),
            const Heading('Shell'),
            for (final name in agent.shells)
              LineButton(
                title: shellName(name),
                isSelected: name == chosen,
                trailing: name == chosen ? Lucide.check : null,
                onTap: () {
                  context.tick();
                  setState(() => _shell = name);
                  Navigator.pop(context);
                },
              ),
            if (session.isOpen)
              LineButton(
                title: 'Close ${shellName(session.shell)}',
                color: context.palette.bad,
                trailing: null,
                onTap: () {
                  session.close();
                  Navigator.pop(context);
                },
              ),
          ],
        );
      },
    ),
  );

  static const _shellNote =
      'The shell stays open, keeps its folder and variables, and can run '
      'programs that ask questions.';
  static const _runNote =
      'Each command runs in a process of its own. Folders and variables do not '
      'carry over to the next one.';

  Widget _buildShell(
    BuildContext context,
    _ShellSession session,
    String shell,
  ) {
    final start = Missing(
      title: shellName(shell),
      text: _shellNote,
      actions: [
        FilledButton(
          onPressed: () => _open(shell),
          child: FitText('Open ${shellName(shell)}'),
        ),
        if (!context.isWide)
          OutlinedButton(
            onPressed: () => _setMode(false),
            child: const FitText('Run single commands'),
          ),
      ],
    );
    final palette = context.palette;
    final view = TerminalView(
      session.terminal,
      focusNode: _keys,
      readOnly: !session.isOpen,
      theme: _terminalTheme(palette, Theme.of(context).brightness),
      textStyle: TerminalStyle(
        fontFamily: monospace.fontFamily!,
        fontFamilyFallback: monospace.fontFamilyFallback!,
        fontSize: context.isWide ? 13.5 : 12,
        height: 1.25,
      ),
      padding:
          context.edges(vertical: 10) +
          EdgeInsets.symmetric(horizontal: context.isWide ? 22 : 12),
      keyboardType: TextInputType.visiblePassword,
      keyboardAppearance: Theme.of(context).brightness,
      deleteDetection: context.isTouch,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.keyC, control: true, shift: true):
            CopySelectionTextIntent.copy,
        SingleActivator(LogicalKeyboardKey.keyV, control: true, shift: true):
            PasteTextIntent(SelectionChangedCause.keyboard),
      },
    );
    return session.isOpen || session.hasOutput
        ? view
        : Stack(
            fit: StackFit.expand,
            children: [
              Offstage(child: view),
              start,
            ],
          );
  }

  static TerminalTheme _terminalTheme(Palette palette, Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    Color pick(int dark, int light) => Color(isDark ? dark : light);
    return TerminalTheme(
      cursor: palette.ink,
      selection: palette.main.withValues(alpha: 0.3),
      foreground: palette.ink,
      background: palette.page,
      black: pick(0xff2b2b2b, 0xff1f1f1f),
      red: pick(0xffef6b6b, 0xffc0362c),
      green: pick(0xff6fcf7f, 0xff2a7d3f),
      yellow: pick(0xffe0c060, 0xff96690a),
      blue: pick(0xff6fa8ef, 0xff2459b8),
      magenta: pick(0xffc58af0, 0xff8a3fb0),
      cyan: pick(0xff5fcfd0, 0xff167f86),
      white: pick(0xffd0d0d0, 0xff6b6b6b),
      brightBlack: pick(0xff7a7a7a, 0xff8a8a8a),
      brightRed: pick(0xffff8f8f, 0xffd9483d),
      brightGreen: pick(0xff8fe59f, 0xff35994e),
      brightYellow: pick(0xfff0d680, 0xffb07f10),
      brightBlue: pick(0xff8fc0ff, 0xff3470d8),
      brightMagenta: pick(0xffd9a8ff, 0xffa255c8),
      brightCyan: pick(0xff80e4e4, 0xff1e98a0),
      brightWhite: pick(0xffffffff, 0xff3a3a3a),
      searchHitBackground: palette.warnFill,
      searchHitBackgroundCurrent: palette.warn,
      searchHitForeground: palette.ink,
    );
  }

  Widget _buildRuns(BuildContext context) => _runs.isEmpty
      ? const Missing(title: 'Single commands', text: _runNote)
      : Align(
          alignment: Alignment.topCenter,
          child: ListView.separated(
            physics: onlyWhenLonger,
            reverse: true,
            shrinkWrap: true,
            padding:
                context.edges() +
                EdgeInsets.symmetric(horizontal: context.isWide ? 26 : 20),
            itemCount: _runs.length,
            separatorBuilder: (_, _) => const SizedBox(height: 22),
            itemBuilder: (context, index) =>
                _RunView(run: _runs[_runs.length - 1 - index]),
          ),
        );

  Widget? _buildBottom(
    BuildContext context,
    _ShellSession session,
    String shell,
  ) {
    final sides = EdgeInsets.symmetric(horizontal: context.isWide ? 18 : 16);
    if (_keepsShell && !session.isOpen) {
      return !session.hasOutput
          ? null
          : Padding(
              padding: sides,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(touchTarget),
                ),
                onPressed: () => _open(shell),
                child: FitText('Open ${shellName(shell)}'),
              ),
            );
    }
    if (_keepsShell) return context.isTouch ? _buildKeys(context) : null;
    return Padding(
      padding: sides,
      child: Composer(
        controller: _input,
        focusNode: _focus,
        hint: 'Command',
        action: 'Run',
        isCode: true,
        keepsKeyboard: true,
        onSubmit: () => _submit(shell),
      ),
    );
  }

  Widget _buildKeys(BuildContext context) {
    final session = _session!;
    Widget key(
      String label,
      TerminalKey key, {
      IconData? icon,
      bool ctrl = false,
    }) => Pill(
      label: icon == null ? label : null,
      icon: icon,
      tooltip: icon == null ? null : label,
      isMonospaced: true,
      onPressed: () {
        context.tick();
        session.terminal.keyInput(key, ctrl: ctrl);
        _keys.requestFocus();
      },
    );
    Widget holding(String label) => Pill(
      label: label,
      isMonospaced: true,
      isHeld: session.held == label,
      onPressed: () {
        context.tick();
        session.hold(session.held == label ? null : label);
        _keys.requestFocus();
      },
    );
    return Align(
      alignment: Alignment.centerLeft,
      heightFactor: 1,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Row(
          spacing: 8,
          children: [
            key('Esc', TerminalKey.escape),
            key('Tab', TerminalKey.tab),
            holding('Ctrl'),
            holding('Alt'),
            key('Up', TerminalKey.arrowUp, icon: Lucide.arrowUp),
            key('Down', TerminalKey.arrowDown, icon: Lucide.arrowDown),
            key('Left', TerminalKey.arrowLeft, icon: Lucide.arrowLeft),
            key('Right', TerminalKey.arrowRight, icon: Lucide.arrowRight),
            key('Ctrl+C', TerminalKey.keyC, ctrl: true),
            key('Ctrl+D', TerminalKey.keyD, ctrl: true),
          ],
        ),
      ),
    );
  }
}

class _ShellSession extends ChangeNotifier {
  _ShellSession(this._backend) {
    terminal.onOutput = _type;
    terminal.onResize = (columns, rows, _, _) => _resize(columns, rows);
  }

  final Backend _backend;
  final terminal = Terminal(maxLines: 5000);
  int? _id;
  bool _isDisposed = false;
  bool _hasOutput = false;
  String shell = '';

  String? held;
  Future<void> _sending = Future.value();

  bool get isOpen => _id != null;
  bool get hasOutput => _hasOutput;

  Future<void> open(String shell) async {
    final id =
        await _backend.call('session_open', {
              'shell': shell,
              'cols': terminal.viewWidth,
              'rows': terminal.viewHeight,
            })
            as int;
    if (_isDisposed) return _closeAtClient(id);
    _id = id;
    this.shell = shell;
    if (_hasOutput) terminal.write('\r\n');
    _hasOutput = true;
    notifyListeners();
    unawaited(_read(id));
  }

  Future<void> _read(int id) async {
    final text = const Utf8Decoder(
      allowMalformed: true,
    ).startChunkedConversion(_TerminalSink(terminal));
    try {
      while (_id == id) {
        final read =
            await _backend.call('session_read', {
                  'session': id,
                  'wait_ms': 1000,
                  'raw': true,
                })
                as Map<String, Object?>;
        if (_isDisposed) return;
        text.add(base64Decode(read['data']! as String));
        if (read['ended']! as bool) {
          _say('the shell ended');
          break;
        }
      }
    } on BackendException catch (problem) {
      if (_id != id) return;
      _say(problem.message);
    }
    if (_id != id) return;
    _id = null;
    notifyListeners();
  }

  void _say(String text) => terminal.write('\r\n[$text]\r\n');

  void hold(String? key) {
    held = key;
    notifyListeners();
  }

  void _type(String input) {
    final id = _id;
    if (id == null) return;
    if (held case final key? when input.length == 1) {
      input = key == 'Ctrl'
          ? String.fromCharCode(input.toUpperCase().codeUnitAt(0) & 0x1f)
          : '\x1b$input';
    }
    if (held != null) hold(null);
    _sending = _sending.then(
      (_) => _backend
          .call('session_write', {'session': id, 'input': input, 'keys': true})
          .then((_) {}, onError: (_) {}),
    );
  }

  void _resize(int columns, int rows) {
    if (_id case final id?) {
      _backend.call('session_resize', {
        'session': id,
        'cols': columns,
        'rows': rows,
      }).ignore();
    }
  }

  void close() {
    final id = _id;
    if (id == null) return;
    _id = null;
    _say('closed');
    notifyListeners();
    _closeAtClient(id);
  }

  void _closeAtClient(int id) =>
      _backend.request('session_close', {'session': id}).result.ignore();

  @override
  void dispose() {
    _isDisposed = true;
    if (_id case final id?) _closeAtClient(id);
    _id = null;
    super.dispose();
  }
}

class _TerminalSink implements Sink<String> {
  _TerminalSink(this.terminal);

  final Terminal terminal;

  @override
  void add(String text) => terminal.write(text);

  @override
  void close() {}
}

class _Run {
  _Run(this.command, this.call);

  final String command;
  final PendingCall call;
  String? output;
}

class _RunView extends StatelessWidget {
  const _RunView({required this.run});

  final _Run run;

  @override
  Widget build(BuildContext context) {
    final style = monospace.copyWith(color: context.palette.ink);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Text(
                '> ',
                style: style.copyWith(color: context.palette.faint),
              ),
            ),
            Expanded(
              child: SelectableText(
                run.command,
                style: style.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (run.output case final output?)
          SelectableText(
            output.isEmpty ? 'Done, without output' : output,
            style: output.isEmpty
                ? style.copyWith(color: context.palette.mute)
                : style,
          )
        else
          Row(
            children: [
              const Busy(),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Running',
                  style: context.text.bodyMedium!.copyWith(
                    color: context.palette.mute,
                  ),
                ),
              ),
              Pill(
                icon: Lucide.square,
                label: 'Stop',
                tooltip: 'Stop this command',
                color: context.palette.bad,
                onPressed: () {
                  context.thud();
                  run.call.stop();
                },
              ),
            ],
          ),
      ],
    );
  }
}
