import 'dart:convert';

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

String describeArguments(Map<String, Object?> arguments) => [
  for (final MapEntry(:key, :value) in arguments.entries)
    '$key: ${value is String ? value : jsonEncode(value)}',
].join('\n');

const _steps = {
  'run_command': ('Running', 'Ran', 'command'),
  'file_read': ('Reading', 'Read', 'path'),
  'file_write': ('Writing', 'Wrote', 'path'),
  'file_edit': ('Editing', 'Edited', 'path'),
  'file_list': ('Listing', 'Listed', 'path'),
  'file_stat': ('Checking', 'Checked', 'path'),
  'file_delete': ('Deleting', 'Deleted', 'path'),
  'file_mkdir': ('Creating the folder', 'Created the folder', 'path'),
  'file_move': ('Moving', 'Moved', 'from'),
  'upload': ('Uploading', 'Uploaded', 'remote_path'),
  'download': ('Downloading', 'Downloaded', 'remote_path'),
  'fire_payload': ('Starting the agent', 'Started the agent', null),
  'console_open': ('Opening the console', 'Opened the console', 'console'),
  'console_sign_in': (
    'Signing in on the console as',
    'Signed in on the console as',
    'user',
  ),
  'console_password': (
    'Typing the password again',
    'Typed the password again',
    null,
  ),
  'share_open': ('Opening the share', 'Opened the share', 'address'),
  'type_steps': ('Typing an action', 'Typed an action', null),
  'session_open': ('Opening', 'Opened', 'shell'),
  'session_send': ('Sending', 'Sent', 'input'),
};

const _requests = {
  'list_images': ('Asked for the images on the SD card', null),
  'session_read': ('Read the shell', null),
  'session_close': ('Closed the shell', null),
  'get_status': ('Asked for the state of the dongle', null),
  'list_payloads': ('Asked how to start the agent', 'search'),
  'list_clients': ('Asked for the PC', null),
  'set_layout': ('Keyboard layout:', 'layout'),
};

const _unnamed = {'session_open': 'a shell', 'session_send': 'a key'};

({String words, String object}) describeStep(
  String tool,
  Map<String, Object?> arguments, {
  bool isRunning = false,
}) {
  String text(String? key) =>
      '${arguments[key] ?? ''}'.trim().split('\n').first;
  if (_steps[tool] case (final running, final done, final key)?) {
    final object = text(key);
    return (
      words: isRunning ? running : done,
      object: object.isEmpty ? _unnamed[tool] ?? '' : object,
    );
  }
  if (_requests[tool] case (final words, final key)?) {
    return (words: words, object: text(key));
  }
  return switch (tool) {
    'screenshot' => (
      words: isRunning ? 'Taking a screenshot' : 'Took a screenshot',
      object: arguments.isEmpty ? '' : summarize(tool, arguments),
    ),
    'pointer' => (words: 'Mouse:', object: summarize(tool, arguments)),
    'inject_hid' => (
      words: isRunning ? 'Typing' : 'Typed',
      object: summarize(tool, arguments),
    ),
    'set_msc_image' => (
      words: switch (text('as')) {
        'disc' => 'DVD drive:',
        'disk' => 'USB stick:',
        _ => 'Drive:',
      },
      object: text('image'),
    ),
    _ => (words: tool, object: summarize(tool, arguments)),
  };
}
