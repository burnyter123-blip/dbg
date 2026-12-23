import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/backend.dart';
import 'theme.dart';

/// Gives the pages access to the state and rebuilds them when it changes.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// For callbacks: does not subscribe.
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

extension Host on BuildContext {
  bool get isPhone => AppScope.read(this).platform.isPhone;

  /// What this app runs on.
  String get host => isPhone ? 'phone' : 'computer';
}

void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        width: context.isWide ? 480 : null,
        duration: const Duration(seconds: 3),
      ),
    );
}

/// Run [action] and show its error, if it has one.
Future<T?> guarded<T>(BuildContext context, Future<T> action) async {
  try {
    return await action;
  } on BackendException catch (problem) {
    if (context.mounted) showMessage(context, problem.message);
    return null;
  }
}

/// A dot and a word.
class StateLabel extends StatelessWidget {
  const StateLabel(this.text, this.color, {super.key});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Flexible(child: Text(text, overflow: TextOverflow.ellipsis)),
    ],
  );
}

/// A titled group of settings or facts.
class Section extends StatelessWidget {
  const Section({
    super.key,
    required this.title,
    required this.child,
    this.action,
  });

  final String title;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 32),
          child: Row(
            children: [
              Expanded(child: Text(title, style: context.text.titleMedium)),
              ?action,
            ],
          ),
        ),
        const Divider(),
        const SizedBox(height: 8),
        child,
      ],
    ),
  );
}

/// A name and a value on one line.
class Fact extends StatelessWidget {
  const Fact(this.name, this.value, {super.key});

  final String name;
  final Widget value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 118,
          child: Text(
            name,
            style: context.text.bodyMedium!.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: Align(alignment: Alignment.centerLeft, child: value),
        ),
      ],
    ),
  );
}

/// Shown on pages that have nothing to work with.
class Missing extends StatelessWidget {
  const Missing(this.text, {super.key, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text),
            if (action case final action?) ...[
              const SizedBox(height: 14),
              action,
            ],
          ],
        ),
      ),
    ),
  );
}

/// What a page shows while no agent is connected.
class NoAgent extends StatelessWidget {
  const NoAgent({super.key, required this.openDevicePage, this.note});

  final VoidCallback openDevicePage;

  /// What the operator can do on a connected device without the agent.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.agentIsConnecting) {
      return const Missing(
        'Connecting to the agent. This can take a few seconds.',
      );
    }
    final connected = state.phase == LinkPhase.connected;
    return Missing(
      connected
          ? 'The rdbg agent is not running on the client. Start it with a '
                'payload on the Device page.${note == null ? '' : ' $note'}'
          : 'No device is connected.',
      action: OutlinedButton(
        onPressed: openDevicePage,
        child: const Text('Open the Device page'),
      ),
    );
  }
}

Future<bool> confirm(
  BuildContext context, {
  required String text,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(text),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Ask for a line of text. Null when cancelled.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
  String? note,
  TextInputType? keyboard,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextDialog(title, action, initial, note, keyboard),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog(
    this.title,
    this.action,
    this.initial,
    this.note,
    this.keyboard,
  );

  final String title;
  final String action;
  final String initial;
  final String? note;
  final TextInputType? keyboard;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    if (_text.text.trim().isNotEmpty) Navigator.pop(context, _text.text.trim());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title, style: context.text.titleMedium),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.note case final note?) ...[
            Text(note),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _text,
            autofocus: true,
            keyboardType: widget.keyboard,
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.action)),
    ],
  );
}

String formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  var value = bytes / 1024;
  for (final unit in ['KB', 'MB', 'GB']) {
    if (value < 1024) return '${value.toStringAsFixed(1)} $unit';
    value /= 1024;
  }
  return '${value.toStringAsFixed(1)} TB';
}

String _two(int number) => number.toString().padLeft(2, '0');

String formatTime(DateTime time) =>
    '${_two(time.hour)}:${_two(time.minute)}:${_two(time.second)}';

String formatDate(DateTime time) =>
    '${time.year}-${_two(time.month)}-${_two(time.day)} '
    '${_two(time.hour)}:${_two(time.minute)}';
