enum NetworkState { off, idle, joining, online, failed }

class NetworkStatus {
  const NetworkStatus({
    required this.isEnabled,
    required this.state,
    required this.ssid,
    required this.signal,
    required this.problem,
    required this.uplink,
    required this.address,
    required this.prefix,
    required this.handsOutAddresses,
    required this.dns,
    required this.saved,
  });

  factory NetworkStatus.fromJson(Map<String, Object?> json) => NetworkStatus(
    isEnabled: json['enabled'] as bool,
    state: NetworkState.values.byName(json['state'] as String),
    ssid: json['ssid'] as String?,
    signal: json['signal'] as int?,
    problem: json['problem'] as String?,
    uplink: json['uplink'] as String?,
    address: json['address'] as String,
    prefix: json['prefix'] as int,
    handsOutAddresses: json['dhcp'] as bool,
    dns: json['dns'] as String,
    saved: (json['saved'] as List).cast<String>(),
  );

  final bool isEnabled;
  final NetworkState state;
  final String? ssid;
  final int? signal;
  final String? problem;
  final String? uplink;
  final String address;
  final int prefix;
  final bool handsOutAddresses;
  final String dns;
  final List<String> saved;

  String get summary => switch (state) {
    NetworkState.off => 'Off',
    NetworkState.idle => 'On, without Wi-Fi',
    NetworkState.joining => 'Joining ${ssid ?? 'a Wi-Fi'}',
    NetworkState.online => 'Through ${ssid ?? 'a Wi-Fi'}',
    NetworkState.failed => 'On, without Wi-Fi',
  };
}

class WifiNetwork {
  const WifiNetwork({
    required this.ssid,
    required this.signal,
    required this.isSecured,
    required this.isSaved,
  });

  factory WifiNetwork.fromJson(Map<String, Object?> json) => WifiNetwork(
    ssid: json['ssid'] as String,
    signal: json['signal'] as int,
    isSecured: json['secured'] as bool,
    isSaved: json['saved'] as bool,
  );

  final String ssid;
  final int signal;
  final bool isSecured;
  final bool isSaved;
}

int signalBars(int signal) => switch (signal) {
  >= -55 => 4,
  >= -67 => 3,
  >= -78 => 2,
  _ => 1,
};

String signalWords(int signal) => switch (signalBars(signal)) {
  4 => 'Strong',
  3 => 'Good',
  2 => 'Weak',
  _ => 'Very weak',
};

const smallestPrefix = 8;
const largestPrefix = 30;

int? _addressNumber(String text) {
  final parts = text.split('.');
  if (parts.length != 4) return null;
  var number = 0;
  for (final part in parts) {
    if (!RegExp(r'^\d{1,3}$').hasMatch(part)) return null;
    final byte = int.parse(part);
    if (byte > 255) return null;
    number = number << 8 | byte;
  }
  return number;
}

String? checkPrefix(String text) {
  final prefix = int.tryParse(text);
  return prefix != null && prefix >= smallestPrefix && prefix <= largestPrefix
      ? null
      : 'A number from $smallestPrefix to $largestPrefix. 24 means that the '
            'first three numbers of the address name the network.';
}

String? checkAddress(String text, int prefix) {
  final number = _addressNumber(text);
  if (number == null) return 'Four numbers with dots, such as 10.87.162.1.';
  final hosts = (1 << (32 - prefix)) - 1;
  final host = number & hosts;
  return host == 0 || host == hosts
      ? 'This address stands for the whole network. Choose another, such as '
            'one that ends in 1.'
      : null;
}

String? checkDns(String text) => text.isEmpty || _addressNumber(text) != null
    ? null
    : 'Four numbers with dots, such as 9.9.9.9, or nothing.';

String addressRange(String address, int prefix) {
  final number = _addressNumber(address);
  if (number == null) return '';
  final hosts = (1 << (32 - prefix)) - 1;
  String text(int number) => [
    for (final shift in [24, 16, 8, 0]) number >> shift & 255,
  ].join('.');
  final first = (number & ~hosts & 0xffffffff) + 1;
  return '${text(first)} to ${text(first + hosts - 2)}';
}
