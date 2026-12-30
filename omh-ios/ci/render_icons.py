"""Render OMH icons from docs/omh/icon.svg with Pillow."""

import json
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageOps

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "HermesMobile/Resources"
CATALOG = RESOURCES / "Assets.xcassets"
ICON = RESOURCES / "AppIcon.icon"
SOURCE = ROOT / "docs/omh/icon.svg"
SIZE = 1024
SCALE = 4
LIGHT = "#fbf9fb"
DARK = "#0d0e11"


def flatten(path):
    tokens = iter(re.findall(r"[A-Za-z]|-?\d+(?:\.\d+)?", path))

    def point():
        return float(next(tokens)), float(next(tokens))

    points = []
    for command in tokens:
        if command in ("M", "L"):
            points.append(point())
        elif command == "V":
            points.append((points[-1][0], float(next(tokens))))
        elif command == "H":
            points.append((float(next(tokens)), points[-1][1]))
        elif command in ("C", "Q"):
            controls = [points[-1], point(), point()]
            if command == "C":
                controls.append(point())
            for step in range(1, 65):
                t = step / 64
                curve = controls
                while len(curve) > 1:
                    curve = [
                        (x + (u - x) * t, y + (v - y) * t)
                        for (x, y), (u, v) in zip(curve, curve[1:])
                    ]
                points.append(curve[0])
        elif command == "Z":
            points.append(points[0])
        else:
            raise ValueError(command)
    return points


def mask(points, size, scale, offset):
    result = Image.new("L", tuple(n * SCALE for n in size))
    polygon = [((x * scale + offset[0]) * SCALE, (y * scale + offset[1]) * SCALE)
               for x, y in points]
    ImageDraw.Draw(result).polygon(polygon, fill=255)
    return result.resize(size, Image.Resampling.LANCZOS)


def gradient(colors, axis, middle=0.5):
    x, y, end_x, end_y = axis
    dx, dy = end_x - x, end_y - y
    factor = 255 / (dx * dx + dy * dy)
    ramp = Image.new("L", (1, 768))
    ramp.putdata([0] * 256 + list(range(256)) + [255] * 256)
    ramp = ramp.transform(
        (SIZE, SIZE), Image.Transform.AFFINE,
        (0, 0, 0, dx * factor, dy * factor, 256.5 - (x * dx + y * dy) * factor),
    )
    return ImageOps.colorize(ramp, colors[0], colors[-1], mid=colors[1], midpoint=round(255 * middle))


def icon_files():
    for folder in sorted(CATALOG.glob("AppIcon*.appiconset")):
        name = folder.stem
        for item in (folder, CATALOG / (name + "Preview.imageset")):
            yield item, name.removeprefix("AppIcon")
    yield CATALOG / "HermesAppIcon.imageset", "GradientDark"


def render_icons(points, svg):
    alpha = mask(points, (SIZE, SIZE), 1, (0, 0))
    ink = svg.find("{*}defs/{*}linearGradient")
    axis = [float(ink.get(key)) for key in ("x1", "y1", "x2", "y2")]
    original = gradient([stop.get("stop-color") for stop in ink], axis, float(ink[1].get("offset")))
    styles = {
        "Light": (LIGHT, "#a83c80"),
        "Dark": (DARK, "#ed8cca"),
        "MonochromeLight": ("white", "black"),
        "MonochromeDark": ("black", "white"),
        "GradientLight": (LIGHT, gradient(["#7438a3", "#ac317e", "#c14d59"], axis, 0.52)),
        "GradientDark": (DARK, original),
        "Disco": (gradient(["#130932", "#391247", "#051e3f"], (0, 0, SIZE, SIZE)),
                  gradient(["#48ffeb", "#ff6acb", "#ffe64d"], axis)),
    }
    for folder, variant in icon_files():
        background, foreground = styles[variant]
        image = background.copy() if isinstance(background, Image.Image) else Image.new("RGB", alpha.size, background)
        image.paste(foreground, (0, 0, SIZE, SIZE), alpha)
        entries = json.loads((folder / "Contents.json").read_bytes())["images"]
        for entry in entries:
            if "filename" in entry:
                image.save(folder / entry["filename"])


def render_header(points):
    density = 3
    scale = 180 * density / (816 - 192)
    alpha = mask(points, (248 * density, 186 * density), scale,
                 (4 * density - 96 * scale, 3 * density - 192 * scale))
    inset = alpha.filter(ImageFilter.MinFilter(2 * density + 1))
    rim = ImageChops.subtract(alpha, inset)
    shadow = ImageChops.subtract(alpha.filter(ImageFilter.GaussianBlur(1.2 * density)), alpha)
    shade = ImageChops.multiply(alpha, Image.linear_gradient("L").resize(alpha.size))
    layers = {
        "fill-mask": ("white", alpha),
        "highlight": ("white", rim.point(lambda n: n * 0.20)),
        "shading-overlay": ("black", shade.point(lambda n: n * 0.10)),
        "outline-shadow": ("black", shadow.point(lambda n: n * 0.45)),
    }
    for name, (color, opacity) in layers.items():
        layer = Image.new("RGB", alpha.size, color)
        layer.putalpha(opacity)
        layer.save(CATALOG / f"hermes-{name}.imageset/hermes-{name}.png")


def render():
    source = SOURCE.read_text(encoding="utf-8")
    svg = ET.fromstring(source)
    points = flatten(svg.find("{*}path").get("d"))
    foreground = re.sub(r"  <rect [^>]+/>\n", "", source)
    (ICON / "Assets/H.svg").write_text(foreground, encoding="utf-8", newline="\r\n")
    render_icons(points, svg)
    render_header(points)


def check():
    icons = [p for folder, _ in icon_files() for p in folder.glob("*.png")]
    layers = list(CATALOG.glob("hermes-*.imageset/*.png"))
    assert len(icons) == 15 and len(layers) == 4
    for folder, _ in icon_files():
        if folder.suffix == ".appiconset":
            icon = next(folder.glob("*.png"))
            preview = CATALOG / (folder.stem + "Preview.imageset") / icon.name
            assert icon.read_bytes() == preview.read_bytes(), icon
    for path in icons + layers:
        with Image.open(path) as image:
            image.load()
            if path in icons:
                assert image.size == (1024, 1024) and image.mode == "RGB" and "transparency" not in image.info, path
            else:
                assert image.size == (744, 558) and image.mode == "RGBA", path
    print("15 icons: 1024x1024 RGB, no alpha; 4 header layers: 744x558 RGBA")


if __name__ == "__main__":
    if sys.argv[1:] != ["--check"]:
        render()
    check()
