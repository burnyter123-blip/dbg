import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../assistant/claude_api.dart';
import '../settings.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return PageFrame(
      page: AppPage.settings,
      child: PageScroll(
        maxWidth: 600,
        children: [
          if (state.settings.secretProblem case final problem?)
            Inset(bottom: 12, child: Note(problem)),
          const _ClaudeSettings(),
          const _ScreenAccess(),
          if (state.platform.offersMcpServer) const _McpSettings(),
          const Heading('App', top: 34),
          if (!context.isWide)
            LineButton(
              icon: AppPage.activity.icon,
              title: AppPage.activity.title,
              onTap: () => context.pages.open(AppPage.activity),
            ),
          LineButton(
            icon: Lucide.fileText,
            title: 'Licences',
            onTap: () =>
                showLicensePage(context: context, applicationName: 'rdbg'),
          ),
        ],
      ),
    );
  }
}

/// A name with its value or explanation below, and a control next to it.
class _Setting extends StatelessWidget {
  const _Setting({required this.name, this.text, required this.control});

  final String name;
  final String? text;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(name, style: context.text.titleSmall),
        if (text case final text?) Text(text, style: context.text.bodySmall),
      ],
    );
    return Inset(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: context.isTouch ? 56 : 44),
        child: context.hasLargeText
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [words, control],
              )
            : Row(
                children: [
                  Expanded(child: words),
                  const SizedBox(width: 14),
                  control,
                ],
              ),
      ),
    );
  }
}

/// A switch that can be tapped anywhere on its line.
class _SwitchLine extends StatelessWidget {
  const _SwitchLine({
    required this.name,
    this.text,
    required this.value,
    required this.onChanged,
  });

  final String name;
  final String? text;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () => _change(context, !value),
        child: _Setting(
          name: name,
          text: text,
          control: Switch(
            value: value,
            onChanged: (on) => _change(context, on),
          ),
        ),
      ),
    ),
  );

  void _change(BuildContext context, bool on) {
    context.tick();
    onChanged(on);
  }
}

class _Explanation extends StatelessWidget {
  const _Explanation(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Inset(top: 6, child: Text(text, style: context.text.bodySmall));
}

class _ClaudeSettings extends StatefulWidget {
  const _ClaudeSettings();

  @override
  State<_ClaudeSettings> createState() => _ClaudeSettingsState();
}

class _ClaudeSettingsState extends State<_ClaudeSettings> {
  final _key = TextEditingController();

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _save() {
    final key = _key.text.trim();
    if (key.isEmpty) return;
    AppScope.read(context).settings.setApiKey(key);
    _key.clear();
  }

  bool _connecting = false;

  Future<void> _connect() async {
    final state = AppScope.read(context);
    final flow = state.startClaudeSignIn();
    try {
      await state.openSignIn(flow);
    } on Object {
      await Clipboard.setData(ClipboardData(text: flow.url.toString()));
      if (!mounted) return;
      showMessage(
        context,
        'Could not open the browser. The sign-in link is copied: open it, '
        'then paste the code here.',
      );
    }
    if (!mounted) return;
    final pasted = await askText(
      context,
      title: 'Paste the code',
      action: 'Connect',
      note:
          'Sign in to Claude in the browser, allow access, then copy the code '
          'it shows and paste it here.',
    );
    if (pasted == null || pasted.trim().isEmpty || !mounted) return;
    setState(() => _connecting = true);
    try {
      await state.completeClaudeSignIn(flow, pasted);
      if (mounted) showMessage(context, 'Claude subscription connected.');
    } on ClaudeException catch (problem) {
      if (mounted) showMessage(context, problem.message);
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    final method = settings.claudeAuthMethod;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Heading('Claude', top: 0),
        Inset(
          top: 4,
          bottom: 4,
          child: Segments<ClaudeAuthMethod>(
            options: const {
              ClaudeAuthMethod.subscription: 'Subscription',
              ClaudeAuthMethod.apiKey: 'API key',
            },
            selected: method,
            onSelected: (chosen) => settings.claudeAuthMethod = chosen,
          ),
        ),
        if (method == ClaudeAuthMethod.subscription)
          _subscription(context, settings)
        else
          _apiKey(context, settings),
        _Setting(
          name: 'Model',
          control: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Choice(
              tooltip: 'Model',
              value: settings.model,
              options: {for (final model in claudeModels) model: model.name},
              onChanged: (model) => settings.model = model,
            ),
          ),
        ),
        _Explanation(
          method == ClaudeAuthMethod.subscription
              ? 'Your Claude subscription is used for requests to '
                    'api.anthropic.com, the same way the Claude Code CLI uses '
                    'it. Chats and the command output in them go there too.'
              : 'The key is used for requests to api.anthropic.com only. Chats '
                    'and the command output in them go there too. Claude Opus '
                    '5.6 and Fable 5.2 need an API organization with 30-day '
                    'data retention.',
        ),
      ],
    );
  }

  Widget _subscription(BuildContext context, Settings settings) {
    if (settings.subscription != null) {
      return _Setting(
        name: 'Claude subscription',
        text: settings.secretProblem != null
            ? 'Connected until the app closes'
            : context.isPhone
            ? 'Connected, encrypted by the Android Keystore'
            : 'Connected, stored in the system keyring',
        control: Pill(
          label: 'Disconnect',
          tooltip: 'Disconnect the Claude subscription',
          onPressed: () => AppScope.read(context).disconnectClaude(),
        ),
      );
    }
    return Inset(
      top: 10,
      bottom: 8,
      child: Align(
        alignment: Alignment.centerLeft,
        child: FilledButton(
          onPressed: _connecting ? null : _connect,
          child: Text(_connecting ? 'Connecting…' : 'Connect Claude'),
        ),
      ),
    );
  }

  Widget _apiKey(BuildContext context, Settings settings) {
    if (settings.apiKey == null) {
      return Inset(
        top: 4,
        bottom: 8,
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _key,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                // Above the fade at the bottom of the page.
                scrollPadding: const EdgeInsets.all(48),
                style: context.text.bodyLarge,
                decoration: const InputDecoration(
                  hintText: 'API key, sk-ant-…',
                ),
                onSubmitted: (_) => _save(),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(onPressed: _save, child: const Text('Save')),
          ],
        ),
      );
    }
    return _Setting(
      name: 'API key',
      text: settings.secretProblem != null
          ? 'Set until the app closes'
          : context.isPhone
          ? 'Stored, encrypted by the Android Keystore'
          : 'Stored in the system keyring',
      control: Pill(
        label: 'Remove',
        tooltip: 'Remove the API key',
        onPressed: () => settings.setApiKey(null),
      ),
    );
  }
}

class _ScreenAccess extends StatelessWidget {
  const _ScreenAccess();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final allowed = state.settings.screenAccess;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Heading('Screen of the PC', top: 34),
        _SwitchLine(
          name: 'Let Claude see the screen and use the pointer',
          value: allowed,
          onChanged: (on) => guarded(context, state.setScreenAccess(on)),
        ),
        _Explanation(
          [
            "What is visible on the PC's screen is then sent to the Claude API",
            if (state.platform.offersMcpServer)
              ', also when Claude Code uses the MCP server',
            '. Pictures that are already in a chat stay in it until you start '
                'a new one.',
          ].join(),
        ),
        if (allowed &&
            state.conversation.items.isNotEmpty &&
            !state.conversation.hasTool('screenshot'))
          const Inset(
            top: 12,
            child: Note(
              'Claude can use it from the next new chat on.',
              isProblem: false,
            ),
          ),
      ],
    );
  }
}

class _McpSettings extends StatefulWidget {
  const _McpSettings();

  @override
  State<_McpSettings> createState() => _McpSettingsState();
}

class _McpSettingsState extends State<_McpSettings> {
  bool _showToken = false;

  Future<void> _changePort() async {
    final state = AppScope.read(context);
    final text = await askText(
      context,
      title: 'Port',
      action: 'Use',
      initial: '${state.settings.mcpPort}',
      keyboard: TextInputType.number,
    );
    if (text == null || !mounted) return;
    final port = int.tryParse(text);
    if (port == null || port < 1024 || port > 65535) {
      showMessage(context, 'The port must be a number from 1024 to 65535.');
      return;
    }
    state.settings.mcpPort = port;
    if (state.mcpRunning) await state.startMcp();
  }

  Future<void> _renewToken() async {
    final sure = await confirm(
      context,
      title: 'Create a new token?',
      text: 'Clients with the old one lose access and must be added again.',
      action: 'Create',
    );
    if (sure && mounted) await AppScope.read(context).renewMcpToken();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Heading('Claude Code (MCP)', top: 34),
        _SwitchLine(
          name: 'MCP server',
          text: state.mcpRunning
              ? 'On, 127.0.0.1:${state.settings.mcpPort}'
              : 'Off',
          value: state.mcpRunning,
          onChanged: (on) {
            state.settings.mcpEnabled = on;
            on ? state.startMcp() : state.stopMcp();
          },
        ),
        const _Explanation(
          'Lets Claude Code on this computer use the same tools. Whoever has '
          'the token can run commands on the connected PC.',
        ),
        if (state.mcpProblem case final problem?)
          Inset(top: 12, child: Note(problem)),
        if (state.mcpRunning) ...[
          Inset(
            top: 18,
            child: Text(
              'Run this once in a terminal:',
              style: context.text.bodyMedium,
            ),
          ),
          Inset(
            top: 8,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: context.palette.fill,
                borderRadius: BorderRadius.circular(14),
                border: context.palette.outline,
              ),
              child: SelectableText(
                state.mcpCommand(showToken: _showToken),
                style: monospace.copyWith(
                  fontSize: 13,
                  color: context.palette.ink,
                ),
              ),
            ),
          ),
        ],
        Inset(
          top: 12,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (state.mcpRunning) ...[
                Pill(
                  icon: Lucide.copy,
                  label: 'Copy command',
                  isMain: true,
                  onPressed: () {
                    Clipboard.setData(
                      ClipboardData(text: state.mcpCommand(showToken: true)),
                    );
                    showMessage(context, 'Copied, with the token.');
                  },
                ),
                Pill(
                  label: _showToken ? 'Hide token' : 'Show token',
                  onPressed: () => setState(() => _showToken = !_showToken),
                ),
              ],
              Pill(label: 'Change port', onPressed: _changePort),
              if (state.settings.mcpToken != null)
                Pill(label: 'New token', onPressed: _renewToken),
            ],
          ),
        ),
      ],
    );
  }
}
