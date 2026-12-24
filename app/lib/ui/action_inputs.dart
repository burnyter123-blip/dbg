import 'package:flutter/material.dart';

import '../actions/action.dart';
import 'icons.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// The answers to some questions while the operator gives them.
class Answers extends ChangeNotifier {
  Answers(this.inputs, this._known) {
    for (final input in inputs) {
      _values[input.id] = input.initial ?? input.empty;
    }
  }

  final List<ActionInput> inputs;

  /// Variables from before.
  final Map<String, Object> _known;
  final _values = <String, Object>{};

  /// Where the questions are on the page.
  late final keys = {for (final input in inputs) input.id: GlobalKey()};
  bool showsProblems = false;

  Map<String, Object> get _all => {..._known, ..._values};

  Object of(ActionInput input) => _values[input.id]!;

  void set(ActionInput input, Object value) {
    _values[input.id] = value;
    notifyListeners();
  }

  bool shows(ActionInput input) => input.condition?.isMetBy(_all) ?? true;

  List<InputOption> optionsOf(ActionInput input) => input.optionsIn(_all);

  /// The answers, or null when one is missing. Then it shows which.
  Map<String, Object>? finish() {
    final missing = inputs
        .where(
          (input) =>
              shows(input) && input.problemWith(_values[input.id]) != null,
        )
        .firstOrNull;
    if (missing != null) {
      showsProblems = true;
      notifyListeners();
      final place = keys[missing.id]!.currentContext!;
      Scrollable.ensureVisible(
        place,
        alignment: 0.3,
        duration: place.motion(Motion.medium),
        curve: Motion.curve,
      );
      return null;
    }
    return {
      for (final input in inputs)
        input.id: shows(input) ? _values[input.id]! : input.empty,
    };
  }
}

class ActionInputs extends StatelessWidget {
  const ActionInputs({super.key, required this.answers});

  final Answers answers;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: answers,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final input in answers.inputs)
          if (answers.shows(input))
            KeyedSubtree(
              key: answers.keys[input.id],
              child: _Input(input: input, answers: answers),
            ),
      ],
    ),
  );
}

class _Input extends StatelessWidget {
  const _Input({required this.input, required this.answers});

  final ActionInput input;
  final Answers answers;

  /// With what is ticked now: two quick taps can come before the next frame.
  List<String> _toggled(String value) {
    final ticked = answers.of(input) as List<String>;
    return [
      for (final option in answers.optionsOf(input))
        if (ticked.contains(option.value) != (option.value == value))
          option.value,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final value = answers.of(input);
    final problem = answers.showsProblems ? input.problemWith(value) : null;
    void set(Object value) {
      context.tick();
      answers.set(input, value);
    }

    if (input.type == InputType.checkbox) {
      final isOn = value as bool;
      return Semantics(
        checked: isOn,
        child: LineButton(
          leading: TickMark(isOn: isOn),
          title: input.label,
          subtitle: input.hint,
          wraps: true,
          trailing: null,
          onTap: () => set(!(answers.of(input) as bool)),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Heading(input.label, top: 20),
        ...switch (input.type) {
          InputType.select => [
            for (final option in answers.optionsOf(input))
              Semantics(
                inMutuallyExclusiveGroup: true,
                checked: option.value == value,
                child: LineButton(
                  leading: _RadioMark(isOn: option.value == value),
                  title: option.label,
                  wraps: true,
                  trailing: null,
                  onTap: () => set(option.value),
                ),
              ),
          ],
          InputType.multiselect => [
            for (final option in answers.optionsOf(input))
              Semantics(
                checked: (value as List<String>).contains(option.value),
                child: LineButton(
                  leading: TickMark(isOn: value.contains(option.value)),
                  title: option.label,
                  wraps: true,
                  trailing: null,
                  onTap: () => set(_toggled(option.value)),
                ),
              ),
          ],
          _ => [
            Inset(
              child: _Field(
                input: input,
                initial: value as String,
                onChanged: (text) => answers.set(input, text),
              ),
            ),
          ],
        },
        if ((problem ?? input.hint) case final text?)
          Inset(
            top: 6,
            child: Semantics(
              liveRegion: problem != null,
              child: Text(
                text,
                style: context.text.bodySmall!.copyWith(
                  color: problem == null ? null : context.palette.bad,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Field extends StatefulWidget {
  const _Field({
    required this.input,
    required this.initial,
    required this.onChanged,
  });

  final ActionInput input;
  final String initial;
  final ValueChanged<String> onChanged;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.input.label,
    child: TextField(
      controller: _text,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: widget.input.type == InputType.number
          ? TextInputType.number
          : null,
      // Above the button at the bottom of the page.
      scrollPadding: const EdgeInsets.all(96),
      style: context.text.bodyLarge,
      onChanged: widget.onChanged,
    ),
  );
}

/// The box of something that can be ticked.
class TickMark extends StatelessWidget {
  const TickMark({super.key, required this.isOn});

  final bool isOn;

  @override
  Widget build(BuildContext context) => _Mark(
    isOn: isOn,
    radius: BorderRadius.circular(6),
    child: Icon(
      Lucide.check,
      size: context.isTouch ? 15 : 12,
      color: context.palette.onMain,
    ),
  );
}

class _RadioMark extends StatelessWidget {
  const _RadioMark({required this.isOn});

  final bool isOn;

  @override
  Widget build(BuildContext context) => _Mark(
    isOn: isOn,
    radius: BorderRadius.circular(20),
    child: FractionallySizedBox(
      widthFactor: 0.42,
      heightFactor: 0.42,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.palette.onMain,
          shape: BoxShape.circle,
        ),
      ),
    ),
  );
}

class _Mark extends StatelessWidget {
  const _Mark({required this.isOn, required this.radius, required this.child});

  final bool isOn;
  final BorderRadius radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AnimatedContainer(
      duration: context.motion(Motion.fast),
      width: context.isTouch ? 22 : 17,
      height: context.isTouch ? 22 : 17,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isOn ? palette.main : Colors.transparent,
        borderRadius: radius,
        border: Border.all(
          color: isOn ? palette.main : palette.faint,
          width: 1.5,
        ),
      ),
      child: isOn ? child : null,
    );
  }
}
