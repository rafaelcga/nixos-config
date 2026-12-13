"""Catppuccin for Trilium's Next theme, from its own colour variables.

Usage: catppuccin.py STYLESHEETS_DIR PALETTE_JSON FLAVOR ACCENT THEME_BASE

Prints the first `:root` block of theme-THEME_BASE.css (next-dark or next-light) with
only the variables holding colours, each colour remapped, alpha kept:
- neutrals onto the flavor's neutrals, by lightness, through the theme's own roles
  (launcher, tree, main background, border, muted text, text)
- the rest to the nearest Catppuccin colour by hue; one much lighter or darker than the
  original takes its lightness (hue kept, chroma only reduced to stay in sRGB), keeping
  the contrast the theme relies on (e.g. white text on a dark red)

Then Univer's (spreadsheet notes) greys and primary, from its defaults, the same way:
its chrome and cell background take them from `:root` variables, not from the theme.

Then every backdrop filter of the Next theme that saturates, without it: over grey,
saturation does nothing; over Catppuccin's tinted neutrals, it paints menus vivid blue.

Last, links and focus in the accent, the style guide's selection (overlay 2, 25%),
and the device's sans-serif and monospace (the system's, on NixOS) over Inter and
JetBrains Mono.
"""

import itertools
import json
import math
import re
import sys
from pathlib import Path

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
HUES = [
    "red",
    "peach",
    "yellow",
    "green",
    "teal",
    "sky",
    "sapphire",
    "blue",
    "mauve",
    "pink",
]
NAMED = {"white": "#ffffff", "black": "#000000", "gray": "#808080", "grey": "#808080"}
# Below this OKLCH chroma, a colour counts as a neutral
NEUTRAL_CHROMA = 0.045
# Lightness difference (OKLCH) a hue's colour keeps unadjusted
LIGHTNESS_TOLERANCE = 0.1

# Univer's theme (spreadsheets): defaults of the variables it sets on `:root`
UNIVER = {
    "primary-50": "#F3F5FF",
    "primary-100": "#E9EDFF",
    "primary-200": "#D2DAFA",
    "primary-300": "#BAC6F8",
    "primary-400": "#6280F9",
    "primary-500": "#466AF7",
    "primary-600": "#2C53F1",
    "primary-700": "#143EE3",
    "primary-800": "#083AD1",
    "primary-900": "#1033BF",
    "gray-0": "#FFFFFF",
    "gray-50": "#F9FAFB",
    "gray-100": "#EEEFF1",
    "gray-200": "#E3E5EA",
    "gray-300": "#A8B0BD",
    "gray-400": "#7D8698",
    "gray-500": "#4E5565",
    "gray-600": "#31363F",
    "gray-700": "#272A2F",
    "gray-800": "#1F2124",
    "gray-900": "#1B1C1F",
    "gray-1000": "#000000",
}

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
    parts = [
        p.strip()
        for p in re.split(r"[,/\s]+", literal[literal.index("(") + 1 : -1])
        if p.strip()
    ]
    rgb = [float(p) for p in parts[:3]]
    alpha = 1.0
    if len(parts) > 3:
        alpha = (
            float(parts[3][:-1]) / 100 if parts[3].endswith("%") else float(parts[3])
        )
    return rgb, alpha


def read_css(path):
    """A stylesheet without its comments."""
    return re.sub(r"/\*.*?\*/", "", path.read_text(), flags=re.DOTALL)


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


def from_oklch(lightness, chroma, hue):
    """sRGB (0-255) of an OKLCH colour, or None outside the gamut."""
    a, b = chroma * math.cos(math.radians(hue)), chroma * math.sin(math.radians(hue))
    l_ = (lightness + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m_ = (lightness - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s_ = (lightness - 0.0894841775 * a - 1.2914855480 * b) ** 3
    linear = [
        4.0767416621 * l_ - 3.3077115913 * m_ + 0.2309699292 * s_,
        -1.2684380046 * l_ + 2.6097574011 * m_ - 0.3413193965 * s_,
        -0.0041960863 * l_ - 0.7034186147 * m_ + 1.7076147010 * s_,
    ]
    if any(c < -1e-4 or c > 1 + 1e-4 for c in linear):
        return None

    def gamma(c):
        c = min(max(c, 0.0), 1.0)
        return 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055

    return [gamma(c) * 255 for c in linear]


def hex_color(rgb, alpha):
    out = "#" + "".join(f"{round(c):02x}" for c in rgb)
    return out if alpha >= 1 else out + f"{round(alpha * 255):02x}"


def mix(a, b, t):
    return [x + (y - x) * t for x, y in zip(a, b, strict=True)]


def split_selectors(selectors):
    """A selector list's selectors, keeping commas inside :is() and the like."""
    out, depth, current = [], 0, ""
    for char in selectors:
        depth += {"(": 1, ")": -1}.get(char, 0)
        if char == "," and depth == 0:
            out.append(current.strip())
            current = ""
        else:
            current += char
    return [*out, current.strip()]


def outrank(selector):
    """The selector with a doubled :root: above the base theme's, which loads after this."""
    return (
        ":root:root" + selector[len(":root") :]
        if selector.startswith(":root")
        else f":root:root {selector}"
    )


def unsaturated(stylesheets_dir, theme_css):
    """Rules overriding each saturating backdrop filter (property or variable) without it."""
    files = [
        *sorted(stylesheets_dir.glob("theme-next/**/*.css")),
        theme_css,
    ]
    declaration = re.compile(
        r"^((?:--[\w-]*)?backdrop-filter)\s*:\s*(.*saturate\(.*)$", re.DOTALL
    )
    rules = {}
    for path in files:
        css = read_css(path)
        # Walks the blocks: each declaration goes with its block's selector, nesting (`&`)
        # resolved, at-rules (@media...) passed through
        stack, text = [], ""
        for char in css:
            if char == "{":
                head, text = text.strip(), ""
                parent = stack[-1] if stack else None
                if head.startswith("@"):
                    stack.append(parent)
                elif parent is None:
                    stack.append(head)
                else:
                    stack.append(
                        ", ".join(
                            sel.replace("&", f":is({parent})")
                            if "&" in sel
                            else f":is({parent}) {sel}"
                            for sel in split_selectors(head)
                        )
                    )
            elif char in ";}":
                found = declaration.match(text.strip())
                if found and stack and stack[-1]:
                    name, value = found.groups()
                    value = re.sub(r"\s*saturate\([^)]*\)", "", value).strip() or "none"
                    rules.setdefault(stack[-1], []).append(f"  {name}: {value};")
                text = ""
                if char == "}" and stack:
                    stack.pop()
            else:
                text += char
    return [
        ",\n".join(outrank(sel) for sel in split_selectors(selectors))
        + " {\n"
        + "\n".join(body)
        + "\n}"
        for selectors, body in rules.items()
    ]


def main(stylesheets_dir, palette_json, flavor, accent, theme_base):
    stylesheets_dir = Path(stylesheets_dir)
    theme_css = stylesheets_dir / f"theme-{theme_base}.css"
    colors = json.loads(Path(palette_json).read_text())[flavor]["colors"]
    rgb_of = {name: [c["rgb"][k] for k in "rgb"] for name, c in colors.items()}

    css = read_css(theme_css)
    start = css.index("{", css.index(":root"))
    block = css[start + 1 : css.index("}", start)]
    declarations = re.findall(r"(--[\w-]+)\s*:\s*([^;]+);", block)
    values = dict(declarations)

    # The flavor's neutrals, dark to light, and the theme's lightness at each role
    ramp = sorted(NEUTRALS, key=lambda name: oklch(rgb_of[name])[0])
    anchors = sorted(
        (oklch(parse(values[f"--{var}"].strip())[0])[0], ramp.index(name))
        for var, name in ROLES.items()
    )

    def neutral(lightness):
        # Position on the ramp, linear between the anchors, then between its colours
        if lightness <= anchors[0][0]:
            position = anchors[0][1]
        elif lightness >= anchors[-1][0]:
            position = anchors[-1][1]
        else:
            (l0, p0), (l1, p1) = next(
                (a, b)
                for a, b in itertools.pairwise(anchors)
                if a[0] <= lightness <= b[0]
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
        name = min(
            HUES, key=lambda n: min(abs(hue - hue_of[n]), 360 - abs(hue - hue_of[n]))
        )
        rgb = rgb_of[name]
        target_lightness, target_chroma, target_hue = oklch(rgb)
        if abs(target_lightness - lightness) > LIGHTNESS_TOLERANCE:
            # The original's lightness, at the most chroma sRGB allows
            while (moved := from_oklch(lightness, target_chroma, target_hue)) is None:
                target_chroma *= 0.97
            rgb = moved
        return hex_color(rgb, alpha)

    print(
        f"/* Catppuccin {flavor} for Trilium's Next theme, from theme-{theme_base}.css */"
    )
    # Doubled: the base theme's stylesheet loads after this one
    print(":root:root {")
    for name, raw in declarations:
        value = raw.strip()
        # Colours inside url() (SVG data) are left alone
        new = "".join(
            part if part.startswith("url(") else COLOR.sub(remap, part)
            for part in URL.split(value)
        )
        if new != value:
            print(f"  {name}: {new};")
    for name, value in UNIVER.items():
        print(f"  --univer-{name}: {COLOR.sub(remap, value)};")
    print("}")

    for rule in unsaturated(stylesheets_dir, theme_css):
        print(rule)

    accent_hex, selection = colors[accent]["hex"], colors["overlay2"]["hex"]
    print(f""":root:root {{
  --link-color: {accent_hex};
  --link-hover-background: {accent_hex}24;
  --link-selection-outline-color: {accent_hex}85;
  --input-focus-outline-color: {accent_hex}91;
  --selection-background-color: {selection}40;
  --main-font-family: sans-serif;
  --monospace-font-family: monospace;
}}""")


if __name__ == "__main__":
    main(*sys.argv[1:])
