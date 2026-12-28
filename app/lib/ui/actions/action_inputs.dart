import 'dart:async';

import 'package:flutter/material.dart';

import '../../actions/action.dart';
import '../../actions/runner.dart';
import '../../platform/platform_services.dart';
import '../format.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';

Future<void> scrollTo(BuildContext place, {double alignment = 0.3}) =>
    Scrollable.ensureVisible(
      place,
      alignment: alignment,
      duration: place.motion(Motion.medium),
      curve: Motion.curve,
    );

class Answers extends ChangeNotifier {
  Answers(this.inputs, this._known) {
    for (final input in inputs) {
      _values[input.id] =
          input.initial ?? (input.type == InputType.confirm ? '' : input.empty);
    }
  }

  final List<ActionInput> inputs;

  final Map<String, Object> _known;
  final _values = <String, Object>{};

  late final keys = {for (final input in inputs) input.id: GlobalKey()};
  bool showsProblems = false;
  bool _isHandedOver = false;

  Map<String, Object> get _all => {..._known, ..._values};

  Object of(ActionInput input) => _values[input.id]!;

  void set(ActionInput input, Object value) {
    final old = _values[input.id];
    if (old is PickedFile && old != value) unawaited(old.close());
    _values[input.id] = value;
    notifyListeners();
  }

  bool shows(ActionInput input) => input.condition?.isMetBy(_all) ?? true;

  List<InputOption> optionsOf(ActionInput input) => input.optionsIn(_all);

  List<Record> recordsOf(ActionInput input) => input.recordsIn(_all);

  bool hasNothingToOffer(ActionInput input) =>
      input.hasOptions && optionsOf(input).isEmpty;

  String? problemOf(ActionInput input) =>
      hasNothingToOffer(input) ? null : input.problemWith(_values[input.id]);

  Object _finished(ActionInput input) {
    final value = _values[input.id]!;
    if (!shows(input)) return input.empty;
    if (input.type == InputType.confirm) return value is bool && value;
    if (!input.hasOptions) return value;
    final offered = {for (final option in optionsOf(input)) option.value};
    return switch (value) {
      final List<String> chosen => [
        for (final item in chosen)
          if (offered.contains(item)) item,
      ],
      _ => offered.contains(value) ? value : '',
    };
  }

  Map<String, Object>? finish() {
    final missing = inputs
        .where((input) => shows(input) && problemOf(input) != null)
        .firstOrNull;
    if (missing != null) {
      showsProblems = true;
      notifyListeners();
      scrollTo(keys[missing.id]!.currentContext!);
      return null;
    }
    final answers = {for (final input in inputs) input.id: _finished(input)};
    for (final value in _values.values) {
      if (value is PickedFile && !answers.containsValue(value)) {
        unawaited(value.close());
      }
    }
    _isHandedOver = true;
    return answers;
  }

  @override
  void dispose() {
    if (!_isHandedOver) {
      for (final value in _values.values) {
        if (value is PickedFile) unawaited(value.close());
      }
    }
    super.dispose();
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

  List<String> _toggled(String value) {
    final ticked = answers.of(input) as List<String>;
    return [
      for (final option in answers.optionsOf(input))
        if (ticked.contains(option.value) != (option.value == value))
          option.value,
    ];
  }

  Future<void> _pick(BuildContext context) async {
    final file = await guarded(
      context,
      AppScope.read(context).platform.pickFile(),
    );
    if (file != null) answers.set(input, file);
  }

  @override
  Widget build(BuildContext context) {
    final value = answers.of(input);
    final problem = answers.showsProblems ? answers.problemOf(input) : null;
    void set(Object value) {
      context.tick();
      answers.set(input, value);
    }

    if (input.type == InputType.checkbox) {
      return TickLine(
        isOn: value as bool,
        title: input.label,
        subtitle: input.hint,
        wraps: true,
        onTap: () => set(!value),
      );
    }
    final options = input.hasOptions
        ? answers.optionsOf(input)
        : const <InputOption>[];
    final isSingle = input.type == InputType.select;
    final isEmpty = input.hasOptions && options.isEmpty;
    final chosen = value is List<String> ? value : const <String>[];
    final isAll = options.isNotEmpty && chosen.length == options.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (value is List<String> && options.length > 4)
          _ListHeading(
            input.label,
            action: isAll ? 'None' : 'All',
            onPressed: () => set(
              isAll
                  ? const <String>[]
                  : [for (final option in options) option.value],
            ),
          )
        else
          Heading(input.label, top: 20),
        if (isEmpty)
          Inset(
            child: Text(
              input.isRequired
                  ? '$nothingFound You can continue without a choice.'
                  : nothingFound,
              style: context.quietMedium,
            ),
          )
        else
          ...switch (input.type) {
            InputType.select || InputType.multiselect => [
              for (final option in options)
                TickLine(
                  isOn: isSingle
                      ? option.value == value
                      : chosen.contains(option.value),
                  isOneOfMany: isSingle,
                  title: option.label,
                  wraps: true,
                  onTap: () =>
                      set(isSingle ? option.value : _toggled(option.value)),
                ),
            ],
            InputType.table => [
              Inset(
                child: RecordTable(
                  records: answers.recordsOf(input),
                  columns: input.columnsOf(answers.recordsOf(input)),
                  valueField: input.optionsFrom!.valueField,
                  chosen: chosen,
                  onToggle: (value) => set(_toggled(value)),
                ),
              ),
            ],
            InputType.confirm => [
              Inset(
                child: ButtonRow([
                  for (final (answer, text) in [
                    (false, input.no),
                    (true, input.yes),
                  ])
                    Semantics(
                      inMutuallyExclusiveGroup: true,
                      checked: value == answer,
                      child: value == answer
                          ? MainButton(text, () => set(answer))
                          : SideButton(text, () => set(answer)),
                    ),
                ]),
              ),
            ],
            InputType.file => [
              LineButton(
                icon: value is PickedFile ? Lucide.file : Lucide.upload,
                title: value is PickedFile ? value.name : 'Choose a file',
                subtitle: switch (value) {
                  PickedFile(:final size?) =>
                    '${formatSize(size)}, is copied to the PC',
                  PickedFile() => 'Is copied to the PC',
                  _ => null,
                },
                wraps: true,
                onTap: () => _pick(context),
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

class _ListHeading extends StatelessWidget {
  const _ListHeading(
    this.text, {
    required this.action,
    required this.onPressed,
  });

  final String text;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Inset(
    top: 12,
    child: Row(
      children: [
        Expanded(
          child: HeaderText(
            text,
            style: context.text.bodySmall!.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        TextButton(onPressed: onPressed, child: Text(action)),
      ],
    ),
  );
}

class RecordTable extends StatelessWidget {
  const RecordTable({
    super.key,
    required this.records,
    required this.columns,
    this.valueField,
    this.chosen = const [],
    this.onToggle,
  });

  final List<Record> records;
  final List<String> columns;
  final String? valueField;
  final List<String> chosen;
  final ValueChanged<String>? onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final onToggle = this.onToggle;
    Widget cell(String text, {bool isHeader = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Text(
          text,
          style: isHeader
              ? context.text.bodySmall!.copyWith(fontWeight: FontWeight.w500)
              : context.text.bodyMedium,
        ),
      ),
    );
    Widget tick(bool isOn) => Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Center(widthFactor: 1, child: TickMark(isOn: isOn)),
    );
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: palette.outline,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Material(
          type: MaterialType.transparency,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            border: TableBorder(
              horizontalInside: BorderSide(color: palette.line),
            ),
            children: [
              TableRow(
                decoration: BoxDecoration(color: palette.fill),
                children: [
                  if (onToggle != null) const SizedBox.shrink(),
                  for (final column in columns) cell(column, isHeader: true),
                ],
              ),
              for (final record in records)
                TableRow(
                  children: [
                    if (onToggle != null)
                      TableRowInkWell(
                        onTap: () => onToggle(record[valueField]!),
                        child: Semantics(
                          checked: chosen.contains(record[valueField]),
                          label: record[valueField],
                          child: tick(chosen.contains(record[valueField])),
                        ),
                      ),
                    for (final column in columns)
                      onToggle == null
                          ? cell(record[column] ?? '')
                          : TableRowInkWell(
                              onTap: () => onToggle(record[valueField]!),
                              child: cell(record[column] ?? ''),
                            ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.input,
    required this.initial,
    required this.onChanged,
  });

  final ActionInput input;
  final String initial;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final type = input.type;
    final isLong = type == InputType.multiline;
    return Semantics(
      label: input.label,
      child: TextFormField(
        initialValue: initial,
        autocorrect: false,
        enableSuggestions: false,
        obscureText: type == InputType.password,
        minLines: isLong ? 3 : 1,
        maxLines: isLong ? 8 : 1,
        keyboardType: switch (type) {
          InputType.number => TextInputType.number,
          InputType.multiline => TextInputType.multiline,
          InputType.password => TextInputType.visiblePassword,
          _ => null,
        },
        scrollPadding: const EdgeInsets.all(96),
        style: context.text.bodyLarge,
        onChanged: onChanged,
      ),
    );
  }
}

class TickLine extends StatelessWidget {
  const TickLine({
    super.key,
    required this.isOn,
    this.isOneOfMany = false,
    required this.title,
    this.subtitle,
    this.wraps = false,
    required this.onTap,
  });

  final bool isOn;
  final bool isOneOfMany;
  final String title;
  final String? subtitle;
  final bool wraps;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    checked: isOn,
    inMutuallyExclusiveGroup: isOneOfMany ? true : null,
    child: LineButton(
      leading: TickMark(isOn: isOn, isRound: isOneOfMany),
      title: title,
      subtitle: subtitle,
      wraps: wraps,
      trailing: null,
      onTap: onTap,
    ),
  );
}

class TickMark extends StatelessWidget {
  const TickMark({super.key, required this.isOn, this.isRound = false});

  final bool isOn;
  final bool isRound;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final size = context.isTouch ? 22.0 : 17.0;
    return AnimatedContainer(
      duration: context.motion(Motion.fast),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isOn ? palette.main : Colors.transparent,
        borderRadius: BorderRadius.circular(isRound ? 20 : 6),
        border: Border.all(
          color: isOn ? palette.main : palette.faint,
          width: 1.5,
        ),
      ),
      child: !isOn
          ? null
          : isRound
          ? FractionallySizedBox(
              widthFactor: 0.42,
              heightFactor: 0.42,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.onMain,
                  shape: BoxShape.circle,
                ),
              ),
            )
          : Icon(
              Lucide.check,
              size: context.isTouch ? 15 : 12,
              color: palette.onMain,
            ),
    );
  }
}
