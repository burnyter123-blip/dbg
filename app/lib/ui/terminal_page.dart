import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/backend.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// A shell that stays open, or single commands.
class TerminalPage extends StatefulWidget {
  const TerminalPage({super.key});

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  static const _modes = {true: 'Open shell', false: 'Single commands'};

  bool _keepsShell = true;

  /// Null selects the default shell of the PC.
  String? _shell;

  /// Those of the agent connection with this code. A new one has none of them.
  String? _agentSession;
  _ShellSession? _session;
  final _runs = <_Run>[];

  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  /// The key held for the next letter.
  String? _held;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final agent = AppScope.of(context).agent;
    if (agent == null || agent.session == _agentSession) return;
    _agentSession = agent.session;
    _session?.dispose();
    _session = _ShellSession(AppScope.read(context).backend)
      ..addListener(_onOutput);
    _runs.clear();
  }

  @override
  void dispose() {
    _session?.dispose();
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onOutput() {
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  Future<void> _open(String shell) async {
    context.tick();
    final session = _session!;
    await guarded(context, session.open(shell));
    if (mounted && session.isOpen) _focus.requestFocus();
  }

  Future<void> _send(String input) async {
    if (_held != null) setState(() => _held = null);
    await guarded(context, _session!.send(input));
  }

  void _submit(String shell) {
    if (_keepsShell) {
      _send('${_input.text}\r');
    } else {
      _run(shell);
    }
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

  /// With Ctrl or Alt held, a letter goes to the shell at once.
  late final _heldKeys = TextInputFormatter.withFunction((before, after) {
    final held = _held;
    final position = after.selection.baseOffset;
    if (held == null ||
        after.text.length != before.text.length + 1 ||
        position < 1) {
      return after;
    }
    final letter = after.text[position - 1];
    scheduleMicrotask(
      () => _send(
        held == 'Ctrl'
            ? String.fromCharCode(letter.toUpperCase().codeUnitAt(0) & 0x1f)
            : '\x1b$letter',
      ),
    );
    return before;
  });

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

  /// On phones. The bar has the same on computers.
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
    if (!session.isOpen && session.output.isEmpty) {
      return Missing(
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
    }
    return LayoutBuilder(
      // Reversed: the last line stays visible when an on-screen keyboard opens.
      // Short output still starts at the top.
      builder: (context, size) => SingleChildScrollView(
        controller: _scroll,
        reverse: true,
        child: Container(
          constraints: BoxConstraints(minHeight: size.maxHeight),
          padding:
              context.edges() +
              EdgeInsets.symmetric(horizontal: context.isWide ? 26 : 20),
          alignment: Alignment.topLeft,
          child: SelectableText.rich(_colored(context, session)),
        ),
      ),
    );
  }

  static final _prompt = RegExp(
    r'^(PS [^\n>]*>|[A-Za-z]:\\[^\n>]*>|[^\s@]+@[^\n#$]*[#$])(?=\s|$)',
    multiLine: true,
  );

  /// Prompts are quieter than commands and their output.
  static TextSpan _colored(BuildContext context, _ShellSession session) {
    final text = session.output;
    final quiet = TextStyle(color: context.palette.faint);
    var end = 0;
    return TextSpan(
      style: monospace.copyWith(color: context.palette.ink),
      children: [
        for (final match in _prompt.allMatches(text)) ...[
          TextSpan(text: text.substring(end, match.start)),
          TextSpan(
            text: text.substring(match.start, end = match.end),
            style: quiet,
          ),
        ],
        TextSpan(text: text.substring(end)),
        if (session.isOpen)
          TextSpan(
            text: '\u00a0',
            style: TextStyle(backgroundColor: context.palette.ink),
          ),
      ],
    );
  }

  Widget _buildRuns(BuildContext context) => _runs.isEmpty
      ? const Missing(title: 'Single commands', text: _runNote)
      : Align(
          alignment: Alignment.topCenter,
          child: ListView.separated(
            physics: onlyWhenLonger,
            reverse: true,
            // Few commands start at the top.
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
      return session.output.isEmpty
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
    final composer = Padding(
      padding: sides,
      child: Composer(
        controller: _input,
        focusNode: _focus,
        hint: 'Command',
        action: _keepsShell ? 'Send' : 'Run',
        isCode: true,
        keepsKeyboard: true,
        inputFormatters: [if (_keepsShell) _heldKeys],
        onSubmit: () => _submit(shell),
      ),
    );
    if (!_keepsShell) return composer;
    // In landscape, an on-screen keyboard leaves room for little else.
    final hasKeys =
        MediaQuery.sizeOf(context).height -
            View.of(context).viewInsets.bottom /
                View.of(context).devicePixelRatio >
        360;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasKeys) _buildKeys(context),
        CallbackShortcuts(
          bindings: {
            if (!_hasSelection)
              const SingleActivator(
                LogicalKeyboardKey.keyC,
                control: true,
              ): () =>
                  _send('\x03'),
          },
          child: composer,
        ),
      ],
    );
  }

  Widget _buildKeys(BuildContext context) {
    Widget key(String label, String input, [IconData? icon]) => Pill(
      label: icon == null ? label : null,
      icon: icon,
      tooltip: icon == null ? null : label,
      isMonospaced: true,
      onPressed: () {
        context.tick();
        _send(input);
      },
    );
    Widget holding(String label) => Pill(
      label: label,
      isMonospaced: true,
      isHeld: _held == label,
      onPressed: () {
        context.tick();
        setState(() => _held = _held == label ? null : label);
        if (_held != null) _focus.requestFocus();
      },
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.fromLTRB(
          context.isWide ? 18 : 16,
          0,
          16,
          context.isTouch ? 8 : 10,
        ),
        child: Row(
          spacing: 8,
          children: [
            key('Esc', '\x1b'),
            key('Tab', '\t'),
            holding('Ctrl'),
            holding('Alt'),
            key('Up', '\x1b[A', Lucide.arrowUp),
            key('Down', '\x1b[B', Lucide.arrowDown),
            key('Ctrl+C', '\x03'),
            key('Ctrl+D', '\x04'),
          ],
        ),
      ),
    );
  }

  bool get _hasSelection =>
      _input.selection.isValid && !_input.selection.isCollapsed;
}

/// A shell on the PC and everything it has written.
class _ShellSession extends ChangeNotifier {
  _ShellSession(this._backend);

  static const _maxOutput = 200000;

  final Backend _backend;
  int? _id;
  bool _isDisposed = false;
  String shell = '';
  String output = '';

  bool get isOpen => _id != null;

  Future<void> open(String shell) async {
    final id = await _backend.call('session_open', {'shell': shell}) as int;
    if (_isDisposed) return _closeAtClient(id);
    _id = id;
    this.shell = shell;
    output = '';
    notifyListeners();
    unawaited(_read(id));
  }

  Future<void> _read(int id) async {
    try {
      while (_id == id) {
        final read =
            await _backend.call('session_read', {
                  'session': id,
                  'wait_ms': 1000,
                })
                as Map<String, Object?>;
        if (_isDisposed) return;
        _append(read['text'] as String);
        if (read['ended'] as bool) {
          _append('\n[the shell ended]\n');
          break;
        }
      }
    } on BackendException catch (problem) {
      if (_id != id) return;
      _append('\n[${problem.message}]\n');
    }
    if (_id != id) return;
    _id = null;
    notifyListeners();
  }

  void _append(String text) {
    if (text.isEmpty) return;
    output += text;
    if (output.length > _maxOutput) {
      output = output.substring(output.length - _maxOutput);
    }
    notifyListeners();
  }

  Future<void> send(String input) async {
    if (_id case final id?) {
      await _backend.call('session_write', {'session': id, 'input': input});
    }
  }

  void close() {
    final id = _id;
    if (id == null) return;
    _id = null;
    _append('\n[closed]\n');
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
