import 'package:flutter/material.dart';

import '../app_state.dart';
import '../assistant/chat_store.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// Earlier chats on phones. Computers show the list in the panel of the
/// assistant.
class ChatsPage extends StatelessWidget {
  const ChatsPage({super.key});

  @override
  Widget build(BuildContext context) => PageFrame(
    page: AppPage.chats,
    action: RoundButton(
      icon: Lucide.squarePen,
      tooltip: 'New chat',
      onPressed: () async {
        if (await startNewChat(context) && context.mounted) {
          context.pages.openAssistant();
        }
      },
    ),
    child: ChatList(onOpened: context.pages.openAssistant),
  );
}

/// The assistant can only work in one chat. Whether it may be left.
Future<bool> _mayLeaveChat(BuildContext context) async =>
    !AppScope.read(context).conversation.isRunning ||
    await confirm(
      context,
      title: 'Stop the assistant?',
      text: 'It is still working in the current chat, and stops if you leave.',
      action: 'Stop and leave',
    );

Future<bool> startNewChat(BuildContext context) async {
  if (!await _mayLeaveChat(context) || !context.mounted) return false;
  AppScope.read(context).newConversation();
  return true;
}

Future<bool> openChat(BuildContext context, String id) async {
  final state = AppScope.read(context);
  if (id == state.conversation.id) return true;
  if (!await _mayLeaveChat(context) || !context.mounted) return false;
  await guarded(context, state.openChat(id));
  return state.conversation.id == id;
}

/// All chats by age, with a search.
class ChatList extends StatefulWidget {
  const ChatList({super.key, required this.onOpened});

  final VoidCallback onOpened;

  @override
  State<ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<ChatList> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static String _groupOf(DateTime time) {
    final now = DateTime.now();
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(time.year, time.month, time.day)).inHours;
    return switch ((days / 24).round()) {
      <= 0 => 'Today',
      1 => 'Yesterday',
      < 7 => 'Last 7 days',
      < 30 => 'Last 30 days',
      _ => 'Older',
    };
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([state.chats, _search]),
      builder: (context, _) => _build(context, state),
    );
  }

  Widget _build(BuildContext context, AppState state) {
    final all = state.chats.chats;
    if (all.isEmpty) {
      return Missing(
        title: 'No chats yet',
        text: state.settings.keepsChats
            ? 'Your chats with the assistant are kept here, so that you can go '
                  'on with them later.'
            : 'Chats are not kept. You can change that in the settings.',
      );
    }
    final chats = all.where((chat) => chat.matches(_search.text)).toList();
    final rows = <Object>[];
    String? last;
    for (final chat in chats) {
      final group = _groupOf(chat.updated);
      if (group != last) rows.add(last = group);
      rows.add(chat);
    }
    return ListView.builder(
      padding: context.edges(vertical: context.isWide ? 12 : 8),
      itemCount: rows.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) return _buildSearch(context, state, chats.isEmpty);
        return switch (rows[index - 1]) {
          final String group => Heading(group, top: index == 1 ? 14 : 22),
          final Object row => _ChatLine(
            key: ValueKey((row as ChatSummary).id),
            chat: row,
            onOpened: widget.onOpened,
          ),
        };
      },
    );
  }

  Widget _buildSearch(BuildContext context, AppState state, bool isEmpty) =>
      Inset(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SearchField(controller: _search, hint: 'Search chats'),
            if (state.chats.problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Note(problem),
              ),
            if (isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Text(
                  'No chat with these words.',
                  style: context.text.bodyMedium!.copyWith(
                    color: context.palette.mute,
                  ),
                ),
              ),
          ],
        ),
      );
}

class _ChatLine extends StatelessWidget {
  const _ChatLine({super.key, required this.chat, required this.onOpened});

  final ChatSummary chat;
  final VoidCallback onOpened;

  Future<void> _rename(BuildContext context) async {
    final title = await askText(
      context,
      title: 'Rename the chat',
      action: 'Rename',
      initial: chat.title,
    );
    if (title == null || !context.mounted) return;
    AppScope.read(context).renameChat(chat.id, title);
  }

  Future<void> _delete(BuildContext context) async {
    final sure = await confirm(
      context,
      title: 'Delete this chat?',
      text: '“${chat.title}” is deleted from this ${context.host}.',
      action: 'Delete',
      isDestructive: true,
    );
    if (sure && context.mounted) AppScope.read(context).deleteChat(chat.id);
  }

  Future<void> _showMenu(BuildContext context) => showMenuOf(
    context,
    title: chat.title,
    entries: [
      MenuEntry('Rename', () => _rename(context), icon: Lucide.pencil),
      MenuEntry(
        'Delete',
        () => _delete(context),
        icon: Lucide.trash2,
        isDestructive: true,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final isOpen = AppScope.of(context).conversation.id == chat.id;
    return LineButton(
      title: chat.title,
      subtitle: [
        if (isOpen) 'Open now',
        ?chat.client,
        formatWhen(chat.updated),
      ].join(', '),
      isSelected: isOpen,
      end: Builder(
        builder: (context) => IconButton(
          tooltip: 'Rename or delete',
          icon: const Icon(Lucide.ellipsis),
          onPressed: () => _showMenu(context),
        ),
      ),
      onLongPress: () => _showMenu(context),
      onTap: () async {
        context.tick();
        if (await openChat(context, chat.id)) onOpened();
      },
    );
  }
}
