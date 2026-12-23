import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../link/device_link.dart';
import 'backend.dart';
import 'native.dart';

/// The Rust core in this process.
class RustCore implements Backend {
  RustCore(this._native) {
    _callback = _native.callback(_handle);
    _core = _native.coreNew(_callback.nativeFunction);
    final length = malloc<Size>();
    final bytes = _native.tools(_core, length);
    final description =
        jsonDecode(utf8.decode(bytes.asTypedList(length.value)))
            as Map<String, Object?>;
    _native.free(bytes, length.value);
    malloc.free(length);
    tools = (description['tools'] as List).cast<Map<String, Object?>>();
    instructions = description['instructions'] as String;
  }

  final NativeLibrary _native;
  late final NativeCallable<NativeCallback> _callback;
  late final Pointer<Void> _core;
  final _events = StreamController<Map<String, Object?>>.broadcast();
  final _pictures = StreamController<ScreenPicture>.broadcast();
  final _replies = <int, Completer<Object?>>{};
  int _nextRequest = 1;
  DeviceLink? _link;
  bool _closed = false;

  @override
  late final List<Map<String, Object?>> tools;
  @override
  late final String instructions;

  @override
  Stream<Map<String, Object?>> get events => _events.stream;

  @override
  Stream<ScreenPicture> get pictures => _pictures.stream;

  @override
  void attach(DeviceLink link) {
    assert(_link == null, 'the previous link is still open');
    _link = link;
    final control = link.control.listen((bytes) => _received(false, bytes));
    final data = link.data.listen((bytes) => _received(true, bytes));
    _native.linkUp(_core, link.payload);
    link.closed.whenComplete(() {
      control.cancel();
      data.cancel();
      _link = null;
      if (!_closed) _native.linkDown(_core);
    });
  }

  void _received(bool data, Uint8List bytes) {
    if (_closed) return;
    withNativeBytes(
      bytes,
      (pointer, length) => _native.received(_core, data, pointer, length),
    );
  }

  void _handle(int kind, int id, Uint8List bytes) {
    if (_closed) return;
    switch (kind) {
      case Kind.writeControl:
        _write(id, _link?.writeControl(bytes));
      case Kind.writeData:
        _write(id, _link?.writeData(bytes));
      case Kind.startData:
        _startData();
      case Kind.event:
        _events.add(jsonDecode(utf8.decode(bytes)) as Map<String, Object?>);
      case Kind.screen:
        _pictures.add(ScreenPicture(id >> 32, id & 0xffffffff, bytes));
      case Kind.reply:
        final reply = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
        final completer = _replies.remove(id)!;
        if (reply['error'] case final String error) {
          completer.completeError(BackendException(error));
        } else {
          completer.complete(reply['ok']);
        }
    }
  }

  Future<void> _write(int id, Future<void>? write) async {
    var success = write != null;
    try {
      await write;
    } on LinkException {
      success = false;
    }
    if (!_closed) _native.written(_core, id, success);
  }

  Future<void> _startData() async {
    final link = _link;
    if (link == null) return;
    try {
      await link.startData();
    } on LinkException catch (problem) {
      _events.add({'event': 'link_broken', 'message': problem.message});
      return;
    }
    if (!_closed && identical(link, _link)) _native.dataStarted(_core);
  }

  @override
  PendingCall request(String method, [Map<String, Object?> params = const {}]) {
    final id = _nextRequest++;
    final completer = Completer<Object?>();
    _replies[id] = completer;
    withNativeBytes(
      utf8.encode(jsonEncode({'method': method, 'params': params})),
      (pointer, length) => _native.request(_core, id, pointer, length),
    );
    return PendingCall(completer.future, () {
      if (!_closed) _native.cancel(_core, id);
    });
  }

  Future<void> close() async {
    _closed = true;
    _native.coreFree(_core);
    _callback.close();
    await _events.close();
    await _pictures.close();
  }
}
