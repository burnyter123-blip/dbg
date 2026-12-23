/// A path on the client, which can use other rules than this machine.
class RemotePath {
  const RemotePath(this.text, {required this.isWindows});

  /// The agent expands `~`.
  const RemotePath.home({required this.isWindows}) : text = '~';

  final String text;
  final bool isWindows;

  String get _separator => isWindows ? r'\' : '/';

  bool _isSeparator(String character) =>
      character == '/' || (isWindows && character == r'\');

  RemotePath _with(String text) => RemotePath(text, isWindows: isWindows);

  RemotePath child(String name) => _with(
    text.isNotEmpty && _isSeparator(text[text.length - 1])
        ? '$text$name'
        : '$text$_separator$name',
  );

  RemotePath get parent {
    if (text == '~') return _with(isWindows ? r'C:\Users' : '/home');
    var end = text.length;
    while (end > 0 && _isSeparator(text[end - 1])) {
      end--;
    }
    while (end > 0 && !_isSeparator(text[end - 1])) {
      end--;
    }
    // Nothing above a root such as "/" or "C:\".
    if (end == 0) return this;
    final above = text.substring(0, end);
    final isRoot =
        above == '/' || (isWindows && RegExp(r'^[A-Za-z]:.$').hasMatch(above));
    return _with(isRoot ? above : above.substring(0, end - 1));
  }
}
