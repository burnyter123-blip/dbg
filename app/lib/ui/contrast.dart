import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Flutter does not know the contrast settings of Android, so they are asked for
/// here and passed on as [MediaQueryData.highContrast].
class SystemContrast extends StatefulWidget {
  const SystemContrast({super.key, required this.child});

  final Widget child;

  @override
  State<SystemContrast> createState() => _SystemContrastState();
}

class _SystemContrastState extends State<SystemContrast> {
  static const _channel = MethodChannel('dev.gnm.rdbg/display');

  late final _lifecycle = AppLifecycleListener(onResume: _ask);
  bool _isHigh = false;

  @override
  void initState() {
    super.initState();
    _lifecycle;
    _ask();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    try {
      final isHigh = await _channel.invokeMethod<bool>('highContrast') ?? false;
      if (mounted && isHigh != _isHigh) setState(() => _isHigh = isHigh);
    } on MissingPluginException {
      // Only Android answers.
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = MediaQuery.of(context);
    return MediaQuery(
      data: data.copyWith(highContrast: data.highContrast || _isHigh),
      child: widget.child,
    );
  }
}
