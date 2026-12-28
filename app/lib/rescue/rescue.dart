import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../core/backend.dart';

@immutable
class RescueRecord {
  const RescueRecord(this.kind, this.fields);

  factory RescueRecord.parse(String line) {
    final [kind, ...fields] = split(line);
    return RescueRecord(kind, fields);
  }

  final String kind;
  final List<String> fields;

  String operator [](int index) => index < fields.length ? fields[index] : '';

  int number(int index) => int.tryParse(this[index]) ?? 0;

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

  RescueRecord? newest(String kind) => of(kind).lastOrNull;

  List<String> texts(String kind) => [for (final record in of(kind)) record[0]];
}

class RescueLoading {
  const RescueLoading(this.words, this.part, this.seconds, this.isWaiting);

  static RescueLoading? of(List<String> fields) => switch (fields) {
    [_, final state, final percent, final seconds, final words] =>
      RescueLoading(
        words,
        (int.tryParse(percent) ?? 0) / 100,
        int.tryParse(seconds) ?? 0,
        state == 'waiting',
      ),
    _ => null,
  };

  final String words;
  final double part;
  final int seconds;
  final bool isWaiting;
}

enum RescueKind {
  score,
  check,
  page,
  files,
  clone,
  recover,
  repair,
  password,
  stress,
  erase;

  bool get writes => !const {score, check, page}.contains(this);
}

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

  final String icon;
  final bool startsAlone;
  final bool startsWhenOpened;
  final String button;
  final String busy;
  final String idle;
  final String about;

  String get hint =>
      title == name ? '${about.split('. ').first.replaceAll('.', '')}.' : title;

  static bool isKnown(RescueRecord record) =>
      record.kind == 'module' &&
      RescueKind.values.any((kind) => kind.name == record[1]);
}

class RescueJob {
  RescueJob(this.state, this.run, int seconds)
    : _started = DateTime.now().subtract(Duration(seconds: seconds));

  String state;

  final int run;
  final records = <RescueRecord>[];
  final DateTime _started;

  static const _onlyTheNewestCounts = {
    'done',
    'progress',
    'counts',
    'now',
    'faults',
  };

  bool get isRunning => state == 'running';
  bool get isFinal =>
      records
          .where((record) => const {'final', 'unfinal'}.contains(record.kind))
          .lastOrNull
          ?.kind ==
      'final';
  Duration get elapsed => DateTime.now().difference(_started);

  void _add(RescueRecord record) {
    if (_onlyTheNewestCounts.contains(record.kind)) {
      records.removeWhere((old) => old.kind == record.kind);
    }
    records.add(record);
  }
}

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

class RescueArea {
  RescueArea(RescueRecord record)
    : name = record[0],
      size = max(1, record.number(1)).toDouble(),
      state = record[2],
      text = record[3],
      module = record[4],
      cost = record.number(5);

  final String name;

  final double size;

  final String state;
  final String text;

  final String module;

  final int cost;

  bool get isKnown => state != 'unknown';
}

class RescueScore {
  RescueScore._(RescueRecord record, List<RescueRecord> all)
    : number = int.tryParse(record[0]),
      state = record[1],
      text = record[2],
      advice = record[3],
      checked = record[4],
      areas = all.of('segment').map(RescueArea.new).toList(),
      hints = all.texts('hint');

  static RescueScore? of(List<RescueRecord> records) =>
      switch (records.newest('score')) {
        final record? => RescueScore._(record, records),
        null => null,
      };

  final int? number;
  final String state;

  final String text;
  final String advice;

  final String checked;
  final List<RescueArea> areas;
  final List<String> hints;
}

enum RescuePhase { none, checking, ready, failed }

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

  String? _session;
  PendingCall? _follow;
  Timer? _timer;

  RescuePhase phase = RescuePhase.none;
  String? problem;
  List<RescueModule> modules = const [];

  String boot = '';

  RescueModule? open;

  RescueLoading? loading;

  RescueRecord? wantedVolume;

  RescueJob? _cutTest;

  final _jobs = <String, RescueJob>{};

  final _results = <String, RescueJob>{};

  final _seen = <String, int>{};

  bool get isReady => phase == RescuePhase.ready;

  Iterable<RescueModule> get checks =>
      modules.where((module) => module.kind == RescueKind.check);

  Iterable<RescueModule> get tools => modules.where(
    (module) =>
        module.kind != RescueKind.check && module.kind != RescueKind.score,
  );

  RescueModule get scoreModule => ofKind(RescueKind.score)!;

  RescueScore? get score =>
      RescueScore.of(result(scoreModule)?.records ?? const []);

  RescueModule? module(String id) =>
      modules.where((module) => module.id == id).firstOrNull;

  RescueModule? ofKind(RescueKind kind) =>
      modules.where((module) => module.kind == kind).firstOrNull;

  RescueJob? job(RescueModule module) => _jobs[module.id];

  RescueModule? get writing => modules
      .where((module) => module.kind.writes && isRunning(module))
      .firstOrNull;

  bool isRunning(RescueModule module) => job(module)?.isRunning ?? false;

  RescueJob? get cutTest => isReady ? _cutTest : _runningTest ?? _cutTest;

  RescueJob? get _runningTest => switch (ofKind(RescueKind.stress)) {
    final module? when isRunning(module) => job(module),
    _ => null,
  };

  void forgetCutTest() {
    _cutTest = null;
    notifyListeners();
  }

  RescueJob? result(RescueModule module) => _results[module.id];

  RescueSummary? summary(RescueModule module) {
    final record = result(
      module,
    )?.records.where((record) => record.kind.startsWith('summary-')).lastOrNull;
    return record == null ? null : RescueSummary(record);
  }

  RescueSummary? get worst {
    final all = checks.map(summary).nonNulls;
    return all.where((summary) => summary.isBad).firstOrNull ??
        all.where((summary) => summary.isWarning).firstOrNull;
  }

  bool get isLooking => checks.any(
    (module) =>
        module.startsAlone &&
        summary(module) == null &&
        (job(module)?.isRunning ?? true),
  );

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

  void openVolume(RescueRecord volume) {
    wantedVolume = volume;
    notifyListeners();
  }

  void show(RescueModule module) {
    open = module;
    if (module.startsWhenOpened && _jobs[module.id] == null) {
      unawaited(start(module).then((_) {}, onError: (_) {}));
    }
    notifyListeners();
  }

  void agentChanged(AgentInfo? agent) {
    if (agent?.session == _session) return;
    _session = agent?.session;
    _follow?.stop();
    _follow = null;
    _timer?.cancel();
    phase = RescuePhase.none;
    loading = null;
    if (agent != null && !agent.isWindows && agent.name == _host) {
      unawaited(look());
    }
  }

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
    if (code == 127) {
      phase = RescuePhase.none;
    } else if (version?.kind != 'version' || version![0] != _version) {
      phase = RescuePhase.failed;
      problem =
          'The rescue system on the SD card is newer than this app. Update '
          'the app.';
    } else {
      final cutTest = _runningTest;
      modules = [
        for (final record in records)
          if (RescueModule.isKnown(record)) RescueModule(record),
      ];
      final boot = records.newest('boot')?[0] ?? '';
      if (boot != this.boot) {
        _cutTest = cutTest ?? _cutTest;
        for (final known in [_jobs, _results, _seen]) {
          known.clear();
        }
        open = null;
      }
      this.boot = boot;
      phase = RescuePhase.ready;
    }
  }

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

  Future<void> _watch(String? session) async {
    final known = <String>{};
    var isComplete = false;
    loading = null;
    final call = _follow = _start('rescue-job follow', watch: true, (line) {
      if (session != _session) return;
      _hear(RescueRecord.split(line), known);
      if (isComplete || line != 'alive') return;
      isComplete = true;
      _startFirstChecks();
    });
    try {
      await call.result;
    } on BackendException catch (_) {}
    if (session != _session || !isReady) return;
    _timer = Timer(_retry, () => unawaited(_watch(session)));
  }

  void _startFirstChecks() {
    for (final module in checks) {
      if (module.startsAlone && _jobs[module.id] == null) {
        unawaited(start(module).then((_) {}, onError: (_) {}));
      }
    }
  }

  void _hear(List<String> parts, Set<String> known) {
    switch (parts) {
      case ['loading', ...final fields]:
        loading = RescueLoading.of(fields);
        notifyListeners();
        return;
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
    if (job.state == 'ended') _results[parts[1]] = job;
    notifyListeners();
  }

  Future<void> start(
    RescueModule module, [
    List<String> arguments = const [],
  ]) => _tellJobs(['start', module.id, ...arguments]);

  Future<void> stop(RescueModule module) => _tellJobs(['stop', module.id]);

  Future<void> openShare(String address, String user, String password) =>
      _backend.call('share_open', {
        'address': address,
        'user': user,
        'password': password,
      });

  Future<void> unlockVolume(String device, String key) =>
      _backend.call('unlock_volume', {'device': device, 'key': key});

  Future<void> resetPassword(String system, String account, String password) =>
      _backend.call('reset_password', {
        'system': system,
        'account': account,
        'password': password,
      });

  Future<void> _tellJobs(List<String> words) async {
    final (:records, :code) = await run(command(['rescue-job', ...words]));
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

  static String command(List<String> words) => words.map(quote).join(' ');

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
