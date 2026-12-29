"""Convert EasyEffects presets to Elgato Wave Link 3, for the Windows bundle.

Usage: wave_link.py <presets dir> <output dir>, with presets in input/ and output/.

Equalizers become Elgato EQ presets (eq/*.xml). Wave Link can't import the other
effects, so their settings go to effects.txt, to be typed in.
"""

import json
import sys
from pathlib import Path
from typing import Any
from xml.sax.saxutils import quoteattr

type Settings = dict[str, Any]

# Preset format, type order and ranges, all measured on the plugin:
# https://github.com/davidboulay/pipemic/pull/8 (crates/pipemicd/src/eq.rs)
# https://github.com/brandonkthomas/elgato-wave-link-linux-recomp (engine/src/effects/ElgatoEq.cpp)
MAX_BANDS = 8
FILTER_TYPES = {"Hi-pass": 0, "Lo-shelf": 1, "Bell": 2, "Hi-shelf": 3, "Lo-pass": 4}
RANGES = {"frequency": (20, 20000), "q": (0.1, 10), "gain": (-12, 12)}
FLAT_BAND: Settings = {"type": "Bell", "frequency": 1000, "q": 1, "gain": 0}

SOURCES = {"input": "mic", "output": "speakers"}
STEREO = "LR > LR (Stereo Default)"


class ExportError(Exception):
    """The preset can't be reproduced in Wave Link."""


def read_bands(eq: Settings) -> list[Settings]:
    left, right = (
        [eq[side][f"band{i}"] for i in range(eq["num-bands"])]
        for side in ("left", "right")
    )
    if eq.get("split-channels") and left != right:
        raise ExportError("Elgato EQ can't equalize left and right separately")

    bands = [band for band in left if band["type"] != "Off"]
    if len(bands) > MAX_BANDS:
        raise ExportError(f"{len(bands)} EQ bands, but Elgato EQ has {MAX_BANDS}")
    for band in bands:
        if band["type"] not in FILTER_TYPES:
            raise ExportError(f"Elgato EQ has no {band['type']} filter")
        # Only this mode and slope use the same filter formulas as Elgato EQ
        if (band["mode"], band["slope"]) != ("APO (DR)", "x1"):
            raise ExportError("Elgato EQ only matches EQ bands in mode APO (DR) x1")
        if band.get("solo"):
            raise ExportError("Elgato EQ can't solo a band")
        for key, (low, high) in RANGES.items():
            if not low <= band[key] <= high:
                raise ExportError(f"EQ {key} {band[key]} is outside {low} to {high}")
    return bands


def eq_preset(name: str, bands: list[Settings]) -> str:
    lines = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        "<Preset>",
        f'  <Info Name={quoteattr(name)} Position="1"/>',
        "  <Parameters>",
    ]
    for i in range(MAX_BANDS):
        used = i < len(bands)
        band = bands[i] if used else FLAT_BAND
        params = {
            "Bypass": band.get("mute", False),
            "Frequency": band["frequency"],
            "Gain": 10 ** (band["gain"] / 20),
            "Quality": band["q"],
            "Type": FILTER_TYPES[band["type"]],
            "Visible": used,
        }
        lines += [
            f'    <PARAM id="Band {i + 1} Filter {key}" value="{float(value)}"/>'
            for key, value in params.items()
        ]
    return "\n".join([*lines, "  </Parameters>", "</Preset>", ""])


def describe(kind: str, fx: Settings) -> list[str]:
    """Return what to set in Wave Link for an effect other than the equalizer."""
    match kind:
        case "compressor":
            if fx["mode"] != "Downward":
                raise ExportError(f"Elgato Compressor has no {fx['mode']} mode")
            return [
                "Elgato Compressor (close, not identical)",
                f"Threshold {fx['threshold']} dB, ratio {fx['ratio']}:1",
                f"Attack {fx['attack']} ms, release {fx['release']} ms",
                f"Gain {fx.get('makeup', 0):+} dB, automatic make-up off",
            ]
        case "limiter":
            return [
                "LoudMax (installed by install.ps1)",
                f"Ceiling {fx['threshold']} dB, no added gain",
            ]
        case "deepfilternet" | "rnnoise":
            return ["Voice Focus or Elgato Noise Removal, set by ear"]
        case "stereo_tools":
            mode = fx.get("mode", STEREO)
            if mode == STEREO:
                return []
            return [
                f"No equivalent for the channel mode {mode}",
                "Check that both ears hear the sound",
            ]
    raise ExportError(f"no equivalent known for the effect {kind}")


def convert(
    name: str, source: str, preset: Settings
) -> tuple[dict[str, str], list[str]]:
    """Return the Elgato EQ presets, by name, and the lines for effects.txt."""
    presets: dict[str, str] = {}
    steps: list[list[str]] = []
    for plugin in preset["plugins_order"]:
        fx = preset[plugin]
        kind, _, instance = plugin.partition("#")
        if fx.get("bypass"):
            continue
        if kind == "equalizer":
            suffix = "" if instance == "0" else f" {int(instance) + 1}"
            title = f"{name} {SOURCES[source]}{suffix}"
            presets[title] = eq_preset(title, read_bands(fx))
            step = [f'Elgato EQ, preset "{title}"']
        else:
            step = describe(kind, fx)
        gain = fx.get("input-gain", 0) + fx.get("output-gain", 0)
        if gain:
            step.append(f"Also change the level by {gain:+} dB: the effect can't")
        if step:
            steps.append(step)

    lines = [f"== {name} ({SOURCES[source]}) =="]
    for number, (first, *rest) in enumerate(steps, 1):
        lines += [f"{number}. {first}", *(f"   {line}" for line in rest)]
    return presets, [*lines, ""]


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\r\n")


def main() -> None:
    source_dir, output_dir = map(Path, sys.argv[1:])
    sheet = ["Wave Link: add these effects to the channel, in this order.", ""]
    for source in SOURCES:
        for path in sorted((source_dir / source).glob("*.json")):
            preset = json.loads(path.read_text(encoding="utf-8"))[source]
            try:
                presets, lines = convert(path.stem, source, preset)
            except ExportError as error:
                sys.exit(f"EasyEffects preset {path.stem} ({source}): {error}")
            for title, xml in presets.items():
                write(output_dir / "eq" / f"{title}.xml", xml)
            sheet += lines
    write(output_dir / "effects.txt", "\n".join(sheet))


if __name__ == "__main__":
    main()
