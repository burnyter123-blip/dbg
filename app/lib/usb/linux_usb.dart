import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'flasher_native.dart';
import 'usb.dart';

class LinuxDongles implements UsbDongles {
  LinuxDongles(this._native, {this.devices = '/sys/bus/usb/devices'});

  static const _period = Duration(seconds: 1);
  static const _denied = 13;
  static const _inUse = 16;

  final FlasherNative _native;
  final String devices;

  @override
  Stream<void> get requests => const Stream.empty();

  @override
  Stream<List<UsbDongle>> watch() async* {
    List<UsbDongle>? last;
    for (;;) {
      final found = await find();
      if (last == null || !_same(last, found)) yield last = found;
      await Future<void>.delayed(_period);
    }
  }

  static bool _same(List<UsbDongle> a, List<UsbDongle> b) =>
      a.length == b.length &&
      [
        for (final (index, dongle) in a.indexed) dongle == b[index],
      ].every((same) => same);

  Future<List<UsbDongle>> find() async {
    final found = <UsbDongle>[];
    final root = Directory(devices);
    if (!root.existsSync()) return found;
    await for (final entry in root.list(followLinks: false)) {
      final name = entry.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
      if (name.contains(':')) continue;
      final vendor = await _number('${entry.path}/idVendor');
      final product = await _number('${entry.path}/idProduct');
      if (vendor != UsbDongle.vendor || product == null) continue;
      final mode = UsbDongle.modeOf(product);
      if (mode != null) found.add(UsbDongle(entry.path, mode));
    }
    found.sort((a, b) => a.id.compareTo(b.id));
    return found;
  }

  static Future<int?> _number(String path) async {
    try {
      return int.tryParse((await File(path).readAsString()).trim(), radix: 16);
    } on FileSystemException {
      return null;
    }
  }

  static Future<String?> portOf(String device) async {
    final directory = Directory(device);
    if (!directory.existsSync()) return null;
    await for (final interface in directory.list()) {
      final ports = Directory('${interface.path}/tty');
      if (interface is! Directory || !ports.existsSync()) continue;
      await for (final port in ports.list()) {
        return '/dev/${port.uri.pathSegments.lastWhere((part) => part.isNotEmpty)}';
      }
    }
    return null;
  }

  @override
  Future<UsbPort> open(UsbDongle dongle) async {
    final path = await portOf(dongle.id);
    if (path == null) {
      throw const UsbProblem(
        'The dongle has no serial port',
        'Unplug it and plug it in again.',
      );
    }
    final name = path.toNativeUtf8();
    final port = _native.serialOpen(name.cast());
    malloc.free(name);
    if (port >= 0) return _SerialPort(_native, port);
    throw switch (-port) {
      _denied => UsbProblem(
        'This user may not use $path',
        'On Linux, serial ports belong to a group, usually dialout or '
            'uucp. Add your user to it with '
            '"sudo usermod -aG dialout ${Platform.environment['USER'] ?? r'$USER'}", '
            'then log out and in again.',
      ),
      _inUse => UsbProblem(
        '$path is in use',
        'Close other programs that use this serial port, then try again.',
      ),
      _ => UsbProblem(
        '$path cannot be opened',
        'Unplug the dongle and plug it in again. (Error ${-port})',
      ),
    };
  }
}

class _SerialPort implements UsbPort {
  _SerialPort(this._native, this._port) {
    _timer = Timer.periodic(_period, (_) => _read());
  }

  static const _period = Duration(milliseconds: 2);
  static const _room = 16 * 1024;

  final FlasherNative _native;
  final int _port;
  final _input = StreamController<Uint8List>();
  final Pointer<Uint8> _buffer = malloc<Uint8>(_room);
  late final Timer _timer;
  bool _isClosed = false;

  @override
  Stream<Uint8List> get input => _input.stream;

  void _read() {
    if (_isClosed) return;
    for (;;) {
      final count = _native.serialRead(_port, _buffer, _room);
      if (count == 0) return;
      if (count < 0) {
        _timer.cancel();
        unawaited(_input.close());
        return;
      }
      _input.add(Uint8List.fromList(_buffer.asTypedList(count)));
    }
  }

  @override
  Future<void> write(Uint8List bytes) async {
    if (_isClosed) throw const UsbProblem('The port is closed', '');
    final copy = malloc<Uint8>(bytes.length);
    try {
      copy.asTypedList(bytes.length).setAll(0, bytes);
      if (_native.serialWrite(_port, copy, bytes.length) != bytes.length) {
        throw const UsbProblem('The dongle is gone', '');
      }
    } finally {
      malloc.free(copy);
    }
    _read();
  }

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _timer.cancel();
    _native.serialClose(_port);
    malloc.free(_buffer);
    if (!_input.isClosed) unawaited(_input.close());
  }
}
