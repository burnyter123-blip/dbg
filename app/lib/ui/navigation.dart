import 'package:flutter/material.dart';

import '../app_state.dart';
import 'icons.dart';

enum AppPage {
  first('Overview', Lucide.house),
  screen('Screen', Lucide.monitor),
  terminal('Terminal', Lucide.squareTerminal),
  files('Files', Lucide.folder),
  actions('Actions', Lucide.listChecks),

  action('Action', Lucide.listChecks),

  editor('Edit the action', Lucide.pencil),

  sources('Sources of actions', Lucide.folderSync),
  input('Keyboard and mouse', Lucide.keyboard),
  network('Network', Lucide.wifi),
  media('Start from an image', Lucide.disc),
  assistant('Assistant', Lucide.messageCircle),

  chats('Chats', Lucide.messageCircle),
  activity('Activity', Lucide.history),

  device('Dongle', Lucide.plug),

  usb('Firmware over USB', Lucide.usb),

  start('Start the agent', Lucide.plug),

  systems('System of the PC', Lucide.monitor),

  console('Bare Linux', Lucide.squareTerminal),

  rescueCheck('Rescue', Lucide.lifeBuoy),
  rescueFiles('Rescue files', Lucide.folder),
  rescueRecover('Recover files', Lucide.fileSearch),
  rescueClone('Clone disk', Lucide.copy),
  rescueRepair('Repair Linux', Lucide.lifeBuoy),
  rescuePassword('Reset password', Lucide.lock),
  rescueStress('Stress test', Lucide.flame),
  rescueErase('Erase disk', Lucide.eraser),
  settings('Settings', Lucide.settings);

  const AppPage(this.title, this.icon);

  final String title;
  final IconData icon;

  static const tools = [
    actions,
    screen,
    terminal,
    files,
    input,
    network,
    media,
  ];

  static const inner = {
    action,
    editor,
    sources,
    start,
    systems,
    console,
    chats,
    ...rescue,
  };

  static const rescue = {
    rescueCheck,
    rescueFiles,
    rescueRecover,
    rescueClone,
    rescueRepair,
    rescuePassword,
    rescueStress,
    rescueErase,
  };

  bool isUsefulIn(AppState state) => switch (this) {
    screen => state.agent != null && !state.rescue.isReady,
    terminal || files => state.agent != null,
    input || actions || media => state.phase == LinkPhase.connected,
    network => state.status?.network != null,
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

abstract interface class PageControl {
  void open(AppPage page);

  void jump(AppPage page);
  void back();

  void setInner(AppPage page, VoidCallback? goBack);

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

  final AppPage page;

  final bool isAssistantOpen;

  final bool isFullScreen;

  static Pages of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Pages>()!;

  static PageControl read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<Pages>()!.control;

  @override
  bool updateShouldNotify(Pages old) =>
      old.page != page ||
      old.isAssistantOpen != isAssistantOpen ||
      old.isFullScreen != isFullScreen;
}

class InnerBack extends StatefulWidget {
  const InnerBack({
    super.key,
    required this.page,
    required this.onBack,
    required this.child,
  });

  final AppPage page;

  final VoidCallback? onBack;
  final Widget child;

  @override
  State<InnerBack> createState() => _InnerBackState();
}

class _InnerBackState extends State<InnerBack> {
  PageControl? _control;

  @override
  void initState() {
    super.initState();
    _control = context.getInheritedWidgetOfExactType<Pages>()?.control;
    _control?.setInner(widget.page, widget.onBack);
  }

  @override
  void didUpdateWidget(InnerBack old) {
    super.didUpdateWidget(old);
    _control?.setInner(widget.page, widget.onBack);
  }

  @override
  void dispose() {
    _control?.setInner(widget.page, null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

extension PageLookup on BuildContext {
  PageControl get pages => Pages.read(this);
}
