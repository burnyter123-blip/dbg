import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../core/backend.dart';
import '../settings.dart';
import 'pointer_sender.dart';
import 'screen_view.dart';

enum ScreenPhase { off, starting, running }

/// A decoded picture and the part of the screen it shows.
class ShownPicture {
  const ShownPicture(this.image, this.area);

  final ui.Image image;
  final ScreenArea area;
}

typedef PictureDecoder = Future<ui.Image> Function(ScreenPicture picture);

Future<ui.Image> _decode(ScreenPicture picture) {
  final decoded = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    picture.pixels,
    picture.width,
    picture.height,
    ui.PixelFormat.rgba8888,
    decoded.complete,
  );
  return decoded.future;
}

/// The live view of the client's screen. It costs most of the slow link, so it
/// runs only while someone looks at it.
class RemoteScreen extends ChangeNotifier {
  RemoteScreen(
    this._backend,
    this._settings, {
    required bool isPhone,
    this.decode = _decode,
  }) : _limit = isPhone ? const ui.Size(960, 960) : const ui.Size(1280, 800) {
    _backend.events.listen(_onEvent);
    _backend.pictures.listen(_onPicture);
  }

  static const settleTime = Duration(milliseconds: 400);
  static const _releaseTime = Duration(seconds: 2);

  final Backend _backend;
  final Settings _settings;
  final ui.Size _limit;

  @visibleForTesting
  PictureDecoder decode;

  late final pointer = PointerSender(_backend, onProblem: _onPointerProblem);

  /// Tells painters that the picture, the pointer or the zoom has changed.
  Listenable get repaint => _repaint;
  final _repaint = _Repaint();

  ScreenPhase phase = ScreenPhase.off;

  /// Why the view ended or what did not work.
  String? problem;
  List<ClientScreen> screens = const [];
  int bytesPerSecond = 0;
  double framesPerSecond = 0;

  /// The client shows something that cannot be captured, such as the lock
  /// screen. The picture is the one from before.
  bool isHidden = false;

  /// Where the client's pointer is, if the picture does not contain it.
  ui.Offset? clientPointer;
  ShownPicture? picture;

  /// The last picture of the whole screen, for what [picture] leaves open.
  ShownPicture? overview;

  /// The screen that is shown.
  ClientScreen? screen;
  ScreenView? view;

  int? _selected;
  ScreenArea? _area;
  ui.Size _viewport = ui.Size.zero;
  double _pixelRatio = 1;
  bool _hasScreens = false;
  bool _resume = false;

  /// Counts views, so that late answers to an ended one are recognised.
  int _generation = 0;
  Timer? _settle;
  Future<void> _ending = Future.value();
  PendingCall? _call;
  bool _configuring = false;
  _Request? _sent;
  ScreenPicture? _early;
  ScreenPicture? _waiting;
  ScreenArea? _waitingArea;
  bool _decoding = false;

  int? get selected => _selected;

  Future<void> start() async {
    if (phase != ScreenPhase.off) return;
    final generation = ++_generation;
    phase = ScreenPhase.starting;
    problem = null;
    _resume = false;
    _hasScreens = false;
    _sent = null;
    notifyListeners();
    await _ending;
    if (generation != _generation) return;
    try {
      final found = await _backend.call('screens') as List;
      if (generation != _generation) return;
      screens = [
        for (final json in found.cast<Map<String, Object?>>())
          ClientScreen.fromJson(json),
      ];
    } on BackendException catch (exception) {
      if (generation == _generation) _ended(exception.message);
      return;
    }
    if (screens.isEmpty) return _ended('The client has no screen to show.');
    if (!screens.any((screen) => screen.index == _selected)) {
      _selected = screens
          .firstWhere((s) => s.isPrimary, orElse: () => screens.first)
          .index;
    }
    _hasScreens = true;
    unawaited(_configure());
  }

  void stop() {
    _resume = false;
    if (phase == ScreenPhase.off) return;
    _ended(null);
    _call?.stop();
    _ending = _stopAtClient();
  }

  /// Nobody is looking. [resume] goes on if the view was running.
  void pause() {
    final wasRunning = _resume || phase != ScreenPhase.off;
    stop();
    _resume = wasRunning;
  }

  void resume() {
    if (_resume) unawaited(start());
  }

  /// The agent or the device is gone.
  void lost() {
    _resume = false;
    pointer.reset();
    if (phase != ScreenPhase.off) _ended(null);
    screens = const [];
    screen = null;
    view = null;
    _selected = null;
  }

  Future<void> _stopAtClient() async {
    pointer.release();
    await pointer.idle.timeout(_releaseTime, onTimeout: pointer.reset);
    try {
      await _backend.call('screen_stop');
    } on BackendException {
      // Then there is nothing left to stop.
    }
  }

  void _ended(String? reason) {
    _generation++;
    _settle?.cancel();
    phase = ScreenPhase.off;
    problem = reason;
    isHidden = false;
    clientPointer = null;
    bytesPerSecond = 0;
    framesPerSecond = 0;
    _waiting = null;
    _early = null;
    _show(null);
    notifyListeners();
  }

  /// The operator's pointer is at [position] in the view.
  void point(ui.Offset position, int buttons, {int wheel = 0}) {
    if (picture == null || isHidden) return;
    pointer.send(
      screen!.index,
      view!.toScreen(position),
      buttons,
      wheel: wheel,
    );
  }

  void select(int index) {
    if (index == _selected) return;
    _selected = index;
    unawaited(_configure());
    notifyListeners();
  }

  set quality(ScreenQuality quality) {
    _settings.screenQuality = quality;
    unawaited(_configure());
  }

  /// The view has another size. Called during layout.
  void resize(ui.Size viewport, double pixelRatio) {
    if (viewport.isEmpty ||
        viewport == _viewport && pixelRatio == _pixelRatio) {
      return;
    }
    _viewport = viewport;
    _pixelRatio = pixelRatio;
    view = view?.resized(viewport);
    if (_sent == null) {
      unawaited(_configure());
    } else {
      _settleLater();
    }
  }

  void move(ui.Offset from, ui.Offset to, {double factor = 1}) {
    view = view?.moved(from, to, factor: factor);
    _viewChanged();
  }

  void showAll() {
    view = switch (screen) {
      final screen? => ScreenView(screen.size, _viewport),
      null => null,
    };
    _viewChanged();
  }

  void _viewChanged() {
    _settleLater();
    _repaint.now();
    notifyListeners();
  }

  void _settleLater() {
    _settle?.cancel();
    if (phase == ScreenPhase.off) return;
    _settle = Timer(settleTime, _configure);
  }

  _Request _wanted() {
    final physical = _viewport * _pixelRatio;
    return (
      screen: _selected!,
      area: _selected == screen?.index ? view?.visibleArea : null,
      width: max(1, min(physical.width, _limit.width).round()),
      height: max(1, min(physical.height, _limit.height).round()),
      fps: _settings.screenQuality.framesPerSecond,
    );
  }

  /// Ask for what the view needs, one request after the other.
  Future<void> _configure() async {
    if (_configuring ||
        phase == ScreenPhase.off ||
        !_hasScreens ||
        _viewport.isEmpty) {
      return;
    }
    _configuring = true;
    final generation = _generation;
    try {
      while (generation == _generation) {
        final wanted = _wanted();
        if (wanted == _sent) break;
        _sent = wanted;
        await _request(wanted, generation);
      }
    } finally {
      _configuring = false;
    }
    // A new view may have been started while the old one was answered.
    if (generation != _generation) unawaited(_configure());
  }

  Future<void> _request(_Request wanted, int generation) async {
    _early = null;
    final call = _call = _backend.request('screen_start', {
      'screen': wanted.screen,
      if (wanted.area case final area?) 'area': area.toJson(),
      'max_width': wanted.width,
      'max_height': wanted.height,
      'fps': wanted.fps,
    });
    try {
      final reply = await call.result as Map<String, Object?>;
      if (generation != _generation) return;
      _call = null;
      _apply(
        ClientScreen.fromJson(reply['screen'] as Map<String, Object?>),
        ScreenArea.fromJson(reply['area'] as Map<String, Object?>),
      );
      final early = _early;
      _early = null;
      if (early?.width == reply['width'] && early?.height == reply['height']) {
        _onPicture(early!);
      }
    } on BackendException catch (exception) {
      if (generation != _generation) return;
      // A request ends the view before it, also when it fails.
      _ended(exception.message);
    } finally {
      if (identical(_call, call)) _call = null;
    }
  }

  void _apply(ClientScreen shown, ScreenArea area) {
    final before = screen;
    if (before?.index != shown.index || before?.size != shown.size) {
      pointer.release();
      _show(null);
      _waiting = null;
      view = null;
    }
    screen = shown;
    view ??= ScreenView(shown.size, _viewport);
    _area = area;
    phase = ScreenPhase.running;
    problem = null;
    notifyListeners();
  }

  void _onEvent(Map<String, Object?> event) {
    if (phase != ScreenPhase.running) return;
    switch (event['event']) {
      case 'screen':
        clientPointer = switch (event['pointer']) {
          {'x': final num x, 'y': final num y} => ui.Offset(
            x.toDouble(),
            y.toDouble(),
          ),
          _ => null,
        };
        isHidden = event['hidden'] as bool? ?? false;
        if (isHidden) pointer.release();
        bytesPerSecond = event['bytes_per_second'] as int;
        framesPerSecond = (event['frames_per_second'] as num).toDouble();
        _repaint.now();
        notifyListeners();
      case 'screen_ended':
        pointer.reset();
        _ended(event['reason'] as String);
    }
  }

  void _onPointerProblem(String message) {
    if (phase != ScreenPhase.running) return;
    problem = message;
    notifyListeners();
  }

  /// Pictures belong to the area of the last answer. While one is awaited, they
  /// can already belong to the next.
  void _onPicture(ScreenPicture picture) {
    if (phase == ScreenPhase.off) return;
    if (_call != null) {
      _early = picture;
      return;
    }
    _waiting = picture;
    _waitingArea = _area;
    if (!_decoding) unawaited(_decodeWaiting());
  }

  Future<void> _decodeWaiting() async {
    _decoding = true;
    while (_waiting != null) {
      final waiting = _waiting!;
      final area = _waitingArea!;
      final generation = _generation;
      final shown = screen;
      _waiting = null;
      final image = await decode(waiting);
      if (generation == _generation && identical(shown?.index, screen?.index)) {
        final before = picture?.image;
        final isOtherSize =
            before?.width != image.width || before?.height != image.height;
        _show(ShownPicture(image, area));
        if (isOtherSize) notifyListeners();
      } else {
        image.dispose();
      }
    }
    _decoding = false;
  }

  void _show(ShownPicture? next) {
    final before = {?picture, ?overview};
    picture = next;
    if (next == null || next.area.covers(screen!)) overview = next;
    for (final old in before) {
      if (!identical(old, picture) && !identical(old, overview)) {
        old.image.dispose();
      }
    }
    _repaint.now();
  }
}

typedef _Request = ({
  int screen,
  ScreenArea? area,
  int width,
  int height,
  int fps,
});

class _Repaint extends ChangeNotifier {
  void now() => notifyListeners();
}
