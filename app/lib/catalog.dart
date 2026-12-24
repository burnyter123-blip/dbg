/// The systems a PC can run, as the core lists them in its `catalog.json`.
class Catalog {
  const Catalog(this.families, this.systems);

  factory Catalog.fromJson(Map<String, Object?> json) {
    List<Map<String, Object?>> entries(String key) =>
        (json[key] as List).cast<Map<String, Object?>>();
    final desktops = {
      for (final entry in entries('desktops'))
        entry['id'] as String: Desktop.fromJson(entry),
    };
    return Catalog(
      {
        for (final entry in entries('families'))
          entry['id'] as String: entry['name'] as String,
      },
      [
        for (final entry in entries('systems'))
          PcSystem.fromJson(entry, desktops),
      ],
    );
  }

  /// The names by id, in their order.
  final Map<String, String> families;
  final List<PcSystem> systems;

  PcSystem? find(String id) {
    for (final system in systems) {
      if (system.id == id) return system;
    }
    return null;
  }

  /// Every word has to occur. Names that begin with it come first.
  List<PcSystem> search(String text) {
    final words = text.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((word) => word.isEmpty);
    if (words.isEmpty) return const [];
    final found = [
      for (final system in systems)
        if (words.every(system._words.contains)) system,
    ];
    bool isDirect(PcSystem system) =>
        system.name.toLowerCase().startsWith(words.first);
    return [
      ...found.where(isDirect),
      ...found.where((system) => !isDirect(system)),
    ];
  }
}

/// How the agent is started: the keys that open a place for the command.
class Desktop {
  const Desktop(this.id, this.name, this.keys, this.command, this.note);

  factory Desktop.fromJson(Map<String, Object?> json) => Desktop(
    json['id'] as String,
    json['name'] as String,
    (json['keys'] as List?)?.cast<String>() ?? const [],
    json['command'] as String,
    json['note'] as String?,
  );

  final String id;
  final String name;
  final List<String> keys;
  final String command;
  final String? note;

  /// The dongle does the same on both.
  bool startsLike(Desktop other) =>
      command == other.command && keys.join('+') == other.keys.join('+');
}

class PcSystem {
  PcSystem({
    required this.id,
    required this.name,
    required this.os,
    required this.family,
    required this.desktops,
    required this.logo,
    required this.note,
    required this.isCommon,
    required List<String> search,
  }) : _words = [
         id,
         name,
         ...search,
         for (final desktop in desktops) desktop.name,
       ].join(' ').toLowerCase();

  factory PcSystem.fromJson(
    Map<String, Object?> json,
    Map<String, Desktop> desktops,
  ) => PcSystem(
    id: json['id'] as String,
    name: json['name'] as String,
    os: json['os'] as String,
    family: json['family'] as String,
    desktops: [
      for (final id in (json['desktops'] as List).cast<String>()) desktops[id]!,
    ],
    logo: json['logo'] as String?,
    note: json['note'] as String?,
    isCommon: json['common'] as bool? ?? false,
    search: (json['search'] as List).cast<String>(),
  );

  final String id;
  final String name;
  final String os;
  final String family;

  /// The usual one first.
  final List<Desktop> desktops;
  final String? logo;
  final String? note;
  final bool isCommon;
  final String _words;

  bool get isWindows => os == 'windows';

  /// Somebody has to sign in on a text console first.
  bool get needsSignIn => desktops.first.id == 'console';

  /// Only then the operator has to know the desktop of the PC.
  bool get asksForDesktop =>
      desktops.any((desktop) => !desktop.startsLike(desktops.first));

  String get desktopNames => desktops.map((desktop) => desktop.name).join(', ');
}

/// What the operator says the PC runs.
class PcChoice {
  const PcChoice(this.system, this.desktop);

  final PcSystem system;

  /// Null where all desktops of the system start in the same way.
  final Desktop? desktop;

  Desktop get start => desktop ?? system.desktops.first;

  /// Below the name of the system.
  String get detail => system.isWindows || system.needsSignIn
      ? ''
      : desktop?.name ?? system.desktopNames;
}
