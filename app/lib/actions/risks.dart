import 'action.dart';
import 'keys.dart';

final _signs = [
  (
    RegExp(
      r'mppreference|disableantispyware|disablerealtimemonitoring|'
      r'\bamsi|netsh\s+advfirewall\s+set.*off',
      caseSensitive: false,
    ),
    'It changes or turns off the protection of Windows.',
  ),
  (
    RegExp(
      r'discord(app)?\.com/api/webhooks|api\.telegram\.org|'
      r'api\.dropboxapi|webhook\.site|\bupload-?discord|\bdropbox-upload',
      caseSensitive: false,
    ),
    'It sends data from the PC to someone over the internet.',
  ),
  (
    RegExp(
      r'key=clear|login data|logins\.json|cookies\.sqlite|\blsass\b|'
      r'mimikatz|\bsam\b.*\breg save\b|reg save.*\bsam\b|getasynckeystate|'
      r'promptforcredential|get-credential',
      caseSensitive: false,
    ),
    'It reads passwords, cookies or keystrokes.',
  ),
  (
    RegExp(r'-w(in(dowstyle)?)?\s+h(idden)?\b', caseSensitive: false),
    'It works in a hidden window, so nobody at the PC sees it.',
  ),
  (
    RegExp(
      r'\b(iex|invoke-expression)\b|\|\s*(sudo\s+)?(ba)?sh\b',
      caseSensitive: false,
    ),
    'It runs code that it gets from somewhere else, which is not shown here.',
  ),
  (
    RegExp(
      r'currentversion\\run|schtasks.*/create|register-scheduledtask|'
      r'crontab|start menu\\programs\\startup|shell:startup',
      caseSensitive: false,
    ),
    'It stays on the PC and starts again by itself.',
  ),
];

/// What the operator should know before an action that comes from someone else
/// runs. Only a hint: it finds the usual signs, not everything.
List<String> risksOf(PcAction action) {
  final text = [
    for (final step in action.steps)
      switch (step) {
        RunStep(:final script) => script,
        TypeStep(:final strokes) => [
          for (final stroke in strokes)
            if (stroke is TextStroke) stroke.text,
        ].join('\n'),
        _ => '',
      },
  ].join('\n');
  return [
    for (final (sign, warning) in _signs)
      if (sign.hasMatch(text)) warning,
  ];
}
