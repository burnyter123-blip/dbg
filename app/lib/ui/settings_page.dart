import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../assistant/claude_api.dart';
import 'common.dart';
import 'edges.dart';
import 'theme.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state.settings,
      builder: (context, _) => PageFrame(
        child: Builder(
          builder: (context) => SingleChildScrollView(
            padding: context.edges(vertical: Space.s),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Transform.translate(
                      offset: const Offset(-Space.l, 0),
                      child: const PageTitle('Settings'),
                    ),
                    if (state.settings.secretProblem case final problem?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.xl),
                        child: Note(problem),
                      ),
                    const _AssistantSettings(),
                    const _ScreenAccess(),
                    if (state.platform.offersMcpServer) const _McpSettings(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A switch that can be tapped anywhere on its line.
class _SwitchLine extends StatelessWidget {
  const _SwitchLine({
    required this.text,
    required this.value,
    required this.onChanged,
  });

  final String text;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: InkWell(
      borderRadius: const BorderRadius.all(Corner.key),
      onTap: () => _change(context, !value),
      child: Row(
        children: [
          Expanded(child: Text(text, style: context.text.titleSmall)),
          const SizedBox(width: Space.m),
          Switch(value: value, onChanged: (on) => _change(context, on)),
        ],
      ),
    ),
  );

  void _change(BuildContext context, bool on) {
    context.tick();
    onChanged(on);
  }
}

class _AssistantSettings extends StatefulWidget {
  const _AssistantSettings();

  @override
  State<_AssistantSettings> createState() => _AssistantSettingsState();
}

class _AssistantSettingsState extends State<_AssistantSettings> {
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

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    return Section(
      title: 'Assistant',
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Claude API key', style: context.text.titleSmall),
            if (settings.apiKey == null) ...[
              const SizedBox(height: Space.s),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _key,
                      scrollPadding: context.fieldPadding,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(hintText: 'sk-ant-…'),
                      onSubmitted: (_) => _save(),
                    ),
                  ),
                  const SizedBox(width: Space.s),
                  FilledButton(onPressed: _save, child: const Text('Save')),
                ],
              ),
            ] else
              Wrap(
                spacing: Space.s,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    settings.secretProblem != null
                        ? 'Set until the app closes'
                        : context.isPhone
                        ? 'Stored, encrypted by the Android Keystore'
                        : 'Stored in the system keyring',
                    style: context.text.bodySmall,
                  ),
                  TextButton(
                    onPressed: () => settings.setApiKey(null),
                    child: const Text('Remove'),
                  ),
                ],
              ),
            const Divider(height: Space.xl),
            Text('Model', style: context.text.titleSmall),
            const SizedBox(height: Space.s),
            Choice(
              tooltip: 'Model',
              isExpanded: true,
              value: settings.model,
              options: {for (final model in claudeModels) model: model.name},
              onChanged: (model) => settings.model = model,
            ),
            const SizedBox(height: Space.m),
            Text(
              'The key is used for requests to api.anthropic.com only. Chats '
              'and the command output in them go there too. Claude Opus 5.6 and '
              'Fable 5.2 need an API organization with 30-day data retention.',
              style: context.text.bodySmall,
            ),
          ],
        ),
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
    final hasMcp = state.platform.offersMcpServer;
    return Section(
      title: 'Screen of the client',
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _SwitchLine(
              text: 'Let Claude see the screen and use the pointer',
              value: allowed,
              onChanged: (on) => guarded(context, state.setScreenAccess(on)),
            ),
            const SizedBox(height: Space.s),
            Text(
              [
                'What is visible on the client\'s screen is then sent to the '
                    'Claude API',
                if (hasMcp) ', also when Claude Code uses the MCP server',
                '. Pictures that are already in a chat stay in it until you '
                    'start a new one.',
              ].join(),
              style: context.text.bodySmall,
            ),
            if (allowed &&
                state.conversation.items.isNotEmpty &&
                !state.conversation.hasTool('screenshot'))
              const Padding(
                padding: EdgeInsets.only(top: Space.m),
                child: Note(
                  'The assistant can use it from the next new chat on.',
                  tone: Tone.note,
                ),
              ),
          ],
        ),
      ),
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
      text:
          'Create a new token? Clients with the old one lose access and must '
          'be added again.',
      action: 'Create',
    );
    if (sure && mounted) await AppScope.read(context).renewMcpToken();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Section(
      title: 'Claude Code (MCP)',
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _SwitchLine(
              text: state.mcpRunning
                  ? 'Server on, 127.0.0.1:${state.settings.mcpPort}'
                  : 'Server off',
              value: state.mcpRunning,
              onChanged: (on) {
                state.settings.mcpEnabled = on;
                on ? state.startMcp() : state.stopMcp();
              },
            ),
            const SizedBox(height: Space.s),
            Text(
              'Lets Claude Code on this computer use the same tools. Whoever '
              'has the token can run commands on the connected client.',
              style: context.text.bodySmall,
            ),
            if (state.mcpProblem case final problem?)
              Padding(
                padding: const EdgeInsets.only(top: Space.m),
                child: Note(problem),
              ),
            const SizedBox(height: Space.m),
            Wrap(
              spacing: Space.s,
              runSpacing: Space.s,
              children: [
                OutlinedButton(
                  onPressed: _changePort,
                  child: const Text('Change port'),
                ),
                if (state.settings.mcpToken != null)
                  OutlinedButton(
                    onPressed: _renewToken,
                    child: const Text('New token'),
                  ),
              ],
            ),
            if (state.mcpRunning) ...[
              const Divider(height: Space.xxl),
              Text(
                'Run this once in a terminal:',
                style: context.text.titleSmall,
              ),
              const SizedBox(height: Space.s),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(Space.m),
                decoration: BoxDecoration(
                  color: context.colors.surfaceContainerHigh,
                  borderRadius: const BorderRadius.all(Corner.key),
                ),
                child: SelectableText(
                  state.mcpCommand(showToken: _showToken),
                  style: monospace.copyWith(color: context.colors.onSurface),
                ),
              ),
              const SizedBox(height: Space.m),
              Wrap(
                spacing: Space.s,
                children: [
                  FilledButton(
                    onPressed: () {
                      Clipboard.setData(
                        ClipboardData(text: state.mcpCommand(showToken: true)),
                      );
                      showMessage(context, 'Copied, with the token.');
                    },
                    child: const Text('Copy command'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _showToken = !_showToken),
                    child: Text(_showToken ? 'Hide token' : 'Show token'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
