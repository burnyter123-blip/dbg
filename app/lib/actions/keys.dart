import 'action.dart';

/// One thing that the dongle types.
sealed class Stroke {
  const Stroke();

  Map<String, Object> toJson();
}

class TextStroke extends Stroke {
  const TextStroke(this.text);

  final String text;

  @override
  Map<String, Object> toJson() => {'text': text};
}

class DelayStroke extends Stroke {
  const DelayStroke(this.milliseconds);

  final int milliseconds;

  @override
  Map<String, Object> toJson() => {'delay': milliseconds};
}

/// Keys that are pressed together, named as the dongle knows them.
class KeyStroke extends Stroke {
  const KeyStroke(this.keys);

  /// From `ctrl+shift+enter`.
  factory KeyStroke.parse(String text) {
    final keys = text
        .toLowerCase()
        .split('+')
        .map((key) => key.trim())
        .toList();
    for (final key in keys) {
      if (!isKey(key)) throw ActionFormatException('"$key" is not a key.');
    }
    if (keys.where((key) => !modifiers.contains(key)).length > 1) {
      throw ActionFormatException(
        '"$text" has more than one key besides ctrl, shift, alt and win.',
      );
    }
    return KeyStroke(keys);
  }

  static const modifiers = {'ctrl', 'shift', 'alt', 'altgr', 'win'};
  static const _names = {
    'enter', 'esc', 'tab', 'space', 'backspace', 'delete', 'insert', 'home', //
    'end', 'pageup', 'pagedown', 'up', 'down', 'left', 'right', 'menu',
    'printscreen', 'capslock', 'numlock', 'scrolllock', 'pause',
  };
  static final _simple = RegExp(r'^([a-z0-9]|f([1-9]|1[0-2]))$');

  static bool isKey(String name) =>
      modifiers.contains(name) ||
      _names.contains(name) ||
      _simple.hasMatch(name);

  final List<String> keys;

  bool get isEnter => keys.last == 'enter';

  @override
  Map<String, Object> toJson() => {'keys': keys};

  @override
  String toString() => keys.join('+');
}

final _asksForRights = RegExp(
  r'-verb\s+runas|\brunas\b|\bsudo\b|\bpkexec\b|\bdoas\b|\bsu\s+-',
  caseSensitive: false,
);

/// Splits keystrokes where the PC may ask for administrator rights. The person
/// at the PC answers that prompt, so what would answer it is left out.
List<List<Stroke>> splitAtPrompts(List<Stroke> strokes) {
  final parts = <List<Stroke>>[[]];
  var opensPrompt = false;
  var index = 0;
  while (index < strokes.length) {
    final stroke = strokes[index++];
    parts.last.add(stroke);
    if (stroke is TextStroke) {
      opensPrompt = _asksForRights.hasMatch(stroke.text);
    }
    final isEnter = stroke is KeyStroke && stroke.isEnter;
    final asAdmin =
        isEnter &&
        stroke.keys.contains('ctrl') &&
        stroke.keys.contains('shift');
    if (!asAdmin && !(isEnter && opensPrompt)) continue;
    opensPrompt = false;
    index = _afterAnswer(strokes, index);
    if (index < strokes.length) parts.add([]);
  }
  return parts;
}

int _afterAnswer(List<Stroke> strokes, int start) {
  int skipDelays(int index) {
    while (index < strokes.length && strokes[index] is DelayStroke) {
      index++;
    }
    return index;
  }

  var index = skipDelays(start);
  if (index == strokes.length) return index;
  if (strokes[index] case KeyStroke(
    keys: ['alt', final key],
  ) when key.length == 1) {
    return skipDelays(index + 1);
  }
  final first = index;
  while (index < strokes.length &&
      strokes[index] is KeyStroke &&
      const {
        'left',
        'right',
        'tab',
        'shift+tab',
      }.contains('${strokes[index]}')) {
    index = skipDelays(index + 1);
  }
  final chooses = index > first;
  if (chooses &&
      index < strokes.length &&
      strokes[index] is KeyStroke &&
      '${strokes[index]}' == 'enter') {
    return skipDelays(index + 1);
  }
  return first;
}
