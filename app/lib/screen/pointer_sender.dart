import 'dart:async';

import '../core/backend.dart';

class _Report {
  _Report(this.screen, this.position, this.buttons, this.wheel, this.isMove);

  final int screen;
  final (int, int) position;
  final int buttons;
  final int wheel;

  final bool isMove;
}

class PointerSender {
  PointerSender(this._backend, {required this.onProblem});

  static const left = 1;
  static const right = 2;
  static const middle = 4;

  final Backend _backend;
  final void Function(String message) onProblem;
  final _queue = <_Report>[];
  int _screen = 0;
  (int, int) _position = (-1, -1);
  int _buttons = 0;
  int _session = 0;
  Future<void>? _sending;

  Future<void> get idle => _sending ?? Future.value();

  void send(int screen, (int, int) position, int buttons, {int wheel = 0}) {
    final isMove = buttons == _buttons;
    if (isMove && wheel == 0 && screen == _screen && position == _position) {
      return;
    }
    _screen = screen;
    _position = position;
    _buttons = buttons;
    var steps = wheel;
    if (isMove && _queue.isNotEmpty && _queue.last.isMove) {
      steps += _queue.removeLast().wheel;
    }
    _queue.add(_Report(screen, position, buttons, steps, isMove));
    _sending ??= _run();
  }

  void release() {
    if (_buttons != 0) send(_screen, _position, 0);
  }

  void reset() {
    _session++;
    _queue.clear();
    _buttons = 0;
    _position = (-1, -1);
  }

  Future<void> _run() async {
    while (_queue.isNotEmpty) {
      final session = _session;
      final report = _queue.removeAt(0);
      final (x, y) = report.position;
      try {
        await _backend.call('screen_pointer', {
          'screen': report.screen,
          'x': x,
          'y': y,
          'buttons': report.buttons,
          'wheel': report.wheel,
        });
      } on BackendException catch (problem) {
        if (session != _session) continue;
        final mayHold =
            report.buttons != 0 ||
            !report.isMove ||
            _queue.any((waiting) => waiting.buttons != 0);
        final isRelease = report.buttons == 0 && _queue.isEmpty;
        _queue.clear();
        _buttons = 0;
        if (mayHold && !isRelease) {
          _queue.add(_Report(report.screen, report.position, 0, 0, false));
        }
        onProblem(problem.message);
      }
    }
    _sending = null;
  }
}
