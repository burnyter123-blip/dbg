import 'dart:typed_data';

import '../link/device_link.dart';

/// A failed call. [message] is meant for the user or the assistant.
class BackendException implements Exception {
  const BackendException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A call that can be stopped. [result] fails with [BackendException].
class PendingCall {
  PendingCall(this.result, this.stop);

  final Future<Object?> result;
  final void Function() stop;
}

/// A picture of the client's screen, four bytes (RGBA) per pixel.
class ScreenPicture {
  const ScreenPicture(this.width, this.height, this.pixels);

  final int width;
  final int height;
  final Uint8List pixels;
}

/// What the app needs from the Rust core.
abstract interface class Backend {
  /// JSON events: `device`, `agent`, `activity`, `payload_fired`,
  /// `device_problem`, `link_broken`, `screen`, `screen_ended`.
  Stream<Map<String, Object?>> get events;

  /// The live view, between `screen_start` and `screen_stop`.
  Stream<ScreenPicture> get pictures;

  /// MCP definitions of all tools.
  List<Map<String, Object?>> get tools;

  /// What a model should know before it uses the tools.
  String get instructions;

  /// Run the protocol over [link] until it closes.
  void attach(DeviceLink link);

  PendingCall request(String method, [Map<String, Object?> params = const {}]);
}

extension BackendCalls on Backend {
  Future<Object?> call(
    String method, [
    Map<String, Object?> params = const {},
  ]) => request(method, params).result;

  PendingCall tool(
    String source,
    String name, [
    Map<String, Object?> arguments = const {},
  ]) => request('call_tool', {
    'source': source,
    'name': name,
    'arguments': arguments,
  });

  /// A tool call made by hand in the UI.
  Future<String> operate(
    String name, [
    Map<String, Object?> arguments = const {},
  ]) async => await tool('operator', name, arguments).result as String;
}
