import 'package:flutter/material.dart';

import '../actions/action.dart';
import '../actions/action_draft.dart';
import '../actions/action_writer.dart';
import '../actions/library.dart';
import 'action_form.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

const _example = r'''
name: Say hello
description: Shows how an action works. Change it as you like.
icon: message-circle
category: Examples
inputs:
  - id: person
    label: Who is at the PC?
steps:
  - name: Say hello
    run: echo "Hello $person"
  - pause: Continue when you have seen it.
''';

enum _View { form, text }

class ActionEditor extends StatefulWidget {
  const ActionEditor({super.key});

  @override
  State<ActionEditor> createState() => _ActionEditorState();
}

class _ActionEditorState extends State<ActionEditor> {
  final _text = TextEditingController();
  final _problemKey = GlobalKey();
  (String?,)? _shown;
  var _view = _View.form;
  var _draft = ActionDraft();
  var _isDraftNewer = false;
  DraftProblem? _problem;
  String? _textProblem;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final id = state.editedAction;
    if (_shown == (id,)) return;
    _shown = (id,);
    _text.text = id == null ? _example : state.actions.sourceOf(id);
    _view = _View.form;
    _readText();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _readText() {
    final source = ActionLibrary.convert(_text.text, fileName: 'New action');
    try {
      _draft = ActionDraft.parse(source);
    } on ActionFormatException catch (problem) {
      _view = _View.text;
      _textProblem = problem.message;
      return;
    }
    if (source != _text.text) _text.text = source;
    _view = _View.form;
    _isDraftNewer = false;
    _problem = null;
    _textProblem = null;
  }

  void _writeText() {
    if (_isDraftNewer) _text.text = writeAction(_draft).text;
    _isDraftNewer = false;
    _textProblem = null;
  }

  void _show(_View view) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      if (view == _View.form) {
        _readText();
      } else {
        _writeText();
        _view = view;
      }
    });
  }

  void _changed() => setState(() {
    _isDraftNewer = true;
    _problem = findProblem(writeAction(_draft));
  });

  void _reveal() {
    final place = _problemKey.currentContext;
    if (place == null) return;
    Scrollable.ensureVisible(
      place,
      alignment: 0.2,
      duration: place.motion(Motion.medium),
      curve: Motion.curve,
    );
  }

  void _save() {
    final state = AppScope.read(context);
    if (_view == _View.form && _problem != null) return _reveal();
    try {
      if (_view == _View.form) _writeText();
      final action = state.actions.save(
        ActionLibrary.convert(_text.text, fileName: 'New action'),
        id: state.editedAction,
      );
      context.tick();
      _shown = null;
      state
        ..editAction(action.id)
        ..showAction(action);
      context.pages
        ..jump(AppPage.actions)
        ..open(AppPage.action);
    } on ActionFormatException catch (problem) {
      setState(() {
        _view = _View.text;
        _textProblem = problem.message;
      });
    }
  }

  List<String> _categories(BuildContext context) {
    final library = AppScope.of(context).actions;
    final byName = <String, String>{
      for (final action in library.all)
        if (action.category case final category? when category.isNotEmpty)
          category.toLowerCase(): category,
    };
    return byName.values.toList()..sort();
  }

  @override
  Widget build(BuildContext context) => PageFrame(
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
            child: FilledButton(onPressed: _save, child: const FitText('Save')),
          ),
    child: PageScroll(
      maxWidth: _view == _View.form ? 720 : 860,
      children: [
        Inset(
          top: context.isWide ? 0 : 4,
          bottom: 20,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Segments<_View>(
                options: const {_View.form: 'Form', _View.text: 'Text'},
                selected: _view,
                onSelected: _show,
              ),
            ),
          ),
        ),
        if (_view == _View.form)
          ActionForm(
            key: ObjectKey(_draft),
            draft: _draft,
            problem: _problem,
            problemKey: _problemKey,
            categories: _categories(context),
            onChanged: _changed,
          )
        else ...[
          if (_textProblem case final problem?)
            Inset(bottom: 12, child: Note(problem)),
          Inset(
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
          ),
          Inset(
            top: 10,
            child: Text(
              'DuckyScript can be pasted too. It becomes an action when you '
              'save it or open the form.',
              style: context.text.bodySmall,
            ),
          ),
        ],
        SizedBox(height: MediaQuery.viewInsetsOf(context).bottom),
      ],
    ),
  );
}
