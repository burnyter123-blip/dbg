import 'package:flutter/foundation.dart';

enum UsbMode { running, network, image, flashing }

class UsbDongle {
  const UsbDongle(this.id, this.mode);

  final String id;
  final UsbMode mode;

  static const vendor = 0x303a;

  static UsbMode? modeOf(int product) => switch (product) {
    0x1001 => UsbMode.flashing,
    0x4007 => UsbMode.running,
    0x4008 => UsbMode.image,
    0x4009 => UsbMode.network,
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is UsbDongle && other.id == id && other.mode == mode;

  @override
  int get hashCode => Object.hash(id, mode);
}

class UsbProblem implements Exception {
  const UsbProblem(this.title, this.message);

  final String title;
  final String message;

  @override
  String toString() => '$title. $message';
}

abstract interface class UsbPort {
  Stream<Uint8List> get input;

  Future<void> write(Uint8List bytes);

  Future<void> close();
}

abstract interface class UsbDongles {
  Stream<void> get requests;

  Stream<List<UsbDongle>> watch();

  Future<UsbPort> open(UsbDongle dongle);
}

Stream<List<UsbDongle>> watchDongles(
  Future<List<UsbDongle>> Function() find,
) async* {
  List<UsbDongle>? last;
  for (;;) {
    final found = await find();
    if (!listEquals(last, found)) yield last = found;
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}
