import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'frame.dart';
import 'icons.dart';
import 'model_picker.dart';
import 'navigation.dart';
import 'provider_setup.dart';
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
          const _AssistantSettings(),
          const _ChatSettings(),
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

class _AssistantSettings extends StatelessWidget {
  const _AssistantSettings();

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    final connected = settings.connected.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Heading('Assistant', top: 0),
        if (connected.isNotEmpty)
          _Setting(
            name: 'Model',
            control: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: const ModelButton(),
            ),
          ),
        for (final provider in connected)
          LineButton(
            title: provider.title,
            subtitle: describeConnection(settings, provider),
            onTap: () => showProvider(context, provider),
          ),
        LineButton(
          icon: Lucide.plus,
          title: 'Add a provider',
          subtitle: connected.isEmpty
              ? 'Claude, ChatGPT, Gemini, your own server and more'
              : null,
          trailing: null,
          onTap: () => addProvider(context),
        ),
        _Explanation(
          'Chats, and what the assistant reads on the PC, go to the provider '
          'of the chosen model. Keys and sign-ins are '
          '${settings.secretProblem != null
              ? 'kept until the app closes.'
              : context.isPhone
              ? 'encrypted by the Android Keystore.'
              : 'stored in the system keyring.'}',
        ),
      ],
    );
  }
}

class _ChatSettings extends StatelessWidget {
  const _ChatSettings();

  Future<void> _deleteAll(BuildContext context) async {
    final sure = await confirm(
      context,
      title: 'Delete all chats?',
      text: 'They are deleted from this ${context.host} and cannot come back.',
      action: 'Delete',
      isDestructive: true,
    );
    if (sure && context.mounted) AppScope.read(context).deleteAllChats();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state.chats,
      builder: (context, _) {
        final count = state.chats.chats.length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Heading('Chats', top: 34),
            _SwitchLine(
              name: 'Keep chats on this ${context.host}',
              value: state.settings.keepsChats,
              onChanged: (on) => state.settings.keepsChats = on,
            ),
            if (count > 0)
              LineButton(
                icon: Lucide.trash2,
                title: 'Delete all chats',
                subtitle: count == 1 ? '1 chat' : '$count chats',
                trailing: null,
                onTap: () => _deleteAll(context),
              ),
            const _Explanation(
              'A chat holds what the assistant read on the PC, pictures of '
              'its screen included. The files are only for your user, but they '
              'are not encrypted.',
            ),
          ],
        );
      },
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
          name: 'Let the assistant see the screen and use the pointer',
          value: allowed,
          onChanged: (on) => guarded(context, state.setScreenAccess(on)),
        ),
        _Explanation(
          [
            "What is visible on the PC's screen is then sent to the provider",
            if (state.platform.offersMcpServer)
              ', also when Claude Code uses the MCP server',
            '. Pictures that are already in a chat stay in it.',
          ].join(),
        ),
        if (allowed &&
            state.conversation.items.isNotEmpty &&
            !state.conversation.hasTool('screenshot'))
          const Inset(
            top: 12,
            child: Note(
              'The assistant can use it from the next new chat on.',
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
