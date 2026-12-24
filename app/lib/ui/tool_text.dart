import 'dart:convert';

/// The one argument that says what a call does, for a line in a list.
String summarize(String tool, Map<String, Object?> arguments) {
  if (tool == 'screenshot') {
    return switch (arguments) {
      {'area': {'width': final width, 'height': final height}} =>
        'part of the screen, $width × $height',
      {'screen': final screen} => 'screen $screen',
      _ => 'whole screen',
    };
  }
  if (tool == 'pointer') return _summarizePointer(arguments);
  const telling = [
    'command',
    'input',
    'path',
    'remote_path',
    'from',
    'text',
    'id',
    'system',
    'search',
    'user',
    'console',
    'layout',
    'image',
    'session',
  ];
  if (arguments['keys'] case final List keys) return keys.join('+');
  if (arguments['mouse'] case final Map mouse) return jsonEncode(mouse);
  for (final key in telling) {
    if (arguments[key] case final value? when '$value'.isNotEmpty) {
      return '$value'.trim().split('\n').first;
    }
  }
  return '';
}

String _summarizePointer(Map<String, Object?> arguments) {
  final action = '${arguments['action']}'.replaceAll('_', ' ');
  final place = '${arguments['x']}, ${arguments['y']}';
  return switch (arguments) {
    {'action': 'drag'} =>
      'drag from $place to ${arguments['to_x']}, ${arguments['to_y']}',
    {'action': 'scroll', 'wheel': final int steps} =>
      'scroll ${steps < 0 ? 'down' : 'up'} ${steps.abs()} at $place',
    {'action': 'move'} => 'move to $place',
    _ => '$action at $place',
  };
}

/// All arguments, one per line, long texts as they are.
String describeArguments(Map<String, Object?> arguments) => [
  for (final MapEntry(:key, :value) in arguments.entries)
    '$key: ${value is String ? value : jsonEncode(value)}',
].join('\n');

/// What a call does as a sentence: words, and what they are about.
({String words, String object}) describeStep(
  String tool,
  Map<String, Object?> arguments, {
  bool isRunning = false,
}) {
  String text(String key) => '${arguments[key] ?? ''}'.trim().split('\n').first;
  String now(String running, String done) => isRunning ? running : done;
  return switch (tool) {
    'run_command' => (words: now('Running', 'Ran'), object: text('command')),
    'screenshot' => (
      words: now('Taking a screenshot', 'Took a screenshot'),
      object: arguments.isEmpty ? '' : summarize(tool, arguments),
    ),
    'pointer' => (words: 'Mouse:', object: summarize(tool, arguments)),
    'file_read' => (words: now('Reading', 'Read'), object: text('path')),
    'file_write' => (words: now('Writing', 'Wrote'), object: text('path')),
    'file_edit' => (words: now('Editing', 'Edited'), object: text('path')),
    'file_list' => (words: now('Listing', 'Listed'), object: text('path')),
    'file_stat' => (words: now('Checking', 'Checked'), object: text('path')),
    'file_delete' => (words: now('Deleting', 'Deleted'), object: text('path')),
    'file_mkdir' => (
      words: now('Creating the folder', 'Created the folder'),
      object: text('path'),
    ),
    'file_move' => (words: now('Moving', 'Moved'), object: text('from')),
    'upload' => (
      words: now('Uploading', 'Uploaded'),
      object: text('remote_path'),
    ),
    'download' => (
      words: now('Downloading', 'Downloaded'),
      object: text('remote_path'),
    ),
    'inject_hid' => (
      words: now('Typing', 'Typed'),
      object: summarize(tool, arguments),
    ),
    'fire_payload' => (
      words: now('Starting the agent', 'Started the agent'),
      object: '',
    ),
    'console_open' => (
      words: now('Opening the console', 'Opened the console'),
      object: text('console'),
    ),
    'console_clear' => (words: 'Cleared the line on the console', object: ''),
    'console_sign_in' => (
      words: now('Signing in on the console as', 'Signed in on the console as'),
      object: text('user'),
    ),
    'console_password' => (
      words: now('Typing the password again', 'Typed the password again'),
      object: '',
    ),
    'share_open' => (
      words: now('Opening the share', 'Opened the share'),
      object: text('address'),
    ),
    'type_steps' => (
      words: now('Typing an action', 'Typed an action'),
      object: '',
    ),
    'set_layout' => (words: 'Keyboard layout:', object: text('layout')),
    'set_msc_image' => (words: 'Drive:', object: text('image')),
    'session_open' => (
      words: now('Opening', 'Opened'),
      object: text('shell').isEmpty ? 'a shell' : text('shell'),
    ),
    'session_send' => (
      words: now('Sending', 'Sent'),
      object: text('input').isEmpty ? 'a key' : text('input'),
    ),
    'session_read' => (words: 'Read the shell', object: ''),
    'session_close' => (words: 'Closed the shell', object: ''),
    'get_status' => (words: 'Asked for the state of the dongle', object: ''),
    'list_payloads' => (
      words: 'Asked how to start the agent',
      object: text('search'),
    ),
    'list_clients' => (words: 'Asked for the PC', object: ''),
    _ => (words: tool, object: summarize(tool, arguments)),
  };
}
