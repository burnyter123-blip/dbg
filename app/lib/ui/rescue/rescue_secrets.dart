import 'package:flutter/material.dart';

import '../../core/backend.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';

class SecretField extends StatelessWidget {
  const SecretField(
    this.controller,
    this.hint, {
    super.key,
    this.isFirst = false,
    this.isLast = false,
    this.isHidden = true,
    this.isEnabled = true,
    this.keyboard,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final bool isFirst;
  final bool isLast;
  final bool isHidden;
  final bool isEnabled;
  final TextInputType? keyboard;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextField(
      controller: controller,
      enabled: isEnabled,
      autofocus: isFirst,
      obscureText: isHidden,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      autofillHints: null,
      keyboardType: keyboard,
      textInputAction: isLast ? TextInputAction.done : TextInputAction.next,
      style: context.text.bodyLarge,
      decoration: InputDecoration(hintText: hint),
      onSubmitted: onSubmitted,
    ),
  );
}

class SecretDialog extends StatefulWidget {
  const SecretDialog({
    super.key,
    required this.title,
    required this.text,
    required this.fields,
    required this.hint,
    required this.action,
    required this.problemOf,
    required this.onAction,
  });

  final String title;
  final String text;
  final List<(String, String)> fields;
  final String hint;
  final String action;
  final String? Function(List<String> texts) problemOf;
  final Future<Object?> Function(List<String> texts) onAction;

  @override
  State<SecretDialog> createState() => _SecretDialogState();
}

class _SecretDialogState extends State<SecretDialog> {
  late final _texts = [
    for (final (_, initial) in widget.fields)
      TextEditingController(text: initial),
  ];
  var _isBusy = false;
  String? _problem;

  late final _platform = AppScope.read(context).platform;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _platform.setSecret(true).ignore();
  }

  @override
  void dispose() {
    _platform.setSecret(false).ignore();
    for (final text in _texts) {
      text.dispose();
    }
    super.dispose();
  }

  Future<void> _act() async {
    if (_isBusy) return;
    final texts = [for (final text in _texts) text.text];
    if (widget.problemOf(texts) case final problem?) {
      return setState(() => _problem = problem);
    }
    _texts.last.clear();
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final result = await widget.onAction(texts);
      if (mounted) Navigator.pop(context, result);
    } on BackendException catch (exception) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = exception.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: widget.title,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.text,
          style: context.text.bodyLarge!.copyWith(color: context.palette.mute),
        ),
        for (final (index, (name, initial)) in widget.fields.indexed)
          SecretField(
            _texts[index],
            name,
            isFirst: index == 0,
            isLast: index == _texts.length - 1,
            isHidden: index == _texts.length - 1,
            isEnabled: !_isBusy,
            keyboard: initial.isEmpty ? null : TextInputType.url,
            onSubmitted: index == _texts.length - 1 ? (_) => _act() : null,
          ),
        const SizedBox(height: 14),
        if (_problem case final problem?)
          SecretProblem(problem)
        else
          Text(widget.hint, style: context.text.bodySmall),
      ],
    ),
    actions: [
      OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const FitText('Cancel'),
      ),
      FilledButton(
        onPressed: _isBusy ? null : _act,
        child: _isBusy ? const Busy() : FitText(widget.action),
      ),
    ],
  );
}

class SecretProblem extends StatelessWidget {
  const SecretProblem(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.text.bodyMedium!.copyWith(color: context.palette.bad),
  );
}
