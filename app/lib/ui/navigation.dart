import 'package:flutter/material.dart';

import '../app_state.dart';
import 'icons.dart';

enum AppPage {
  /// What comes first: a device to connect, the agent to start, or the PC.
  first('Overview', Lucide.house),
  screen('Screen', Lucide.monitor),
  terminal('Terminal', Lucide.squareTerminal),
  files('Files', Lucide.folder),
  actions('Actions', Lucide.listChecks),

  /// One action: its questions, and then its steps. Bears its name.
  action('Action', Lucide.listChecks),

  /// The text of an action.
  editor('Edit the action', Lucide.pencil),
  input('Keyboard and mouse', Lucide.keyboard),
  assistant('Assistant', Lucide.messageCircle),

  /// Earlier chats. On computers they are in the panel of the assistant.
  chats('Chats', Lucide.messageCircle),
  activity('Activity', Lucide.history),

  /// The dongle and the connection. Bears the name of the dongle.
  device('Dongle', Lucide.plug),

  /// Starts the agent although one is connected.
  start('Start the agent', Lucide.plug),

  /// Which system the PC runs.
  systems('System of the PC', Lucide.monitor),

  /// Signs in on a PC without a desktop, to start the agent there.
  console('Bare Linux', Lucide.squareTerminal),

  /// One check of the rescue system. Bears its name.
  rescueCheck('Rescue', Lucide.lifeBuoy),
  rescueFiles('Rescue files', Lucide.folder),
  rescueClone('Clone disk', Lucide.copy),
  rescueRepair('Repair Linux', Lucide.lifeBuoy),
  rescuePassword('Reset password', Lucide.lock),
  settings('Settings', Lucide.settings);

  const AppPage(this.title, this.icon);

  final String title;
  final IconData icon;

  static const tools = [actions, screen, terminal, files, input];

  /// Only make sense on the way from another page.
  static const inner = {
    action,
    editor,
    start,
    systems,
    console,
    chats,
    ...rescue,
  };

  /// They come from the rescue system, which names them.
  static const rescue = {
    rescueCheck,
    rescueFiles,
    rescueClone,
    rescueRepair,
    rescuePassword,
  };

  /// Otherwise the page only says what is missing.
  bool isUsefulIn(AppState state) => switch (this) {
    // The rescue system has no desktop.
    screen => state.agent != null && !state.rescue.isReady,
    terminal || files => state.agent != null,
    input || actions => state.phase == LinkPhase.connected,
    _ => true,
  };

  String titleIn(AppState state) => switch (this) {
    first => switch (state) {
      AppState(agent: final agent?) => agent.name,
      AppState(phase: LinkPhase.connected) => 'Start the agent',
      _ => 'Connect a device',
    },
    action => state.openAction?.name ?? title,
    rescueCheck => state.rescue.open?.title ?? title,
    device when state.phase == LinkPhase.connected => state.device!.name,
    _ => title,
  };
}

/// Moves between the pages. Implemented by the shell around them.
abstract interface class PageControl {
  /// Opens [page] from the current one, to which back returns.
  void open(AppPage page);

  /// Opens [page] instead of the current one.
  void jump(AppPage page);
  void back();

  /// Opens the assistant with [text] in the message line, if it could not be sent.
  void openAssistant({String text = ''});
  void closeAssistant();
  void setFullScreen(bool on);
}

class Pages extends InheritedWidget {
  const Pages({
    super.key,
    required this.control,
    required this.page,
    required this.isAssistantOpen,
    required this.isFullScreen,
    required super.child,
  });

  final PageControl control;

  /// The one that is shown.
  final AppPage page;

  /// Whether the chat is open at the side.
  final bool isAssistantOpen;

  /// The picture of the PC has the window to itself.
  final bool isFullScreen;

  static Pages of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Pages>()!;

  /// For callbacks: does not subscribe.
  static PageControl read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<Pages>()!.control;

  @override
  bool updateShouldNotify(Pages old) =>
      old.page != page ||
      old.isAssistantOpen != isAssistantOpen ||
      old.isFullScreen != isFullScreen;
}

extension PageLookup on BuildContext {
  PageControl get pages => Pages.read(this);
}
