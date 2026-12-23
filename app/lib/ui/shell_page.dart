import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/backend.dart';
import 'common.dart';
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
      return const Missing('The agent found no shell on the client.');
    }
    final shell = agent.shells.contains(_shell) ? _shell! : agent.shells.first;
    return LayoutBuilder(
      builder: (context, size) =>
          // In landscape, an on-screen keyboard leaves room for little else.
          _build(context, agent, shell, showChoice: size.maxHeight > 240),
    );
  }

  Widget _build(
    BuildContext context,
    AgentInfo agent,
    String shell, {
    required bool showChoice,
  }) {
    return Column(
      children: [
        if (showChoice) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 16,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: Text('Commands')),
                      ButtonSegment(value: true, label: Text('Terminal')),
                    ],
                    selected: {_interactive},
                    onSelectionChanged: (selection) =>
                        setState(() => _interactive = selection.first),
                  ),
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: shell,
                      isDense: true,
                      style: context.text.bodyMedium,
                      items: [
                        for (final shell in agent.shells)
                          DropdownMenuItem(value: shell, child: Text(shell)),
                      ],
                      onChanged: (shell) => setState(() => _shell = shell),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(),
        ],
        Expanded(
          // A new agent connection has none of the old sessions.
          child: IndexedStack(
            key: ValueKey(agent.sessionCode),
            index: _interactive ? 1 : 0,
            sizing: StackFit.expand,
            children: [
              _Commands(shell: shell),
              _Terminal(shell: shell),
            ],
          ),
        ),
      ],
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
  const _Commands({required this.shell});

  final String shell;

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
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: _runs.isEmpty
            ? const Missing(
                'Each command runs in a process of its own. Folders and '
                'variables do not carry over to the next one; use the terminal '
                'for that.',
              )
            : ListView.builder(
                reverse: true,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: _runs.length,
                itemBuilder: (context, index) =>
                    _RunView(run: _runs[_runs.length - 1 - index]),
              ),
      ),
      const Divider(),
      _InputLine(
        controller: _command,
        focusNode: _focus,
        hint: 'Command',
        action: 'Run',
        onSubmit: _run,
      ),
    ],
  );
}

class _RunView extends StatelessWidget {
  const _RunView({required this.run});

  final _Run run;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SelectableText(
                '> ${run.command}',
                style: monospace.copyWith(
                  fontWeight: FontWeight.w600,
                  color: context.colors.primary,
                ),
              ),
            ),
            if (run.output == null)
              TextButton(onPressed: run.call.stop, child: const Text('Stop')),
          ],
        ),
        SelectableText(run.output ?? 'Running', style: monospace),
      ],
    ),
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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(10),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            style: monospace,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(hintText: hint),
            onSubmitted: (_) => onSubmit(),
            // Keep the focus and the keyboard on phones.
            onEditingComplete: () {},
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(onPressed: onSubmit, child: Text(action)),
      ],
    ),
  );
}

class _Terminal extends StatefulWidget {
  const _Terminal({required this.shell});

  final String shell;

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
      return Missing(
        'A shell that stays open. It keeps its folder and variables and can '
        'run programs that ask questions.',
        action: FilledButton(
          onPressed: _open,
          child: Text('Open ${widget.shell}'),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, size) =>
          _build(context, showKeys: size.maxHeight > 160),
    );
  }

  Widget _build(BuildContext context, {required bool showKeys}) {
    final keys = [
      for (final (label, input) in const [
        ('Ctrl+C', '\x03'),
        ('Ctrl+D', '\x04'),
        ('Tab', '\t'),
        ('Esc', '\x1b'),
        ('Up', '\x1b[A'),
        ('Down', '\x1b[B'),
      ])
        OutlinedButton(onPressed: () => _send(input), child: Text(label)),
      OutlinedButton(onPressed: _close, child: const Text('Close shell')),
    ];
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            // Reversed: the last line stays visible when an on-screen keyboard
            // opens. Short output still starts at the top.
            builder: (context, size) => SingleChildScrollView(
              controller: _scroll,
              reverse: true,
              child: Container(
                constraints: BoxConstraints(minHeight: size.maxHeight),
                padding: const EdgeInsets.all(14),
                alignment: Alignment.topLeft,
                child: SelectableText(_output, style: monospace),
              ),
            ),
          ),
        ),
        const Divider(),
        if (_session == null)
          Padding(
            padding: const EdgeInsets.all(10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                onPressed: _open,
                child: Text('Open ${widget.shell}'),
              ),
            ),
          )
        else ...[
          if (showKeys)
            context.isPhone
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
                      child: Row(spacing: 6, children: keys),
                    ),
                  )
                : Container(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                    child: Wrap(spacing: 6, runSpacing: 6, children: keys),
                  ),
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
      ],
    );
  }

  bool get _hasSelection =>
      _input.selection.isValid && !_input.selection.isCollapsed;
}
