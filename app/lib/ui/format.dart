/// As the rescue system on the PC writes it, in steps of 1000.
String formatDiskSize(int bytes) {
  if (bytes < 1000) return '$bytes B';
  var value = bytes / 1000;
  for (final unit in ['KB', 'MB', 'GB']) {
    if (value < 999.5) return '${_short(value)} $unit';
    value /= 1000;
  }
  return '${_short(value)} TB';
}

String formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  var value = bytes / 1024;
  for (final unit in ['KB', 'MB', 'GB']) {
    if (value < 1024) return '${_short(value)} $unit';
    value /= 1024;
  }
  return '${_short(value)} TB';
}

/// One decimal where it matters.
String _short(double value) => value < 10 && (value * 10).round() % 10 != 0
    ? value.toStringAsFixed(1)
    : '${value.round()}';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _two(int number) => number.toString().padLeft(2, '0');

String formatTime(DateTime time) =>
    '${_two(time.hour)}:${_two(time.minute)}:${_two(time.second)}';

String formatDate(DateTime time) =>
    '${time.day} ${_months[time.month - 1]} ${time.year}';

/// Without the year if it is this one.
String formatDay(DateTime time) => time.year == DateTime.now().year
    ? '${time.day} ${_months[time.month - 1]}'
    : formatDate(time);

String formatDateTime(DateTime time) =>
    '${formatDate(time)}, ${_two(time.hour)}:${_two(time.minute)}';

/// The time if it is today, otherwise the day.
String formatWhen(DateTime time) {
  final now = DateTime.now();
  final isToday =
      time.year == now.year && time.month == now.month && time.day == now.day;
  return isToday ? '${_two(time.hour)}:${_two(time.minute)}' : formatDay(time);
}

String formatAgo(Duration ago) => switch (ago) {
  Duration(inMinutes: < 1) => 'just now',
  Duration(inMinutes: 1) => '1 minute ago',
  Duration(inHours: < 1) => '${ago.inMinutes} minutes ago',
  Duration(inHours: 1) => '1 hour ago',
  _ => '${ago.inHours} hours ago',
};

String formatDuration(Duration duration) => duration.inSeconds < 1
    ? '${duration.inMilliseconds} ms'
    : '${(duration.inMilliseconds / 1000).toStringAsFixed(1)} s';

/// Of something that still runs.
String formatSeconds(Duration duration) => duration.inSeconds < 60
    ? '${duration.inSeconds} s'
    : '${duration.inMinutes} min ${duration.inSeconds % 60} s';

/// The names people know, for the programs the agent reports.
String shellName(String shell) => switch (shell) {
  'powershell' => 'PowerShell',
  'pwsh' => 'PowerShell 7',
  'cmd' => 'Command Prompt',
  _ => shell,
};
