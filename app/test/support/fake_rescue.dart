import 'dart:async';
import 'dart:io';

import 'package:rdbg_app/core/backend.dart';

import 'fake_backend.dart';

const rescueAgent = {
  'name': 'rescue',
  'os': 'linux',
  'os_version': 'Rescue system',
  'arch': 'x86_64',
  'user': 'root',
  'elevated': true,
  'shells': ['bash'],
  'agent_version': '0.1.0',
  'session': 'rescue-one',
};

/// The output of a command, recorded in rescue/.
List<String> rescueSample(String name) =>
    File('test/support/rescue/$name.txt').readAsLinesSync();

/// A PC with the rescue system. It answers the commands of the app from the
/// samples, and says in [commands] what it was asked.
class FakeRescue {
  FakeRescue(this.backend) {
    backend.answers['follow_command'] = _answer;
  }

  final FakeBackend backend;
  final commands = <String>[];

  /// What `rescue-job follow` tells at first.
  List<String> state = const ['alive'];

  /// Answers other than the usual ones: the lines and the exit code.
  final answers = <String, (List<String>, int)>{};

  int? _watcher;
  Completer<Object?>? _watching;

  Iterable<String> get started =>
      commands.where((command) => command.startsWith('rescue-job start'));

  Future<Object?> _answer(Map<String, Object?> params) async {
    final command = params['command']! as String;
    final stream = params['stream']! as int;
    commands.add(command);
    await null;
    if (command.startsWith('rescue-job follow')) {
      _watcher = stream;
      _send(stream, state);
      return (_watching = Completer<Object?>()).future;
    }
    final (lines, code) =
        answers.entries
            .where((entry) => command.startsWith(entry.key))
            .map((entry) => entry.value)
            .firstOrNull ??
        _usualOfAll(command);
    _send(stream, lines);
    return code;
  }

  static (List<String>, int) _usualOfAll(String commands) =>
      ([for (final command in commands.split('; ')) ..._usual(command).$1], 0);

  static (List<String>, int) _usual(String command) =>
      switch (command.split(' ').take(2).join(' ')) {
        'rescue modules' => ([...rescueSample('modules'), 'boot\tone'], 0),
        'rescue-files volumes' => (rescueSample('files-volumes'), 0),
        'rescue-files open' => (rescueSample('files-open'), 0),
        'rescue-files targets' => (rescueSample('files-targets'), 0),
        'rescue-copy --list' => (rescueSample('copy-list'), 0),
        'rescue-share list' => (rescueSample('share-list'), 0),
        'rescue-clone sources' => (rescueSample('clone-sources'), 0),
        'rescue-clone targets' => (rescueSample('clone-targets'), 0),
        'rescue-clone plan' => (
          rescueSample(
            command.contains('.img')
                ? 'clone-plan-image'
                : command.contains('keep-size')
                ? 'clone-plan-options'
                : 'clone-plan',
          ),
          0,
        ),
        'rescue-repair find' => (rescueSample('repair-find'), 0),
        'rescue-repair plan' => (rescueSample('repair-plan-uefi'), 0),
        'rescue-job start' => (rescueSample('start-started'), 0),
        _ => (const [], 0),
      };

  void _send(int stream, List<String> lines) =>
      backend.emit({'event': 'lines', 'stream': stream, 'lines': lines});

  /// What `rescue-job follow` tells next.
  void tell(List<String> lines) => _send(_watcher!, lines);

  void loseLink() {
    backend.emit({'event': 'agent', 'agent': null});
    _watching?.completeError(const BackendException('The agent is gone.'));
    _watching = null;
  }
}
