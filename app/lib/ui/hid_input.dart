import 'dart:async';

import 'package:flutter/services.dart';

import '../core/backend.dart';

/// Names the device knows, by the key of this keyboard.
final _keyNames = <LogicalKeyboardKey, String>{
  LogicalKeyboardKey.enter: 'enter',
  LogicalKeyboardKey.numpadEnter: 'enter',
  LogicalKeyboardKey.escape: 'esc',
  LogicalKeyboardKey.backspace: 'backspace',
  LogicalKeyboardKey.tab: 'tab',
  LogicalKeyboardKey.delete: 'delete',
  LogicalKeyboardKey.insert: 'insert',
  LogicalKeyboardKey.home: 'home',
  LogicalKeyboardKey.end: 'end',
  LogicalKeyboardKey.pageUp: 'pageup',
  LogicalKeyboardKey.pageDown: 'pagedown',
  LogicalKeyboardKey.arrowUp: 'up',
  LogicalKeyboardKey.arrowDown: 'down',
  LogicalKeyboardKey.arrowLeft: 'left',
  LogicalKeyboardKey.arrowRight: 'right',
  LogicalKeyboardKey.contextMenu: 'menu',
  LogicalKeyboardKey.printScreen: 'printscreen',
  LogicalKeyboardKey.pause: 'pause',
  LogicalKeyboardKey.f1: 'f1',
  LogicalKeyboardKey.f2: 'f2',
  LogicalKeyboardKey.f3: 'f3',
  LogicalKeyboardKey.f4: 'f4',
  LogicalKeyboardKey.f5: 'f5',
  LogicalKeyboardKey.f6: 'f6',
  LogicalKeyboardKey.f7: 'f7',
  LogicalKeyboardKey.f8: 'f8',
  LogicalKeyboardKey.f9: 'f9',
  LogicalKeyboardKey.f10: 'f10',
  LogicalKeyboardKey.f11: 'f11',
  LogicalKeyboardKey.f12: 'f12',
};

final _letterOrDigit = RegExp(r'^[a-z0-9]$');

/// The name of [key] for `inject_hid`, or null if the device has none.
String? keyName(LogicalKeyboardKey key) {
  if (_keyNames[key] case final name?) return name;
  if (key == LogicalKeyboardKey.space) return 'space';
  final label = key.keyLabel.toLowerCase();
  return _letterOrDigit.hasMatch(label) ? label : null;
}

/// What a key press means for the device: a character is typed as text, which
/// the device maps to its own layout; everything else is a chord.
Map<String, Object?>? hidForKey(
  LogicalKeyboardKey key,
  String? character, {
  required bool control,
  required bool shift,
  required bool alt,
  required bool win,
}) {
  final isText =
      character != null &&
      character.isNotEmpty &&
      character.codeUnitAt(0) >= 0x20 &&
      character.codeUnitAt(0) != 0x7f;
  if (isText && !control && !alt && !win) return {'text': character};
  final name = keyName(key);
  if (name == null) return null;
  return {
    'keys': [
      if (control) 'ctrl',
      if (shift) 'shift',
      if (alt) 'alt',
      if (win) 'win',
      name,
    ],
  };
}

/// Sends input in order, one request at a time. What piles up while the device
/// is busy is merged: characters into a text, movements into one report.
class HidSender {
  HidSender(this._backend, {required this.onProblem});

  final Backend _backend;
  final void Function(String message) onProblem;
  final _queue = <Map<String, Object?>>[];
  bool _sending = false;

  void send(Map<String, Object?> input) {
    if (_queue.isEmpty || !_merge(_queue.last, input)) {
      _queue.add(Map.of(input));
    }
    if (!_sending) unawaited(_run());
  }

  /// Drop what has not been sent.
  void clear() => _queue.clear();

  static const _maxMove = 32767;
  static const _maxWheel = 127;

  static bool _merge(Map<String, Object?> last, Map<String, Object?> next) {
    if ((last['text'], next['text']) case (
      final String before,
      final String after,
    )) {
      last['text'] = '$before$after';
      return true;
    }
    if ((last['mouse'], next['mouse']) case (
      final Map<String, int> before,
      final Map<String, int> after,
    ) when before['buttons'] == after['buttons']) {
      int sum(String key) => (before[key] ?? 0) + (after[key] ?? 0);
      if (sum('dx').abs() > _maxMove ||
          sum('dy').abs() > _maxMove ||
          sum('wheel').abs() > _maxWheel) {
        return false;
      }
      last['mouse'] = {
        for (final key in ['dx', 'dy', 'wheel']) key: sum(key),
        'buttons': before['buttons'] ?? 0,
      };
      return true;
    }
    return false;
  }

  Future<void> _run() async {
    _sending = true;
    while (_queue.isNotEmpty) {
      final input = _queue.removeAt(0);
      try {
        await _backend.call('live_input', input);
      } on BackendException catch (problem) {
        // The device holds mouse buttons until it is told otherwise.
        final release = _queue.any((waiting) => waiting.containsKey('mouse'));
        _queue.clear();
        if (release) {
          _queue.add({
            'mouse': {'buttons': 0},
          });
        }
        onProblem(problem.message);
      }
    }
    _sending = false;
  }
}
