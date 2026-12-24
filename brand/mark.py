"""The logo: a mouse pointer whose end is a USB plug.

The only place with its geometry. `outline()` gives one path without strokes, so
that every format (SVG, Android vectors, fonts) draws the same shape.
"""

import math

import pathops
from fontTools.pens.basePen import BasePen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

YELLOW = "#FFC42E"
INK = "#171716"
PAPER = "#FAFAF9"

ROUNDING = 8


def _polygon(points, rounding):
    path = pathops.Path()
    pen = path.getPen()
    pen.moveTo(points[0])
    for point in points[1:]:
        pen.lineTo(point)
    pen.closePath()
    if rounding:
        edge = pathops.Path(path)
        edge.stroke(rounding, pathops.LineCap.ROUND_CAP, pathops.LineJoin.ROUND_JOIN, 4)
        edge.convertConicsToQuads()
        path = pathops.op(path, edge, pathops.PathOp.UNION)
    return path


def _rectangle(x, y, width, height, radius):
    inner = [
        (x + radius, y + radius),
        (x + width - radius, y + radius),
        (x + width - radius, y + height - radius),
        (x + radius, y + height - radius),
    ]
    return _polygon(inner, 2 * radius)


def _upright(has_holes):
    """Points up, on the axis x = 0."""
    shape = _polygon([(0, 0), (27, 51), (0, 41), (-27, 51)], ROUNDING)
    plug = _rectangle(-14, 34, 28, 50, 3)
    shape = pathops.op(shape, plug, pathops.PathOp.UNION)
    for x in (-9.5, 2) if has_holes else ():
        shape = pathops.op(shape, _rectangle(x, 68, 7.5, 7.5, 1), pathops.PathOp.DIFFERENCE)
    return shape


def outline(size=100, width=100, has_holes=True):
    """The mark in the middle of a square of `size`, `width` wide."""
    angle = math.radians(-45)
    cosine, sine = math.cos(angle), math.sin(angle)
    turned = _transformed(_upright(has_holes), (cosine, sine, -sine, cosine, 0, 0))
    left, top, right, bottom = turned.bounds
    scale = width / max(right - left, bottom - top)
    middle_x, middle_y = (left + right) / 2, (top + bottom) / 2
    return _transformed(
        turned, (scale, 0, 0, scale, size / 2 - middle_x * scale, size / 2 - middle_y * scale)
    )


def _transformed(path, matrix):
    result = pathops.Path()
    path.draw(TransformPen(result.getPen(), matrix))
    return result


class _SvgPen(BasePen):
    def __init__(self, digits=2):
        super().__init__(None)
        self.parts = []
        self.digits = digits

    def _add(self, command, *points):
        numbers = (f"{value:.{self.digits}f}".rstrip("0").rstrip(".") for point in points for value in point)
        self.parts.append(command + " ".join("0" if number == "-0" else number for number in numbers))

    def _moveTo(self, point):
        self._add("M", point)

    def _lineTo(self, point):
        self._add("L", point)

    def _curveToOne(self, first, second, point):
        self._add("C", first, second, point)

    def _qCurveToOne(self, control, point):
        self._add("Q", control, point)

    def _closePath(self):
        self.parts.append("Z")


def svg_path(path):
    pen = _SvgPen()
    path.draw(pen)
    return "".join(pen.parts)


def text(font_path, words, size, weight, spacing=0.0):
    """The outline of a text with its baseline at y = 0, and its width."""
    font = instantiateVariableFont(TTFont(font_path), {"wght": weight})
    glyphs, names, scale = font.getGlyphSet(), font.getBestCmap(), size / font["head"].unitsPerEm
    path, x = pathops.Path(), 0.0
    for letter in words:
        glyph = glyphs[names[ord(letter)]]
        glyph.draw(TransformPen(path.getPen(glyphSet=glyphs), (scale, 0, 0, -scale, x, 0)))
        x += glyph.width * scale + spacing * size
    return path, x - spacing * size
