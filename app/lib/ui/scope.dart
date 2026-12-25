import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/backend.dart';
import 'theme.dart';

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

extension Host on BuildContext {
  bool get isPhone => AppScope.read(this).platform.isPhone;

  bool get isTouch => isPhone || !isWide;

  String get host => isPhone ? 'phone' : 'computer';

  void tick() {
    if (isPhone) unawaited(HapticFeedback.selectionClick());
  }

  void thud() {
    if (isPhone) unawaited(HapticFeedback.mediumImpact());
  }
}

void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        width: context.isWide ? 440 : null,
        duration: const Duration(seconds: 3),
      ),
    );
}

Future<T?> guarded<T>(BuildContext context, Future<T> action) async {
  try {
    return await action;
  } on BackendException catch (problem) {
    if (context.mounted) showMessage(context, problem.message);
    return null;
  }
}
