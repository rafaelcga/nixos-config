"""Catppuccin for Trilium's Next theme, from its own colour variables.

Usage: catppuccin.py THEME_CSS PALETTE_JSON FLAVOR

Prints the first `:root` block of THEME_CSS (theme-next-dark.css or -light.css) with
only the variables holding colours, each colour remapped, alpha kept:
- neutrals onto the flavor's neutrals, by lightness, through the theme's own roles
  (launcher, tree, main background, border, muted text, text)
- the rest to the nearest Catppuccin colour by hue; one much lighter or darker than the
  original is mixed toward the flavor's darkest or lightest neutral to its lightness,
  keeping the contrast the theme relies on (e.g. white text on a dark red)
"""

import json
import math
import re
import sys

# Neutral roles: the theme's variable, and the flavor's colour for it
ROLES = {
    "launcher-pane-vert-background-color": "crust",
    "left-pane-background-color": "mantle",
    "main-background-color": "base",
    "main-border-color": "surface1",
    "muted-text-color": "subtext0",
    "main-text-color": "text",
}
NEUTRALS = [
    "crust",
    "mantle",
    "base",
    "surface0",
    "surface1",
    "surface2",
    "overlay0",
    "overlay1",
    "overlay2",
    "subtext0",
    "subtext1",
    "text",
]
HUES = ["red", "peach", "yellow", "green", "teal", "sky", "sapphire", "blue", "mauve", "pink"]
NAMED = {"white": "#ffffff", "black": "#000000", "gray": "#808080", "grey": "#808080"}
# Below this OKLCH chroma, a colour counts as a neutral
NEUTRAL_CHROMA = 0.045
# Lightness difference (OKLCH) a hue's colour keeps unadjusted
LIGHTNESS_TOLERANCE = 0.1

COLOR = re.compile(r"#[0-9a-fA-F]{3,8}\b|rgba?\([^)]*\)|\b(?:white|black|gr[ae]y)\b")
URL = re.compile(r"(url\([^)]*\))")


def parse(literal):
    """RGBA (0-255, alpha 0-1) of a hex, rgb()/rgba() or named colour."""
    literal = NAMED.get(literal, literal)
    if literal.startswith("#"):
        digits = literal[1:]
        if len(digits) in (3, 4):
            digits = "".join(c * 2 for c in digits)
        rgb = [int(digits[i : i + 2], 16) for i in (0, 2, 4)]
        alpha = int(digits[6:8], 16) / 255 if len(digits) == 8 else 1.0
        return rgb, alpha
    parts = [p.strip() for p in re.split(r"[,/\s]+", literal[literal.index("(") + 1 : -1]) if p.strip()]
    rgb = [float(p) for p in parts[:3]]
    alpha = 1.0
    if len(parts) > 3:
        alpha = float(parts[3][:-1]) / 100 if parts[3].endswith("%") else float(parts[3])
    return rgb, alpha


def oklch(rgb):
    def linear(c):
        c /= 255
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

    r, g, b = (linear(c) for c in rgb)
    l_ = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ** (1 / 3)
    m_ = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ** (1 / 3)
    s_ = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ** (1 / 3)
    lightness = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
    a = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
    b = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
    return lightness, math.hypot(a, b), math.degrees(math.atan2(b, a)) % 360


def hex_color(rgb, alpha):
    out = "#" + "".join(f"{round(c):02x}" for c in rgb)
    return out if alpha >= 1 else out + f"{round(alpha * 255):02x}"


def mix(a, b, t):
    return [x + (y - x) * t for x, y in zip(a, b)]


def main(theme_css, palette_json, flavor):
    with open(palette_json) as f:
        colors = {name: c["rgb"] for name, c in json.load(f)[flavor]["colors"].items()}
    rgb_of = {name: [c["r"], c["g"], c["b"]] for name, c in colors.items()}

    with open(theme_css) as f:
        css = re.sub(r"/\*.*?\*/", "", f.read(), flags=re.S)
    start = css.index("{", css.index(":root"))
    block = css[start + 1 : css.index("}", start)]
    declarations = re.findall(r"(--[\w-]+)\s*:\s*([^;]+);", block)
    values = dict(declarations)

    # The flavor's neutrals, dark to light, and the theme's lightness at each role
    ramp = sorted(NEUTRALS, key=lambda name: oklch(rgb_of[name])[0])
    anchors = sorted(
        (oklch(parse(values[f"--{var}"].strip())[0])[0], ramp.index(name)) for var, name in ROLES.items()
    )

    def neutral(lightness):
        # Position on the ramp, linear between the anchors, then between its colours
        if lightness <= anchors[0][0]:
            position = anchors[0][1]
        elif lightness >= anchors[-1][0]:
            position = anchors[-1][1]
        else:
            (l0, p0), (l1, p1) = next(
                (a, b) for a, b in zip(anchors, anchors[1:]) if a[0] <= lightness <= b[0]
            )
            position = p0 + (p1 - p0) * (lightness - l0) / (l1 - l0) if l1 > l0 else p1
        low, t = int(position), position - int(position)
        high = min(low + 1, len(ramp) - 1)
        return mix(rgb_of[ramp[low]], rgb_of[ramp[high]], t)

    hue_of = {name: oklch(rgb_of[name])[2] for name in HUES}

    def remap(match):
        rgb, alpha = parse(match.group(0))
        lightness, chroma, hue = oklch(rgb)
        if chroma < NEUTRAL_CHROMA:
            return hex_color(neutral(lightness), alpha)
        name = min(HUES, key=lambda n: min(abs(hue - hue_of[n]), 360 - abs(hue - hue_of[n])))
        rgb = rgb_of[name]
        if abs(oklch(rgb)[0] - lightness) > LIGHTNESS_TOLERANCE:
            toward = rgb_of[ramp[0] if lightness < oklch(rgb)[0] else ramp[-1]]
            # Lightness is monotonic along the mix: bisect for the original's
            low, high = 0.0, 1.0
            for _ in range(20):
                t = (low + high) / 2
                if abs(oklch(mix(rgb, toward, t))[0] - oklch(rgb)[0]) < abs(lightness - oklch(rgb)[0]):
                    low = t
                else:
                    high = t
            rgb = mix(rgb, toward, low)
        return hex_color(rgb, alpha)

    print(f"/* Catppuccin {flavor} for Trilium's Next theme, generated from {theme_css.rsplit('/', 1)[-1]} */")
    # Doubled: the base theme's stylesheet loads after this one
    print(":root:root {")
    for name, value in declarations:
        value = value.strip()
        # Colours inside url() (SVG data) are left alone
        parts = URL.split(value)
        new = "".join(part if part.startswith("url(") else COLOR.sub(remap, part) for part in parts)
        if new != value:
            print(f"  {name}: {new};")
    print("}")


if __name__ == "__main__":
    main(*sys.argv[1:])
