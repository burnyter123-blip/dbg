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
    'os',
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
