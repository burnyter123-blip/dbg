import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/backend.dart';
import 'common.dart';
import 'edges.dart';
import 'theme.dart';

/// Single commands, or a shell that stays open.
class ShellPage extends StatefulWidget {
  const ShellPage({super.key, required this.openDevicePage});

  final VoidCallback openDevicePage;

  @override
  State<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<ShellPage> {
  bool _interactive = false;

  /// Null selects the default shell of the client.
  String? _shell;

  @override
  Widget build(BuildContext context) {
    final agent = AppScope.of(context).agent;
    if (agent == null) return NoAgent(openDevicePage: widget.openDevicePage);
    if (agent.shells.isEmpty) {
      return const PageFrame(
        child: Missing(
          'The agent found no shell on the client.',
          icon: Icons.terminal,
        ),
      );
    }
    final shell = agent.shells.contains(_shell) ? _shell! : agent.shells.first;
    return LayoutBuilder(
      builder: (context, size) {
        // In landscape, an on-screen keyboard leaves room for little else.
        final room = size.maxHeight - MediaQuery.paddingOf(context).vertical;
        final top = room > 200 ? _choices(context, agent, shell) : null;
        // A new agent connection has none of the old sessions.
        return IndexedStack(
          key: ValueKey(agent.sessionCode),
          index: _interactive ? 1 : 0,
          sizing: StackFit.expand,
          children: [
            _Commands(shell: shell, top: top),
            _Terminal(shell: shell, top: top),
          ],
        );
      },
    );
  }

  Widget _choices(BuildContext context, AgentInfo agent, String shell) {
    final mode = Segments(
      options: const {false: 'Commands', true: 'Terminal'},
      selected: _interactive,
      onSelected: (interactive) => setState(() => _interactive = interactive),
    );
    final shells = Choice(
      tooltip: 'Shell of the client',
      value: shell,
      options: {for (final shell in agent.shells) shell: shell},
      onChanged: (shell) => setState(() => _shell = shell),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, Space.xs),
      child: context.hasLargeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xs,
              children: [mode, shells],
            )
          : Row(
              children: [
                Flexible(
                  flex: 3,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: mode,
                  ),
                ),
                const SizedBox(width: Space.s),
                Flexible(flex: 2, child: shells),
              ],
            ),
    );
  }
}

class _Run {
  _Run(this.command, this.call);

  final String command;
  final PendingCall call;
  String? output;
}

class _Commands extends StatefulWidget {
  const _Commands({required this.shell, required this.top});

  final String shell;
  final Widget? top;

  @override
  State<_Commands> createState() => _CommandsState();
}

class _CommandsState extends State<_Commands> {
  final _command = TextEditingController();
  final _focus = FocusNode();
  final _runs = <_Run>[];

  @override
  void dispose() {
    _command.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final command = _command.text.trim();
    if (command.isEmpty) return;
    context.tick();
    _command.clear();
    _focus.requestFocus();
    final run = _Run(
      command,
      AppScope.read(context).backend.tool('operator', 'run_command', {
        'command': command,
        'shell': widget.shell,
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
  Widget build(BuildContext context) => PageFrame(
    top: widget.top,
    bottom: _InputLine(
      controller: _command,
      focusNode: _focus,
      hint: 'Command',
      action: 'Run',
      onSubmit: _run,
    ),
    child: Builder(
      builder: (context) => _runs.isEmpty
          ? const Missing(
              'Each command runs in a process of its own. Folders and '
              'variables do not carry over to the next one; use the terminal '
              'for that.',
              icon: Icons.terminal,
            )
          : ListView.separated(
              physics: onlyWhenLonger,
              reverse: true,
              padding: context.edges(vertical: Space.l),
              itemCount: _runs.length,
              separatorBuilder: (_, _) => const Divider(height: Space.xl),
              itemBuilder: (context, index) =>
                  _RunView(run: _runs[_runs.length - 1 - index]),
            ),
    ),
  );
}

class _RunView extends StatelessWidget {
  const _RunView({required this.run});

  final _Run run;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Text(
              '> ',
              style: monospace.copyWith(
                fontWeight: FontWeight.w600,
                color: context.colors.primary,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              run.command,
              style: monospace.copyWith(
                fontWeight: FontWeight.w600,
                color: context.colors.primary,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: Space.xs),
      if (run.output case final output?)
        SelectableText(
          output,
          style: monospace.copyWith(color: context.colors.onSurface),
        )
      else
        Row(
          children: [
            Expanded(
              child: StateLabel('Running', context.states.busy, isBusy: true),
            ),
            TextButton(
              onPressed: () {
                context.thud();
                run.call.stop();
              },
              style: TextButton.styleFrom(
                backgroundColor: context.states.badContainer,
                foregroundColor: context.states.bad,
              ),
              child: const Text('Stop'),
            ),
          ],
        ),
    ],
  );
}

class _InputLine extends StatelessWidget {
  const _InputLine({
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.action,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final String action;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) => Composer(
    field: TextField(
      controller: controller,
      focusNode: focusNode,
      style: monospace.copyWith(fontSize: 15, color: context.colors.onSurface),
      autocorrect: false,
      enableSuggestions: false,
      decoration: Composer.decoration(hint),
      onSubmitted: (_) => onSubmit(),
      // Keep the focus and the keyboard on phones.
      onEditingComplete: () {},
    ),
    button: FilledButton(onPressed: onSubmit, child: Text(action)),
  );
}

class _Terminal extends StatefulWidget {
  const _Terminal({required this.shell, required this.top});

  final String shell;
  final Widget? top;

  @override
  State<_Terminal> createState() => _TerminalState();
}

class _TerminalState extends State<_Terminal> {
  static const _maxOutput = 200000;

  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  late final Backend _backend = AppScope.read(context).backend;
  int? _session;
  String _output = '';

  @override
  void dispose() {
    if (_session case final session?) {
      _backend.request('session_close', {'session': session}).result.ignore();
    }
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _append(String text) {
    if (text.isEmpty) return;
    setState(() {
      _output += text;
      if (_output.length > _maxOutput) {
        _output = _output.substring(_output.length - _maxOutput);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(0);
      }
    });
  }

  Future<void> _open() async {
    final session = await guarded(
      context,
      _backend.call('session_open', {'shell': widget.shell}),
    );
    if (session == null || !mounted) return;
    setState(() {
      _session = session as int;
      _output = '';
    });
    _focus.requestFocus();
    await _read(session as int);
  }

  Future<void> _read(int session) async {
    try {
      while (mounted && _session == session) {
        final read =
            await _backend.call('session_read', {
                  'session': session,
                  'wait_ms': 1000,
                })
                as Map<String, Object?>;
        if (!mounted) return;
        _append(read['text'] as String);
        if (read['ended'] as bool) {
          _append('\n[the shell ended]\n');
          break;
        }
      }
    } on BackendException catch (problem) {
      if (!mounted || _session != session) return;
      _append('\n[${problem.message}]\n');
    }
    if (mounted && _session == session) setState(() => _session = null);
  }

  Future<void> _send(String input) async {
    if (_session case final session?) {
      await guarded(
        context,
        _backend.call('session_write', {'session': session, 'input': input}),
      );
    }
  }

  void _submit() {
    _send('${_input.text}\r');
    _input.clear();
    _focus.requestFocus();
  }

  void _close() {
    final session = _session;
    setState(() => _session = null);
    _append('\n[closed]\n');
    _backend.request('session_close', {'session': session}).result.ignore();
  }

  @override
  Widget build(BuildContext context) {
    if (_session == null && _output.isEmpty) {
      return PageFrame(
        top: widget.top,
        child: Missing(
          'A shell that stays open. It keeps its folder and variables and can '
          'run programs that ask questions.',
          icon: Icons.terminal,
          action: FilledButton(
            onPressed: _open,
            child: Text('Open ${widget.shell}'),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, size) => _build(
        context,
        showKeys: size.maxHeight - MediaQuery.paddingOf(context).vertical > 120,
      ),
    );
  }

  Widget _build(BuildContext context, {required bool showKeys}) => PageFrame(
    top: widget.top,
    bottom: _session == null
        ? Padding(
            padding: const EdgeInsets.all(Space.m),
            child: FilledButton(
              onPressed: _open,
              child: Text('Open ${widget.shell}'),
            ),
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showKeys) _keys(context),
              CallbackShortcuts(
                bindings: {
                  if (!_hasSelection)
                    const SingleActivator(
                      LogicalKeyboardKey.keyC,
                      control: true,
                    ): () =>
                        _send('\x03'),
                },
                child: _InputLine(
                  controller: _input,
                  focusNode: _focus,
                  hint: 'Input',
                  action: 'Send',
                  onSubmit: _submit,
                ),
              ),
            ],
          ),
    child: LayoutBuilder(
      // Reversed: the last line stays visible when an on-screen keyboard
      // opens. Short output still starts at the top.
      builder: (context, size) => SingleChildScrollView(
        controller: _scroll,
        reverse: true,
        child: Container(
          constraints: BoxConstraints(minHeight: size.maxHeight),
          padding: context.edges(),
          alignment: Alignment.topLeft,
          child: SelectableText(
            _output,
            style: monospace.copyWith(color: context.colors.onSurface),
          ),
        ),
      ),
    ),
  );

  Widget _keys(BuildContext context) {
    final keys = [
      for (final (label, icon, input) in const [
        ('Ctrl+C', null, '\x03'),
        ('Ctrl+D', null, '\x04'),
        ('Tab', null, '\t'),
        ('Esc', null, '\x1b'),
        ('Up', Icons.arrow_upward, '\x1b[A'),
        ('Down', Icons.arrow_downward, '\x1b[B'),
      ])
        KeyCap(label: label, icon: icon, onPressed: () => _send(input)),
    ];
    return context.isPhone
        ? Padding(
            padding: const EdgeInsets.only(top: Space.xs, right: Space.xs),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: Space.m),
                    child: Row(spacing: 6, children: keys),
                  ),
                ),
                IconButton(
                  tooltip: 'Close shell',
                  onPressed: _close,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          )
        : Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ...keys,
                TextButton(onPressed: _close, child: const Text('Close shell')),
              ],
            ),
          );
  }

  bool get _hasSelection =>
      _input.selection.isValid && !_input.selection.isCollapsed;
}
