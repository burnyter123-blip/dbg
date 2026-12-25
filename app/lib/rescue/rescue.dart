import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../core/backend.dart';

/// One line of a tool of the rescue system: what it is, and its values.
@immutable
class RescueRecord {
  const RescueRecord(this.kind, this.fields);

  factory RescueRecord.parse(String line) => RescueRecord._of(split(line));

  RescueRecord._of(List<String> parts) : this(parts.first, parts.sublist(1));

  final String kind;
  final List<String> fields;

  /// Empty if the line has fewer.
  String operator [](int index) => index < fields.length ? fields[index] : '';

  int number(int index) => int.tryParse(this[index]) ?? 0;

  /// The values are between tabs. In them, tabs, line breaks and backslashes
  /// are escaped.
  static List<String> split(String line) => [
    for (final part in line.split('\t'))
      part.replaceAllMapped(
        RegExp(r'\\(.)'),
        (match) => switch (match[1]) {
          'n' => '\n',
          't' => '\t',
          final other => other!,
        },
      ),
  ];
}

extension RescueRecords on Iterable<RescueRecord> {
  Iterable<RescueRecord> of(String kind) =>
      where((record) => record.kind == kind);

  /// The newest one.
  RescueRecord? newest(String kind) => of(kind).lastOrNull;
}

enum RescueKind {
  score,
  check,
  page,
  files,
  clone,
  repair,
  password;

  /// They write to a disk, so the PC runs only one of them at a time.
  bool get writes =>
      this == files || this == clone || this == repair || this == password;
}

/// A tool that the rescue system offers, as it describes itself.
@immutable
class RescueModule {
  RescueModule(RescueRecord record)
    : id = record[0],
      kind = RescueKind.values.byName(record[1]),
      name = record[2],
      title = record[3],
      icon = record[4],
      startsAlone = record[5] == 'auto',
      startsWhenOpened = record[5] == 'open',
      button = record[6],
      busy = record[7],
      idle = record[8],
      about = record[9];

  final String id;
  final RescueKind kind;
  final String name;
  final String title;

  /// A name of Lucide.
  final String icon;
  final bool startsAlone;
  final bool startsWhenOpened;
  final String button;
  final String busy;
  final String idle;
  final String about;

  /// Next to the name.
  String get hint =>
      title == name ? '${about.split('. ').first.replaceAll('.', '')}.' : title;

  static bool isKnown(RescueRecord record) =>
      record.kind == 'module' &&
      RescueKind.values.any((kind) => kind.name == record[1]);
}

/// Something that runs on the PC, whoever started it: this app, the person at
/// the PC or the assistant.
class RescueJob {
  RescueJob(this.state, this.run, int seconds)
    : _started = DateTime.now().subtract(Duration(seconds: seconds));

  /// `running`, `ended`, `stopped` or `failed`.
  String state;

  /// Grows with every start.
  final int run;
  final records = <RescueRecord>[];
  final DateTime _started;

  bool get isRunning => state == 'running';
  Duration get elapsed => DateTime.now().difference(_started);

  void _add(RescueRecord record) {
    // Of the progress only the newest one matters.
    if (record.kind == 'done' || record.kind == 'progress') {
      records.removeWhere((old) => old.kind == record.kind);
    }
    records.add(record);
  }
}

/// How a check ended, in one line.
class RescueSummary {
  RescueSummary(RescueRecord record)
    : isBad = record.kind == 'summary-fail',
      isWarning = record.kind == 'summary-care',
      text = record[0],
      advice = record[1];

  final bool isBad;
  final bool isWarning;
  final String text;
  final String advice;
}

/// One of the areas that the score is made of, such as the disks.
class RescueArea {
  RescueArea(RescueRecord record)
    : name = record[0],
      size = max(1, record.number(1)).toDouble(),
      state = record[2],
      text = record[3],
      module = record[4],
      cost = record.number(5);

  final String name;

  /// Its share of the ring.
  final double size;

  /// `good`, `care`, `fail` or `unknown`.
  final String state;
  final String text;

  /// The ID of the one that knows more.
  final String module;

  /// The points it takes from 100.
  final int cost;

  bool get isKnown => state != 'unknown';
}

/// The health of the PC as one number. The rescue system calculates it.
class RescueScore {
  RescueScore._(RescueRecord record, List<RescueRecord> all)
    : number = int.tryParse(record[0]),
      state = record[1],
      text = record[2],
      advice = record[3],
      checked = record[4],
      areas = all.of('segment').map(RescueArea.new).toList(),
      hints = all.of('hint').map((hint) => hint[0]).toList();

  static RescueScore? of(List<RescueRecord> records) =>
      switch (records.newest('score')) {
        final record? => RescueScore._(record, records),
        null => null,
      };

  /// Null as long as nothing was checked.
  final int? number;
  final String state;

  /// The worst finding, and what to do about it.
  final String text;
  final String advice;

  /// How much of the PC the number stands for.
  final String checked;
  final List<RescueArea> areas;
  final List<String> hints;
}

enum RescuePhase {
  /// The PC runs its own system.
  none,
  checking,
  ready,

  /// The card holds a rescue system from before the app knew its tools.
  outdated,
  failed,
}

/// The rescue system on the PC: what it offers and what runs there. The PC shows
/// the same modules and jobs on its own screen.
class Rescue extends ChangeNotifier {
  Rescue(this._backend) {
    _backend.events.listen((event) {
      if (event case {
        'event': 'lines',
        'stream': final int stream,
        'lines': final List lines,
      }) {
        lines.cast<String>().forEach(_streams[stream] ?? (_) {});
      }
    });
  }

  static const _host = 'rescue';
  static const _version = '1';

  static const _retry = Duration(seconds: 2);

  final Backend _backend;
  final _streams = <int, void Function(String line)>{};
  int _nextStream = 1;

  /// Of the agent, null without one.
  String? _session;
  PendingCall? _follow;
  Timer? _timer;

  RescuePhase phase = RescuePhase.none;
  String? problem;
  List<RescueModule> modules = const [];

  /// Changes when the PC starts again.
  String boot = '';

  /// The one that the page of a check shows.
  RescueModule? open;

  final _jobs = <String, RescueJob>{};

  /// What the last finished run of a check has found.
  final _results = <String, RescueJob>{};

  /// Results of copies and repairs that the operator has seen.
  final _seen = <String, int>{};

  bool get isReady => phase == RescuePhase.ready;

  Iterable<RescueModule> get checks =>
      modules.where((module) => module.kind == RescueKind.check);

  /// Those with a place of their own next to the checks.
  Iterable<RescueModule> get tools => modules.where(
    (module) =>
        module.kind != RescueKind.check && module.kind != RescueKind.score,
  );

  /// Null for a rescue system from before the score.
  RescueModule? get scoreModule => ofKind(RescueKind.score);

  /// The one before stays while it is counted again.
  RescueScore? get score => switch (scoreModule) {
    final module? => RescueScore.of(result(module)?.records ?? const []),
    null => null,
  };

  RescueModule? module(String id) =>
      modules.where((module) => module.id == id).firstOrNull;

  RescueModule? ofKind(RescueKind kind) =>
      modules.where((module) => module.kind == kind).firstOrNull;

  RescueJob? job(RescueModule module) => _jobs[module.id];

  /// The copy, clone or repair that runs.
  RescueModule? get writing => modules
      .where((module) => module.kind.writes && isRunning(module))
      .firstOrNull;

  bool isRunning(RescueModule module) => job(module)?.isRunning ?? false;

  /// Stays until the next run has ended.
  RescueJob? result(RescueModule module) => _results[module.id];

  RescueSummary? summary(RescueModule module) {
    final record = result(
      module,
    )?.records.where((record) => record.kind.startsWith('summary-')).lastOrNull;
    return record == null ? null : RescueSummary(record);
  }

  /// The first bad result, or the first one to look at.
  RescueSummary? get worst {
    final all = checks.map(summary).nonNulls;
    return all.where((summary) => summary.isBad).firstOrNull ??
        all.where((summary) => summary.isWarning).firstOrNull;
  }

  /// Whether the first results are still to come.
  bool get isLooking => checks.any(
    (module) =>
        module.startsAlone &&
        summary(module) == null &&
        (job(module)?.isRunning ?? true),
  );

  /// The copy or repair that the page shows: one that runs, or one whose result
  /// nobody has put away.
  RescueJob? shown(RescueModule module) {
    final job = _jobs[module.id];
    return job == null || !job.isRunning && _seen[module.id] == job.run
        ? null
        : job;
  }

  void putAway(RescueModule module) {
    if (_jobs[module.id] case final job?) _seen[module.id] = job.run;
    notifyListeners();
  }

  void show(RescueModule module) {
    open = module;
    if (module.startsWhenOpened && _jobs[module.id] == null) {
      unawaited(start(module).then((_) {}, onError: (_) {}));
    }
    notifyListeners();
  }

  /// Called with every change of the connection.
  void agentChanged(AgentInfo? agent) {
    if (agent?.session == _session) return;
    _session = agent?.session;
    _follow?.stop();
    _follow = null;
    _timer?.cancel();
    phase = RescuePhase.none;
    if (agent != null && !agent.isWindows && agent.name == _host) {
      unawaited(look());
    }
  }

  /// Asks the PC for its modules. Nothing is run on other PCs.
  Future<void> look() async {
    final session = _session;
    phase = RescuePhase.checking;
    problem = null;
    notifyListeners();
    try {
      final (:records, :code) = await run(
        'rescue modules && '
        r'''printf 'boot\t%s\n' "$(cat /proc/sys/kernel/random/boot_id)"''',
      );
      if (session != _session) return;
      _take(records, code);
    } on BackendException catch (exception) {
      if (session != _session) return;
      phase = RescuePhase.failed;
      problem = exception.message;
    }
    notifyListeners();
    if (isReady) unawaited(_watch(session));
  }

  void _take(List<RescueRecord> records, int? code) {
    final version = records.firstOrNull;
    // A PC that only has the same name.
    if (code == 127) {
      phase = RescuePhase.none;
    } else if (version?.kind != 'version') {
      phase = RescuePhase.outdated;
    } else if (version![0] != _version) {
      phase = RescuePhase.failed;
      problem =
          'The rescue system on the SD card is newer than this app. Update '
          'the app.';
    } else {
      modules = [
        for (final record in records)
          if (RescueModule.isKnown(record)) RescueModule(record),
      ];
      final boot = records.newest('boot')?[0] ?? '';
      if (boot != this.boot) {
        for (final known in [_jobs, _results, _seen]) {
          known.clear();
        }
        open = null;
      }
      this.boot = boot;
      phase = RescuePhase.ready;
    }
  }

  /// Runs [command] and gives what it printed.
  Future<({List<RescueRecord> records, int? code})> run(String command) async {
    final records = <RescueRecord>[];
    final call = _start(command, (line) {
      if (line.isNotEmpty) records.add(RescueRecord.parse(line));
    });
    final code = await call.result as int?;
    return (records: records, code: code);
  }

  PendingCall _start(
    String command,
    void Function(String line) onLine, {
    bool watch = false,
  }) {
    final stream = _nextStream++;
    _streams[stream] = onLine;
    final call = _backend.request('follow_command', {
      'command': command,
      'stream': stream,
      'watch': watch,
    });
    return PendingCall(
      call.result.whenComplete(() => _streams.remove(stream)),
      call.stop,
    );
  }

  /// Hears of every change on the PC until the agent is gone.
  Future<void> _watch(String? session) async {
    // Everything is told again from the beginning.
    final known = <String>{};
    var isComplete = false;
    final call = _follow = _start('rescue-job follow', watch: true, (line) {
      if (session != _session) return;
      _hear(RescueRecord.split(line), known);
      if (isComplete || line != 'alive') return;
      isComplete = true;
      _startFirstChecks();
    });
    try {
      await call.result;
    } on BackendException {
      // Also the end of the connection.
    }
    if (session != _session || !isReady) return;
    _timer = Timer(_retry, () => unawaited(_watch(session)));
  }

  /// The PC does this by itself, unless it cannot show its interface.
  void _startFirstChecks() {
    for (final module in checks) {
      if (module.startsAlone && _jobs[module.id] == null) {
        unawaited(start(module).then((_) {}, onError: (_) {}));
      }
    }
  }

  void _hear(List<String> parts, Set<String> known) {
    switch (parts) {
      case ['job', final name, final state, final seconds, final run, ...]:
        final number = int.tryParse(run) ?? 0;
        final job = _jobs[name];
        if (job == null || job.run != number || known.add(name)) {
          known.add(name);
          _jobs[name] = RescueJob(state, number, int.tryParse(seconds) ?? 0);
        } else {
          job.state = state;
        }
      case ['out', final name, final run, final kind, ...final fields]
          when '${_jobs[name]?.run}' == run:
        _jobs[name]!._add(RescueRecord(kind, fields));
      default:
        return;
    }
    final job = _jobs[parts[1]]!;
    // Its lines can still follow, and one that was stopped has no result.
    if (job.state == 'ended') _results[parts[1]] = job;
    notifyListeners();
  }

  /// Starts what [module] does. If it runs already, nothing changes.
  Future<void> start(
    RescueModule module, [
    List<String> arguments = const [],
  ]) => _tellJobs(['start', module.id, ...arguments]);

  Future<void> stop(RescueModule module) => _tellJobs(['stop', module.id]);

  /// Opens a network share on the PC. [password] is in no command, and neither
  /// the activity nor the assistant see it.
  Future<void> openShare(String address, String user, String password) =>
      _backend.call('share_open', {
        'address': address,
        'user': user,
        'password': password,
      });

  /// Opens an encrypted disk on the PC with the owner's [key], so its accounts
  /// and files appear. [key] is in no command, and neither the activity nor
  /// the assistant see it.
  Future<void> unlockVolume(String device, String key) =>
      _backend.call('unlock_volume', {'device': device, 'key': key});

  /// Starts the password reset. [password] is in no command, and neither the
  /// activity nor the assistant see it. The job then shows like any other.
  Future<void> resetPassword(String system, String account, String password) =>
      _backend.call('reset_password', {
        'system': system,
        'account': account,
        'password': password,
      });

  Future<void> _tellJobs(List<String> words) async {
    final (:records, :code) = await run(
      ['rescue-job', ...words].map(quote).join(' '),
    );
    final error = records.newest('error');
    if (error != null || code != 0) {
      throw BackendException(
        error?[0] ?? 'The rescue system did not do it (exit code $code).',
      );
    }
    if (words.length > 2 && records.newest('running') != null) {
      throw const BackendException('This already runs on the PC.');
    }
  }

  /// For the shell of the rescue system.
  static String quote(String word) => RegExp(r'^[\w./:=-]+$').hasMatch(word)
      ? word
      : "'${word.replaceAll("'", r"'\''")}'";

  @override
  void dispose() {
    _follow?.stop();
    _timer?.cancel();
    super.dispose();
  }
}
