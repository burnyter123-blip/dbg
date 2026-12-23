import 'dart:math';
import 'dart:ui';

/// A monitor of the client. Positions on it are in its own pixels.
class ClientScreen {
  const ClientScreen({
    required this.index,
    required this.name,
    required this.width,
    required this.height,
    required this.isPrimary,
  });

  factory ClientScreen.fromJson(Map<String, Object?> json) => ClientScreen(
    index: json['index'] as int,
    name: json['name'] as String,
    width: json['width'] as int,
    height: json['height'] as int,
    isPrimary: json['primary'] as bool,
  );

  final int index;
  final String name;
  final int width;
  final int height;
  final bool isPrimary;

  Size get size => Size(width.toDouble(), height.toDouble());
}

/// A part of a screen, in its pixels.
class ScreenArea {
  const ScreenArea(this.x, this.y, this.width, this.height);

  factory ScreenArea.fromJson(Map<String, Object?> json) => ScreenArea(
    json['x'] as int,
    json['y'] as int,
    json['width'] as int,
    json['height'] as int,
  );

  final int x;
  final int y;
  final int width;
  final int height;

  Map<String, Object?> toJson() => {
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  };

  Rect get rect => Rect.fromLTWH(
    x.toDouble(),
    y.toDouble(),
    width.toDouble(),
    height.toDouble(),
  );

  bool covers(ClientScreen screen) =>
      x <= 0 && y <= 0 && width >= screen.width && height >= screen.height;

  @override
  bool operator ==(Object other) =>
      other is ScreenArea &&
      (x, y, width, height) == (other.x, other.y, other.width, other.height);

  @override
  int get hashCode => Object.hash(x, y, width, height);
}

/// Where the client's screen lies in the view: as large as fits and centred,
/// or enlarged by [zoom] around a point.
///
/// A picture is drawn where its area lies, so a position in the view belongs to
/// the same position on the screen whichever part the picture shows.
class ScreenView {
  ScreenView._(this.screen, this.viewport, this.zoom, this.scale, this.origin);

  factory ScreenView(
    Size screen,
    Size viewport, {
    double zoom = 1,
    Offset? center,
  }) {
    final scale =
        min(viewport.width / screen.width, viewport.height / screen.height) *
        zoom;
    double start(double view, double content, double center) => content <= view
        ? (view - content) / 2
        : (view / 2 - center * scale).clamp(view - content, 0);
    final middle = center ?? screen.center(Offset.zero);
    return ScreenView._(
      screen,
      viewport,
      zoom,
      scale,
      Offset(
        start(viewport.width, screen.width * scale, middle.dx),
        start(viewport.height, screen.height * scale, middle.dy),
      ),
    );
  }

  static const maxZoom = 8.0;

  final Size screen;
  final Size viewport;
  final double zoom;

  /// Size of a screen pixel in the view.
  final double scale;

  /// Where the screen's corner lies in the view.
  final Offset origin;

  bool get isZoomed => zoom > 1;

  Offset _exact(Offset position) => (position - origin) / scale;

  Rect toView(Rect area) =>
      (area.topLeft * scale + origin) & (area.size * scale);

  bool contains(Offset position) =>
      (Offset.zero & screen).contains(_exact(position));

  /// The screen pixel at [position], or the closest one.
  (int, int) toScreen(Offset position) {
    final exact = _exact(position);
    return (
      exact.dx.floor().clamp(0, screen.width.toInt() - 1),
      exact.dy.floor().clamp(0, screen.height.toInt() - 1),
    );
  }

  /// The visible part, or null for all of it.
  ScreenArea? get visibleArea {
    final from = _exact(Offset.zero);
    final to = _exact(viewport.bottomRight(Offset.zero));
    final left = max(0, from.dx.floor());
    final top = max(0, from.dy.floor());
    final right = min(screen.width.toInt(), to.dx.ceil());
    final bottom = min(screen.height.toInt(), to.dy.ceil());
    final area = ScreenArea(left, top, right - left, bottom - top);
    return area.rect == Offset.zero & screen ? null : area;
  }

  ScreenView resized(Size viewport) => ScreenView(
    screen,
    viewport,
    zoom: zoom,
    center: _exact(this.viewport.center(Offset.zero)),
  );

  /// What lay under [from] comes to lie under [to], enlarged by [factor].
  ScreenView moved(Offset from, Offset to, {double factor = 1}) {
    final zoom = (this.zoom * factor).clamp(1.0, maxZoom);
    final scale = this.scale / this.zoom * zoom;
    return ScreenView(
      screen,
      viewport,
      zoom: zoom,
      center: _exact(from) + (viewport.center(Offset.zero) - to) / scale,
    );
  }
}
