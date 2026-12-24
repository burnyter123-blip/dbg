import 'package:flutter/material.dart';

import '../actions/action.dart';
import '../actions/library.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

const _example = r'''
name: Say hello
description: Shows how an action works. Change it as you like.
inputs:
  - id: person
    label: Who is at the PC?
steps:
  - name: Say hello
    run: echo "Hello $person"
  - pause: Continue when you have seen it.
''';

/// The text of an action, for the operator to change.
class ActionEditor extends StatefulWidget {
  const ActionEditor({super.key});

  @override
  State<ActionEditor> createState() => _ActionEditorState();
}

class _ActionEditorState extends State<ActionEditor> {
  final _text = TextEditingController();
  (String?,)? _shown;
  String? _problem;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final id = state.editedAction;
    if (_shown == (id,)) return;
    _shown = (id,);
    _problem = null;
    _text.text = id == null ? _example : state.actions.sourceOf(id);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final state = AppScope.read(context);
    try {
      final action = state.actions.save(
        ActionLibrary.convert(_text.text, fileName: 'New action'),
        id: state.editedAction,
      );
      context.tick();
      // The next new one begins with the example again.
      _shown = null;
      state
        ..editAction(action.id)
        ..showAction(action);
      context.pages
        ..jump(AppPage.actions)
        ..open(AppPage.action);
    } on ActionFormatException catch (problem) {
      setState(() => _problem = problem.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Inset(
      top: context.isWide ? 14 : 0,
      child: TextField(
        controller: _text,
        maxLines: null,
        minLines: 12,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.multiline,
        scrollPadding: const EdgeInsets.all(96),
        style: monospace.copyWith(
          fontSize: 13.5,
          height: 1.5,
          color: context.palette.ink,
        ),
      ),
    );
    return PageFrame(
      page: AppPage.editor,
      bar: [
        IconButton(
          tooltip: 'Back',
          icon: const Icon(Lucide.arrowLeft),
          onPressed: context.pages.back,
        ),
        Expanded(
          child: Text(AppPage.editor.title, style: context.text.titleMedium),
        ),
        Pill(label: 'Save', isMain: true, onPressed: _save),
      ],
      bottom: context.isWide
          ? null
          : Inset(
              child: FilledButton(
                onPressed: _save,
                child: const FitText('Save'),
              ),
            ),
      child: PageScroll(
        maxWidth: 860,
        children: [
          if (_problem case final problem?)
            Inset(bottom: 12, child: Note(problem)),
          text,
          Inset(
            top: 10,
            child: Text(
              'DuckyScript can be pasted too. It becomes an action when you '
              'save it.',
              style: context.text.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
