import 'dart:typed_data';

enum UsbMode { running, flashing, card }

class UsbDongle {
  const UsbDongle(this.id, this.mode);

  final String id;
  final UsbMode mode;

  static const vendor = 0x303a;

  static UsbMode? modeOf(int product) => switch (product) {
    0x1001 => UsbMode.flashing,
    0x4012 => UsbMode.card,
    0x4007 || 0x4008 || 0x4009 => UsbMode.running,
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
