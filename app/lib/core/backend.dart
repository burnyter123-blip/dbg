import 'dart:typed_data';

import '../link/device_link.dart';

class BackendException implements Exception {
  const BackendException(this.message);

  final String message;

  @override
  String toString() => message;
}

class PendingCall {
  PendingCall(this.result, this.stop);

  final Future<Object?> result;
  final void Function() stop;
}

class ScreenPicture {
  const ScreenPicture(this.width, this.height, this.pixels);

  final int width;
  final int height;
  final Uint8List pixels;
}

abstract interface class Backend {
  Stream<Map<String, Object?>> get events;

  Stream<ScreenPicture> get pictures;

  List<Map<String, Object?>> get tools;

  String get instructions;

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

  Future<String> operate(
    String name, [
    Map<String, Object?> arguments = const {},
  ]) async => await tool('operator', name, arguments).result as String;
}
