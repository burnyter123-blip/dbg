import 'dart:convert';

import 'action.dart';
import 'keys.dart';

/// Whether the text is DuckyScript, as Flipper Zero and Rubber Ducky use it.
bool looksLikeDucky(String text) => RegExp(
  r'^\s*(REM|DELAY|STRING|STRINGLN|GUI|WINDOWS|ENTER|DEFAULT_?DELAY|DEFINE)\b',
  multiLine: true,
).hasMatch(text);

/// Writes DuckyScript as an action. A DEFINE becomes a question, a comment
/// names the step after it, and what the dongle cannot do becomes a pause that
/// says so. Scripts with conditions or loops are refused: without them they
/// would do something else.
String actionFromDucky(String script, {required String name}) =>
    _Converter(name).convert(script);

class _Converter {
  _Converter(this._name);

  String _name;
  String? _author;
  final _description = <String>[];
  final _inputs = <({String id, String label, String value})>[];

  /// What a DEFINE or VAR stands for, outside of typed text.
  final _constants = <String, String>{};
  final _variables = <String, String>{};
  final _steps = <({String? name, String? pause, List<Stroke> strokes})>[];
  String? _comment;
  List<Stroke> _last = const [];
  int _defaultDelay = 0;

  static const _ignored = {
    'ID', 'BLE_ID', 'BT_ID', 'ATTACKMODE', 'SAVE_ATTACKMODE', 'LOCALE', //
    'RESTORE_ATTACKMODE', 'DUCKY_LANG', 'LED_OFF', 'LED_R', 'LED_G', 'LED',
    'DEFAULT_STRING_DELAY', 'DEFAULTSTRINGDELAY', 'STRING_DELAY',
    'STRINGDELAY', 'DEFAULTCHARDELAY', 'DEFAULT_CHAR_DELAY', 'HIDE_PAYLOAD',
    'RESTORE_PAYLOAD', 'DISABLE_BUTTON', 'ENABLE_BUTTON', 'STOP_PAYLOAD',
    'SAVE_HOST_KEYBOARD_LOCK_STATE', 'RESTORE_HOST_KEYBOARD_LOCK_STATE',
  };
  static const _logic = {
    'IF', 'ELSE', 'WHILE', 'FUNCTION', 'EXTENSION', 'BUTTON_DEF', //
    'RESTART_PAYLOAD',
  };
  static const _keys = {
    'CTRL': 'ctrl', 'CONTROL': 'ctrl', 'SHIFT': 'shift', 'ALT': 'alt', //
    'GUI': 'win', 'WINDOWS': 'win', 'COMMAND': 'win', 'ALTGR': 'altgr',
    'ENTER': 'enter', 'RETURN': 'enter', 'ESC': 'esc', 'ESCAPE': 'esc',
    'TAB': 'tab', 'SPACE': 'space', 'BACKSPACE': 'backspace',
    'DELETE': 'delete', 'DEL': 'delete', 'INSERT': 'insert', 'HOME': 'home',
    'END': 'end', 'PAGEUP': 'pageup', 'PAGEDOWN': 'pagedown', 'UP': 'up',
    'UPARROW': 'up', 'UP_ARROW': 'up', 'DOWN': 'down', 'DOWNARROW': 'down',
    'DOWN_ARROW': 'down', 'LEFT': 'left', 'LEFTARROW': 'left',
    'LEFT_ARROW': 'left', 'RIGHT': 'right', 'RIGHTARROW': 'right',
    'RIGHT_ARROW': 'right', 'MENU': 'menu', 'APP': 'menu',
    'PRINTSCREEN': 'printscreen', 'CAPSLOCK': 'capslock',
    'NUMLOCK': 'numlock', 'SCROLLLOCK': 'scrolllock', 'PAUSE': 'pause',
    'BREAK': 'pause',
  };
  static final _header = RegExp(
    r'^[\s#|*]*(title|author|description|target|version|category|props|'
    r'plugins|tested on|source)\s*:\s*(.*?)[\s#|*]*$',
    caseSensitive: false,
  );

  String convert(String script) {
    final lines = const LineSplitter().convert(
      script.replaceFirst('\ufeff', ''),
    );
    var index = 0;
    while (index < lines.length) {
      final line = lines[index].trimLeft();
      final number = ++index;
      if (line.trim().isEmpty) continue;
      final space = line.indexOf(RegExp(r'\s'));
      final command = space < 0 ? line : line.substring(0, space);
      final rest = space < 0 ? '' : line.substring(space + 1);
      final end = switch (command) {
        'REM_BLOCK' => 'END_REM',
        'STRING' when rest.trim().isEmpty => 'END_STRING',
        'STRINGLN' when rest.trim().isEmpty => 'END_STRINGLN',
        'STRINGLN_BLOCK' => 'END_STRINGLN',
        'STRING_BLOCK' => 'END_STRING',
        _ => null,
      };
      if (end == null) {
        _command(number, line, command, rest);
        continue;
      }
      final length = lines
          .skip(index)
          .takeWhile((line) => line.trim() != end)
          .length;
      if (index + length == lines.length) {
        // An empty STRINGLN is only Enter.
        if (command == 'STRINGLN') _add([_enter]);
        if (command == 'REM_BLOCK' || command.endsWith('_BLOCK')) {
          throw ActionFormatException('Line $number: $end is missing.');
        }
        continue;
      }
      final block = lines.sublist(index, index + length);
      index += length + 1;
      if (command == 'REM_BLOCK') {
        block.forEach(_remark);
      } else {
        _add([
          for (final line in block) ...[
            ..._text(line.trimLeft()),
            if (end == 'END_STRINGLN') _enter,
          ],
        ]);
      }
    }
    if (_steps.isEmpty) {
      throw const ActionFormatException('The script does not type anything.');
    }
    return _write(script);
  }

  static const _enter = KeyStroke(['enter']);

  void _command(int number, String line, String command, String rest) {
    final value = _resolve(rest.trim());
    if (_logic.contains(command) || line.trimLeft().startsWith(r'$')) {
      throw ActionFormatException(
        'Line $number uses $command. Scripts with conditions, loops or '
        'functions cannot be imported.',
      );
    }
    if (_ignored.contains(command)) return;
    switch (command) {
      case 'REM' || '//':
        _remark(rest);
      case 'DEFINE' || 'VAR':
        _define(number, command, rest);
      case 'DELAY':
        final delay = int.tryParse(value);
        if (delay == null || delay < 0) return _byHand(number, line);
        _add([DelayStroke(delay)], isDelay: true);
      case 'DEFAULT_DELAY' || 'DEFAULTDELAY':
        _defaultDelay = int.tryParse(value) ?? 0;
      case 'STRING' || 'ALTSTRING' || 'ALTCODE':
        _add(_text(rest));
      case 'STRINGLN':
        _add([..._text(rest), _enter]);
      case 'REPEAT' || 'REPLAY':
        // Some scripts name the key here instead of repeating the last line.
        final [count, ...key] = value.split(RegExp(r'\s+'));
        final times = int.tryParse(count);
        final chord = key.isEmpty ? null : _chord(key.join(' '));
        if (times == null ||
            times < 1 ||
            times > 500 ||
            (key.isEmpty ? _last.isEmpty : chord == null)) {
          return _byHand(number, line);
        }
        if (chord != null) {
          return _add([
            for (var i = 0; i < times; i++) ...[
              chord,
              if (_defaultDelay > 0) DelayStroke(_defaultDelay),
            ],
          ]);
        }
        _strokes.addAll([for (var i = 0; i < times; i++) ..._last]);
      case final wait when wait.startsWith('WAIT_FOR_'):
        _pause(
          wait == 'WAIT_FOR_BUTTON_PRESS'
              ? _comment ??
                    'The script waits here. Continue when the PC is '
                        'ready.'
              : 'The script waits for a key at the PC (${line.trim()}). '
                    'Continue when it was pressed.',
        );
      default:
        final keys = _chord(
          command == 'INJECT_MOD' ? rest.trim() : line.trim(),
        );
        keys == null ? _byHand(number, line) : _add([keys]);
    }
  }

  static KeyStroke? _chord(String line) {
    final names = <String>[];
    for (final word in line.split(RegExp(r'\s+'))) {
      final parts = word.split('-');
      final isJoined = parts.length > 1 && parts.every(_isKnown);
      names.addAll(isJoined ? parts : [word]);
    }
    if (!names.every(_isKnown)) return null;
    // Alone, a letter is a mistake and not a key.
    if (names.length == 1 && names.single.length == 1) return null;
    final keys = [for (final name in names) _keys[name] ?? name.toLowerCase()];
    final others = keys.where((key) => !KeyStroke.modifiers.contains(key));
    return others.length > 1
        ? null
        : KeyStroke([...keys.where(KeyStroke.modifiers.contains), ...others]);
  }

  static bool _isKnown(String name) =>
      _keys.containsKey(name) ||
      RegExp(r'^([a-zA-Z0-9]|[fF]([1-9]|1[0-2]))$').hasMatch(name);

  void _remark(String text) {
    final field = _header.firstMatch(text);
    if (field != null) {
      final value = field[2]!.trim();
      if (value.isEmpty) return;
      switch (field[1]!.toLowerCase()) {
        case 'title':
          _name = value;
        case 'author':
          _author = value;
        case 'description':
          _description.add(value);
      }
      return;
    }
    final comment = text.replaceAll(RegExp(r'^[\s#|*=-]+|[\s#|*=:-]+$'), '');
    if (!comment.contains(RegExp('[a-zA-Z]{2}'))) return;
    _comment = comment.length > 90 ? '${comment.substring(0, 89)}…' : comment;
  }

  void _define(int number, String command, String rest) {
    final match = RegExp(
      command == 'VAR' ? r'^(\$\w+)\s*=\s*(.*)$' : r'^(\S+)\s*(.*)$',
    ).firstMatch(rest.trim());
    if (match == null) {
      throw ActionFormatException('Line $number: $command is not complete.');
    }
    final (name, value) = (match[1]!, match[2]!.trim());
    _constants[name] = value;
    if (command == 'VAR') return;
    final words = name.replaceAll(RegExp(r'\W+'), '').toLowerCase();
    var id = RegExp('^[a-z]').hasMatch(words) ? words : 'value_$words';
    // Names such as "home" mean something in scripts.
    id = '${id}_text';
    _variables[name] = id;
    _inputs.removeWhere((input) => input.id == id);
    _inputs.add((
      id: id,
      label: _sentence(name.replaceAll(RegExp(r'[#_-]+'), ' ').trim()),
      value: value,
    ));
    _comment = null;
  }

  static String _sentence(String words) => words.isEmpty
      ? 'Value'
      : words.length < 5
      ? words
      : words[0].toUpperCase() + words.substring(1).toLowerCase();

  static RegExp _word(String name) =>
      RegExp('(?<!\\w)${RegExp.escape(name)}(?!\\w)');

  String _resolve(String text) => _constants.entries.fold(
    text,
    (text, constant) => text.replaceAll(_word(constant.key), constant.value),
  );

  List<Stroke> _text(String text) {
    for (final MapEntry(key: name, :value) in _constants.entries) {
      final id = _variables[name];
      text = text.replaceAll(_word(name), id == null ? value : '{{$id}}');
    }
    return text.isEmpty ? const [] : [TextStroke(text)];
  }

  /// Of the step that is being read.
  List<Stroke> get _strokes {
    if (_steps.isEmpty || _steps.last.pause != null || _comment != null) {
      _steps.add((name: _comment, pause: null, strokes: []));
      _comment = null;
    }
    return _steps.last.strokes;
  }

  void _add(List<Stroke> strokes, {bool isDelay = false}) {
    if (strokes.isEmpty) return;
    _last = [
      ...strokes,
      if (_defaultDelay > 0 && !isDelay) DelayStroke(_defaultDelay),
    ];
    _strokes.addAll(_last);
  }

  void _pause(String text) {
    _steps.add((name: null, pause: text, strokes: const []));
    _comment = null;
  }

  void _byHand(int number, String line) => _pause(
    'Line $number of the script cannot be converted: ${line.trim()}\n'
    'Do this at the PC, then continue.',
  );

  String _write(String script) {
    final system =
        RegExp(
          r'powershell|cmd(\.exe)?\b|^\s*(GUI|WINDOWS)[ -]r\s*$',
          multiLine: true,
          caseSensitive: false,
        ).hasMatch(script)
        ? 'windows'
        : RegExp(
            r'^\s*(CTRL[ -]ALT|ALT[ -]CTRL)[ -]t\s*$|\bsudo\b|/bin/(ba)?sh',
            multiLine: true,
            caseSensitive: false,
          ).hasMatch(script)
        ? 'linux'
        : null;
    final out = StringBuffer()
      ..writeln('name: ${jsonEncode(_name)}')
      ..writeln(
        'description: ${jsonEncode(_description.isEmpty ? 'Imported from DuckyScript.' : _description.join(' '))}',
      );
    if (_author case final author?) {
      out.writeln('author: ${jsonEncode(author)}');
    }
    if (system != null) out.writeln('system: $system');
    if (_inputs.isNotEmpty) {
      out.writeln('inputs:');
      for (final input in _inputs) {
        out
          ..writeln('  - id: ${input.id}')
          ..writeln('    label: ${jsonEncode(input.label)}');
        if (input.value.isNotEmpty) {
          out.writeln('    default: ${jsonEncode(input.value)}');
        }
      }
    }
    out.writeln('steps:');
    for (final step in _steps) {
      if (step.pause case final pause?) {
        out.writeln('  - pause: ${jsonEncode(pause)}');
        continue;
      }
      if (step.strokes.isEmpty) continue;
      final name = step.name;
      out.writeln(name == null ? '  - type:' : '  - name: ${jsonEncode(name)}');
      if (name != null) out.writeln('    type:');
      for (final stroke in step.strokes) {
        out.writeln(switch (stroke) {
          TextStroke(:final text) => '      - text: ${jsonEncode(text)}',
          DelayStroke(:final milliseconds) => '      - delay: $milliseconds',
          KeyStroke() => '      - keys: $stroke',
        });
      }
    }
    return out.toString();
  }
}
