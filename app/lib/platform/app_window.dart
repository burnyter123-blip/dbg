import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum WindowShape { floating, tiled, maximized }

abstract interface class AppWindow {
  ValueListenable<WindowShape> get shape;

  void move();
  void minimize();
  void toggleMaximized();
  void close();
}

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
