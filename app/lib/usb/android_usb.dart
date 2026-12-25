import 'dart:async';

import 'package:flutter/services.dart';

import 'usb.dart';

class AndroidDongles implements UsbDongles {
  AndroidDongles() {
    _channel.setMethodCallHandler(_onCall);
    unawaited(_takeAttached());
  }

  final _requests = StreamController<void>.broadcast();

  @override
  Stream<void> get requests => _requests.stream;

  Future<void> _takeAttached() async {
    try {
      final was = await _channel.invokeMethod<bool>('takeAttached') ?? false;
      if (was) _requests.add(null);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  static const _channel = MethodChannel('dev.gnm.rdbg/usb');
  static const _period = Duration(seconds: 1);

  _AndroidPort? _port;
  int _session = 0;

  Future<void> _onCall(MethodCall call) async {
    if (call.method == 'attached') return _takeAttached();
    final arguments = call.arguments as Map;
    final port = _port;
    if (port == null || arguments['session'] != port.session) return;
    switch (call.method) {
      case 'data':
        port.received(arguments['bytes'] as Uint8List);
      case 'closed':
        _port = null;
        port.lost();
    }
  }

  @override
  Stream<List<UsbDongle>> watch() async* {
    String? last;
    for (;;) {
      final found = await _find();
      final key = found.map((dongle) => '${dongle.id} ${dongle.mode}').join();
      if (key != last) {
        last = key;
        yield found;
      }
      await Future<void>.delayed(_period);
    }
  }

  Future<List<UsbDongle>> _find() async {
    final List<Map<Object?, Object?>>? devices;
    try {
      devices = await _channel.invokeListMethod<Map<Object?, Object?>>('list');
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
    return [
      for (final device in devices ?? const <Map<Object?, Object?>>[])
        if (UsbDongle.modeOf(device['product']! as int) case final mode?)
          UsbDongle(device['id']! as String, mode),
    ]..sort((a, b) => a.id.compareTo(b.id));
  }

  @override
  Future<UsbPort> open(UsbDongle dongle) async {
    final session = ++_session;
    try {
      await _channel.invokeMethod<void>('open', {
        'id': dongle.id,
        'session': session,
      });
    } on PlatformException catch (problem) {
      throw UsbProblem(
        'The dongle cannot be opened',
        problem.message ?? 'Plug it in again.',
      );
    }
    return _port = _AndroidPort(session, _channel);
  }
}

class _AndroidPort implements UsbPort {
  _AndroidPort(this.session, this._channel);

  final int session;
  final MethodChannel _channel;
  final _input = StreamController<Uint8List>();
  bool _isClosed = false;

  @override
  Stream<Uint8List> get input => _input.stream;

  void received(Uint8List bytes) {
    if (!_isClosed) _input.add(bytes);
  }

  void lost() {
    if (_isClosed) return;
    _isClosed = true;
    unawaited(_input.close());
  }

  @override
  Future<void> write(Uint8List bytes) async {
    try {
      await _channel.invokeMethod<void>('write', {
        'session': session,
        'bytes': bytes,
      });
    } on PlatformException catch (problem) {
      throw UsbProblem('The dongle is gone', problem.message ?? '');
    }
  }

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    unawaited(_input.close());
    await _channel.invokeMethod<void>('close', {'session': session});
  }
}
