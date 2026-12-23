import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rdbg_app/core/backend.dart';
import 'package:rdbg_app/ui/hid_input.dart';
import 'package:rdbg_app/ui/remote_path.dart';
import 'package:rdbg_app/ui/tool_text.dart';

import 'support/fake_backend.dart';

void main() {
  Map<String, Object?>? hid(
    LogicalKeyboardKey key,
    String? character, {
    bool control = false,
    bool shift = false,
    bool win = false,
  }) => hidForKey(
    key,
    character,
    control: control,
    shift: shift,
    alt: false,
    win: win,
  );

  test('characters are typed, everything else is a chord', () {
    expect(hid(LogicalKeyboardKey.keyA, 'A', shift: true), {'text': 'A'});
    expect(hid(LogicalKeyboardKey.semicolon, 'ö'), {'text': 'ö'});
    expect(hid(LogicalKeyboardKey.enter, '\r'), {
      'keys': ['enter'],
    });
    expect(hid(LogicalKeyboardKey.keyC, '\x03', control: true), {
      'keys': ['ctrl', 'c'],
    });
    expect(hid(LogicalKeyboardKey.keyR, 'r', win: true), {
      'keys': ['win', 'r'],
    });
    expect(hid(LogicalKeyboardKey.shiftLeft, null, shift: true), isNull);
  });

  test('input that waits is merged and stays in order', () async {
    final gate = Completer<void>();
    final backend = FakeBackend({'live_input': (_) => gate.future});
    final sender = HidSender(backend, onProblem: fail);
    Map<String, Object?> move(int dx, {int buttons = 0}) => {
      'mouse': {'dx': dx, 'dy': 0, 'wheel': 0, 'buttons': buttons},
    };
    sender
      ..send({'text': 'a'})
      ..send({'text': 'b'})
      ..send({'text': 'c'})
      ..send(move(3))
      ..send(move(4))
      ..send(move(0, buttons: 1))
      ..send(move(0))
      ..send({
        'keys': ['enter'],
      });
    gate.complete();
    await pumpEventQueue();
    expect(
      [for (final (_, params) in backend.requests) params],
      [
        {'text': 'a'},
        {'text': 'bc'},
        move(7),
        move(0, buttons: 1),
        move(0),
        {
          'keys': ['enter'],
        },
      ],
    );
  });

  test('a refused input releases the mouse', () async {
    final problems = <String>[];
    final backend = FakeBackend({
      'live_input': (params) => params.containsKey('text')
          ? throw const BackendException('Caps Lock is on')
          : null,
    });
    HidSender(backend, onProblem: problems.add)
      ..send({'text': 'a'})
      ..send({
        'mouse': {'buttons': 1},
      })
      ..send({'text': 'b'});
    await pumpEventQueue();
    expect(problems, ['Caps Lock is on']);
    expect(backend.requests, hasLength(2));
    expect(backend.requests.last.$2, {
      'mouse': {'buttons': 0},
    });
  });

  test('calls are summarized in one line', () {
    expect(summarize('screenshot', {}), 'whole screen');
    expect(summarize('screenshot', {'screen': 1}), 'screen 1');
    expect(
      summarize('screenshot', {
        'area': {'x': 1, 'y': 2, 'width': 300, 'height': 200},
      }),
      'part of the screen, 300 × 200',
    );
    const place = {'x': 10, 'y': 20};
    expect(
      summarize('pointer', {'action': 'double_click', ...place}),
      'double click at 10, 20',
    );
    expect(
      summarize('pointer', {'action': 'scroll', 'wheel': -3, ...place}),
      'scroll down 3 at 10, 20',
    );
    expect(
      summarize('pointer', {'action': 'drag', 'to_x': 5, 'to_y': 6, ...place}),
      'drag from 10, 20 to 5, 6',
    );
    expect(summarize('run_command', {'command': 'dir'}), 'dir');
  });

  test('paths follow the rules of the client', () {
    RemotePath windows(String text) => RemotePath(text, isWindows: true);
    RemotePath linux(String text) => RemotePath(text, isWindows: false);
    expect(windows(r'C:\').child('a').text, r'C:\a');
    expect(windows(r'C:\a\b').parent.text, r'C:\a');
    expect(windows(r'C:\a').parent.text, r'C:\');
    expect(windows(r'C:\').parent.text, r'C:\');
    expect(windows('~').parent.text, r'C:\Users');
    expect(linux('~').child('a').text, '~/a');
    expect(linux('~/a').parent.text, '~');
    expect(linux('/a/b/').parent.text, '/a');
    expect(linux('/a').parent.text, '/');
    expect(linux('/').parent.text, '/');
  });
}
