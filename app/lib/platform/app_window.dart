import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Only a floating window has round corners.
enum WindowShape { floating, tiled, maximized }

/// The window of the app on a computer. It has no title bar, so the app moves
/// it and offers the buttons.
abstract interface class AppWindow {
  ValueListenable<WindowShape> get shape;

  /// Follows the mouse until its button is released.
  void move();
  void minimize();
  void toggleMaximized();
  void close();
}

/// The other side is `linux/runner/window_frame.cc`.
class LinuxWindow implements AppWindow {
  LinuxWindow() {
    _channel.setMethodCallHandler((call) async {
      _shape.value = WindowShape.values.byName(call.arguments as String);
    });
    unawaited(_readShape());
  }

  static const _channel = MethodChannel('rdbg/window');
  final _shape = ValueNotifier(WindowShape.floating);

  Future<void> _readShape() async {
    final name = await _channel.invokeMethod<String>('shape');
    _shape.value = WindowShape.values.byName(name!);
  }

  void _call(String method) => unawaited(_channel.invokeMethod<void>(method));

  @override
  ValueListenable<WindowShape> get shape => _shape;
  @override
  void move() => _call('move');
  @override
  void minimize() => _call('minimize');
  @override
  void toggleMaximized() => _call('toggleMaximized');
  @override
  void close() => _call('close');
}
