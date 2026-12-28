class Catalog {
  const Catalog(this.keyboards, this.families, this.systems);

  factory Catalog.fromJson(Map<String, Object?> json) {
    List<Map<String, Object?>> entries(String key) =>
        (json[key] as List).cast<Map<String, Object?>>();
    final desktops = {
      for (final entry in entries('desktops'))
        entry['id'] as String: Desktop.fromJson(entry),
    };
    return Catalog(
      [for (final entry in entries('keyboards')) KeyboardLayout.fromJson(entry)]
        ..sort((a, b) => a.name.compareTo(b.name)),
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

  final List<KeyboardLayout> keyboards;
  final Map<String, String> families;
  final List<PcSystem> systems;

  PcSystem? find(String id) =>
      systems.where((system) => system.id == id).firstOrNull;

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

class KeyboardLayout {
  KeyboardLayout.fromJson(Map<String, Object?> json)
    : id = json['id'] as String,
      name = json['name'] as String,
      about = json['about'] as String,
      _search = (json['search'] as List).cast<String>();

  final String id;
  final String name;
  final String about;
  final List<String> _search;
  late final _words = [id, name, about, ..._search].join(' ').toLowerCase();

  bool matches(String text) =>
      text.toLowerCase().split(RegExp(r'\s+')).every(_words.contains);
}

class Desktop {
  Desktop.fromJson(Map<String, Object?> json)
    : id = json['id'] as String,
      name = json['name'] as String,
      keys = (json['keys'] as List?)?.cast<String>() ?? const [],
      command = json['command'] as String,
      note = json['note'] as String?;

  final String id;
  final String name;
  final List<String> keys;
  final String command;
  final String? note;

  bool startsLike(Desktop other) =>
      command == other.command && keys.join('+') == other.keys.join('+');
}

class PcSystem {
  PcSystem.fromJson(Map<String, Object?> json, Map<String, Desktop> desktops)
    : id = json['id'] as String,
      name = json['name'] as String,
      os = json['os'] as String,
      family = json['family'] as String,
      desktops = [
        for (final id in (json['desktops'] as List).cast<String>())
          desktops[id]!,
      ],
      logo = json['logo'] as String?,
      note = json['note'] as String?,
      isCommon = json['common'] as bool? ?? false,
      _search = (json['search'] as List).cast<String>();

  final String id;
  final String name;
  final String os;
  final String family;

  final List<Desktop> desktops;
  final String? logo;
  final String? note;
  final bool isCommon;
  final List<String> _search;
  late final _words = [
    id,
    name,
    ..._search,
    for (final desktop in desktops) desktop.name,
  ].join(' ').toLowerCase();

  bool get isWindows => os == 'windows';

  bool get needsSignIn => desktops.first.id == 'console';

  bool get asksForDesktop =>
      desktops.any((desktop) => !desktop.startsLike(desktops.first));

  String get desktopNames => desktops.map((desktop) => desktop.name).join(', ');
}

class PcChoice {
  const PcChoice(this.system, this.desktop);

  final PcSystem system;

  final Desktop? desktop;

  String get detail => system.isWindows || system.needsSignIn
      ? ''
      : desktop?.name ?? system.desktopNames;
}
