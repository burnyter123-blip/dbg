import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../assistant/claude_api.dart';
import 'common.dart';
import 'theme.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state.settings,
      builder: (context, _) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (state.settings.secretProblem case final problem?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Text(
                      problem,
                      style: TextStyle(color: context.states.bad),
                    ),
                  ),
                const _AssistantSettings(),
                const _ScreenAccess(),
                if (state.platform.offersMcpServer) const _McpSettings(),
              ],
            ),
          ),
        ),
      ),
    );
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (settings.apiKey == null)
            Fact(
              'Claude API key',
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _key,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(hintText: 'sk-ant-…'),
                      onSubmitted: (_) => _save(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: _save, child: const Text('Save')),
                ],
              ),
            )
          else
            Fact(
              'Claude API key',
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    settings.secretProblem != null
                        ? 'Set until the app closes'
                        : context.isPhone
                        ? 'Stored, encrypted by the Android Keystore'
                        : 'Stored in the system keyring',
                  ),
                  TextButton(
                    onPressed: () => settings.setApiKey(null),
                    child: const Text('Remove'),
                  ),
                ],
              ),
            ),
          Fact(
            'Model',
            DropdownButton<ClaudeModel>(
              value: settings.model,
              isDense: true,
              isExpanded: true,
              underline: const SizedBox.shrink(),
              style: context.text.bodyMedium,
              items: [
                for (final model in claudeModels)
                  DropdownMenuItem(value: model, child: Text(model.name)),
              ],
              onChanged: (model) => settings.model = model!,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'The key is used for requests to api.anthropic.com only. Chats and '
            'the command output in them go there too. Claude Opus 5.6 and '
            'Fable 5.2 need an API organization with 30-day data retention.',
            style: context.text.bodySmall,
          ),
        ],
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Switch(
                value: allowed,
                onChanged: (on) => guarded(context, state.setScreenAccess(on)),
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Let Claude see the screen and use the pointer'),
              ),
            ],
          ),
          const SizedBox(height: 6),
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
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'The assistant can use it from the next new chat on.',
                style: context.text.bodySmall,
              ),
            ),
        ],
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Lets Claude Code on this computer use the same tools. Whoever has '
            'the token can run commands on the connected client.',
          ),
          const SizedBox(height: 10),
          Fact(
            'Server',
            Row(
              children: [
                Switch(
                  value: state.mcpRunning,
                  onChanged: (on) {
                    state.settings.mcpEnabled = on;
                    on ? state.startMcp() : state.stopMcp();
                  },
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    state.mcpRunning
                        ? 'on, 127.0.0.1:${state.settings.mcpPort}'
                        : 'off',
                  ),
                ),
              ],
            ),
          ),
          if (state.mcpProblem case final problem?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(problem, style: TextStyle(color: context.states.bad)),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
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
            const SizedBox(height: 16),
            const Text('Run this once in a terminal:'),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              color: context.colors.surfaceContainer,
              child: SelectableText(
                state.mcpCommand(showToken: _showToken),
                style: monospace,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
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
    );
  }
}
