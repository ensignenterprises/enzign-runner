#!/usr/bin/env python3
"""Turns Lucide icons into Android drawables. Android can't read SVG files.

Usage: tools/android-icons.py path/to/lucide-static/icons play pause ...
"""
import pathlib
import sys
import xml.etree.ElementTree as ET

OUT = pathlib.Path(__file__).resolve().parent.parent / "apps/android/app/src/main/res/drawable"


def path(shape):
    """The path data of one SVG shape."""
    def n(name, default=0.0):
        return float(shape.get(name, default))

    kind = shape.tag.split("}")[-1]
    if kind == "path":
        return shape.get("d")
    if kind == "line":
        return f"M{n('x1'):g} {n('y1'):g}L{n('x2'):g} {n('y2'):g}"
    if kind in ("polyline", "polygon"):
        return "M" + shape.get("points").strip() + ("Z" if kind == "polygon" else "")
    if kind in ("circle", "ellipse"):
        rx, ry = (n("r"), n("r")) if kind == "circle" else (n("rx"), n("ry"))
        return f"M{n('cx') - rx:g} {n('cy'):g}a{rx:g} {ry:g} 0 1 0 {2 * rx:g} 0a{rx:g} {ry:g} 0 1 0 {-2 * rx:g} 0Z"
    if kind == "rect":
        x, y, w, h = n("x"), n("y"), n("width"), n("height")
        r = n("rx", n("ry"))
        arc = f"a{r:g} {r:g} 0 0 1 "
        return (f"M{x + r:g} {y:g}h{w - 2 * r:g}{arc}{r:g} {r:g}v{h - 2 * r:g}{arc}{-r:g} {r:g}"
                f"h{2 * r - w:g}{arc}{-r:g} {-r:g}v{2 * r - h:g}{arc}{r:g} {-r:g}Z")
    raise SystemExit(f"Can't convert <{kind}>")


def main(folder, names):
    for name in names:
        shapes = ET.parse(pathlib.Path(folder) / f"{name}.svg").getroot()
        paths = "".join(
            f'    <path android:pathData="{path(shape)}" android:strokeColor="#FFFFFFFF" android:strokeWidth="1.5"\n'
            '        android:strokeLineCap="round" android:strokeLineJoin="round" />\n' for shape in shapes)
        (OUT / f"ic_{name.replace('-', '_')}.xml").write_text(
            '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
            '    android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24">\n'
            f"{paths}</vector>\n")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2:])
