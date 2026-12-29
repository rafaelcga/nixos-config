"""Convert EasyEffects presets to Elgato Wave Link 3, for the Windows bundle.

Usage: wave_link.py <presets dir> <output dir>, with presets in input/ and output/.

EasyEffects' equalizer, compressor and limiter are LSP plugins, so their settings go
to LSP settings files (lsp/*.cfg), to load with Import settings in the same plugins'
VST3 builds. effects.txt lists the effects to add to each Wave Link channel.
"""

import json
import math
import sys
from pathlib import Path
from typing import Any

type Settings = dict[str, Any]
type Port = tuple[str, float | int | bool, bool]

# Ports, their option lists and the defaults of unset keys, as EasyEffects maps them:
# https://github.com/wwmm/easyeffects (src/*.cpp, src/*_preset.cpp, src/contents/kcfg)
# and the plugins define them: https://github.com/lsp-plugins (src/main/meta/*.cpp)
EQ_PLUGIN = "LSP Parametric Equalizer x16 Stereo"
COMPRESSOR_PLUGIN = "LSP Sidechain Compressor Stereo"
LIMITER_PLUGIN = "LSP Sidechain Limiter Stereo"
MONO_PLUGIN = "Airwindows Consolidated"
MAX_BANDS = 16

EQ_MODES = ["IIR", "FIR", "FFT", "SPM", "MP FIR", "MP FFT", "MP SPM"]
DECRAMP = ["Off", "x2", "x3", "x4", "x6", "x8"]
FILTER_TYPES = ["Off", "Bell", "Hi-pass", "Hi-shelf", "Lo-pass", "Lo-shelf", "Notch"]
FILTER_TYPES += ["Resonance", "Allpass", "Bandpass", "Ladder-pass", "Ladder-rej"]
FILTER_MODES = ["RLC (BT)", "RLC (MT)", "BWC (BT)", "BWC (MT)", "LRX (BT)", "LRX (MT)"]
FILTER_MODES += ["APO (DR)"]
SLOPES = ["x1", "x2", "x3", "x4"]

COMPRESSOR_MODES = ["Downward", "Upward", "Boosting"]
SIDECHAIN_TYPES = ["Feed-forward", "Feed-back", "External", "Link"]
SIDECHAIN_MODES = ["Peak", "RMS", "Low-Pass", "SMA"]
SIDECHAIN_SOURCES = ["Middle", "Side", "Left", "Right", "Min", "Max"]
SPLIT_SOURCES = ["Left/Right", "Right/Left", "Mid/Side", "Side/Mid", "Min", "Max"]
FILTER_SLOPES = ["Off", "12 dB/oct", "24 dB/oct", "36 dB/oct"]

LIMITER_MODES = [f"{s} {k}" for s in ("Herm", "Exp", "Line")
                 for k in ("Thin", "Wide", "Tail", "Duck")]
OVERSAMPLING = ["None"] + [f"{kind} x{n}/{bits} bit" for kind in ("Half", "Full")
                           for n in (2, 3, 4, 6, 8) for bits in (16, 24)]
OVERSAMPLING += ["True Peak/16 bit", "True Peak/24 bit"]
DITHERING = ["None", "7bit", "8bit", "11bit", "12bit", "15bit", "16bit", "23bit", "24bit"]
LIMITER_SIDECHAINS = ["Internal", "External", "Link"]

# EasyEffects turns gains at or below this into silence
MINUS_INF = -80.01
MIX_GAINS = ["input-to-sidechain", "input-to-link", "sidechain-to-input"]
MIX_GAINS += ["sidechain-to-link", "link-to-input", "link-to-sidechain"]
MIX_PORTS = ["in2sc", "in2lk", "sc2in", "sc2lk", "lk2in", "lk2sc"]

SOURCES = {"input": "mic", "output": "speakers"}
STEREO = "LR > LR (Stereo Default)"
MONO_LEFT = "LR > LL (Mono Left Channel)"


class ExportError(Exception):
    """The preset can't be reproduced in Wave Link."""


def option(options: list[str], value: str, what: str) -> int:
    if value not in options:
        raise ExportError(f"no {what} {value} in the LSP plugin")
    return options.index(value)


def db(port: str, value: float, silent_below: bool = False) -> Port:
    """A gain port, written in dB; -inf where EasyEffects would mute it."""
    if silent_below and value <= MINUS_INF:
        value = -math.inf
    return (port, value, True)


def equalizer(fx: Settings) -> list[Port]:
    left, right = (
        [fx[side][f"band{i}"] for i in range(fx["num-bands"])]
        for side in ("left", "right")
    )
    if fx.get("split-channels") and left != right:
        raise ExportError(f"{EQ_PLUGIN} can't equalize left and right separately")
    if fx.get("pitch-left", 0) != fx.get("pitch-right", 0):
        raise ExportError(f"{EQ_PLUGIN} can't shift left and right separately")
    if len(left) > MAX_BANDS:
        raise ExportError(f"{len(left)} EQ bands, but {EQ_PLUGIN} has {MAX_BANDS}")

    ports: list[Port] = [
        db("g_in", fx.get("input-gain", 0)),
        db("g_out", fx.get("output-gain", 0)),
        ("mode", option(EQ_MODES, fx.get("mode", "IIR"), "EQ mode"), False),
        ("decramp", option(DECRAMP, fx.get("decramp", "Off"), "decramping"), False),
        ("bal", fx.get("balance", 0), False),
        ("frqs", fx.get("pitch-left", 0), False),
    ]
    for i in range(MAX_BANDS):
        if i >= len(left):
            ports.append((f"ft_{i}", 0, False))
            continue
        band = left[i]
        ports += [
            (f"ft_{i}", option(FILTER_TYPES, band.get("type", "Bell"), "filter"), False),
            (f"fm_{i}", option(FILTER_MODES, band.get("mode", "RLC (BT)"), "mode"), False),
            (f"s_{i}", option(SLOPES, band.get("slope", "x1"), "slope"), False),
            (f"xs_{i}", band.get("solo", False), False),
            (f"xm_{i}", band.get("mute", False), False),
            (f"f_{i}", band["frequency"], False),
            (f"w_{i}", band.get("width", 4), False),
            db(f"g_{i}", band.get("gain", 0)),
            (f"q_{i}", band["q"], False),
        ]
    return ports


def compressor(fx: Settings) -> list[Port]:
    sc = fx.get("sidechain", {})
    ports: list[Port] = [
        db("g_in", fx.get("input-gain", 0)),
        db("g_out", fx.get("output-gain", 0)),
        ("cm", option(COMPRESSOR_MODES, fx.get("mode", "Downward"), "mode"), False),
        ("sct", option(SIDECHAIN_TYPES, sc.get("type", "Feed-forward"), "sidechain"), False),
        ("scm", option(SIDECHAIN_MODES, sc.get("mode", "Peak"), "sidechain mode"), False),
        ("scs", option(SIDECHAIN_SOURCES, sc.get("source", "Middle"), "source"), False),
        ("sscs", option(SPLIT_SOURCES, sc.get("stereo-split-source", "Left/Right"),
                        "split source"), False),
        ("ssplit", fx.get("stereo-split", False), False),
        ("scl", False, False),
        db("scp", sc.get("preamp", 0), True),
        ("scr", sc.get("reactivity", 10), False),
        ("sla", sc.get("lookahead", 0), False),
        ("shpm", option(FILTER_SLOPES, fx.get("hpf-mode", "Off"), "filter slope"), False),
        ("shpf", fx.get("hpf-frequency", 10), False),
        ("slpm", option(FILTER_SLOPES, fx.get("lpf-mode", "Off"), "filter slope"), False),
        ("slpf", fx.get("lpf-frequency", 20000), False),
        db("al", fx.get("threshold", -12)),
        ("at", fx.get("attack", 20), False),
        db("rrl", fx.get("release-threshold", MINUS_INF), True),
        ("rt", fx.get("release", 100), False),
        ("hold", fx.get("hold", 0), False),
        ("cr", fx.get("ratio", 4), False),
        db("kn", fx.get("knee", -6)),
        db("bth", fx.get("boost-threshold", -72)),
        db("bsa", fx.get("boost-amount", 6)),
        db("mk", fx.get("makeup", 0)),
        db("cdr", fx.get("dry", MINUS_INF), True),
        db("cwt", fx.get("wet", 0), True),
        ("cdw", fx.get("dry-wet-balance", 100), False),
    ]
    ports += [db(p, fx.get(k, MINUS_INF), True) for k, p in zip(MIX_GAINS, MIX_PORTS)]
    return ports


def limiter(fx: Settings) -> list[Port]:
    ports: list[Port] = [
        db("g_in", fx.get("input-gain", 0)),
        db("g_out", fx.get("output-gain", 0)),
        ("mode", option(LIMITER_MODES, fx.get("mode", "Herm Thin"), "mode"), False),
        ("ovs", option(OVERSAMPLING, fx.get("oversampling", "None"), "oversampling"), False),
        ("dith", option(DITHERING, fx.get("dithering", "None"), "dithering"), False),
        ("extsc", option(LIMITER_SIDECHAINS, fx.get("sidechain-type", "Internal"),
                         "sidechain"), False),
        ("lk", fx.get("lookahead", 5), False),
        ("at", fx.get("attack", 5), False),
        ("rt", fx.get("release", 5), False),
        db("th", fx.get("threshold", 0)),
        ("boost", fx.get("gain-boost", True), False),
        db("scp", fx.get("sidechain-preamp", 0), True),
        ("slink", fx.get("stereo-link", 100), False),
        ("alr", fx.get("alr", False), False),
        ("alr_at", fx.get("alr-attack", 5), False),
        ("alr_rt", fx.get("alr-release", 50), False),
        db("knee", fx.get("alr-knee", 0)),
        ("smooth", fx.get("alr-knee-smooth", -5), False),
    ]
    ports += [db(p, fx.get(k, MINUS_INF), True) for k, p in zip(MIX_GAINS, MIX_PORTS)]
    return ports


def lsp_config(title: str, plugin: str, ports: list[Port]) -> str:
    lines = [f"# {title}: load in {plugin} with Import settings", ""]
    for port, value, is_db in ports:
        if isinstance(value, bool):
            text = "true" if value else "false"
        elif is_db:
            text = "-inf db" if value == -math.inf else f"{float(value):.4f} db"
        elif isinstance(value, int):
            text = str(value)
        else:
            text = f"{float(value):.6g}"
        lines.append(f"{port} = {text}")
    return "\n".join([*lines, ""])


LSP_EFFECTS = {
    "equalizer": (EQ_PLUGIN, equalizer),
    "compressor": (COMPRESSOR_PLUGIN, compressor),
    "limiter": (LIMITER_PLUGIN, limiter),
}


def convert(
    name: str, source: str, preset: Settings
) -> tuple[dict[str, str], list[str]]:
    """Return the LSP settings files, by name, and the lines for effects.txt."""
    configs: dict[str, str] = {}
    steps: list[list[str]] = []
    for plugin in preset["plugins_order"]:
        fx = preset[plugin]
        kind, _, _ = plugin.partition("#")
        if fx.get("bypass"):
            continue
        if kind in LSP_EFFECTS:
            effect, ports = LSP_EFFECTS[kind]
            file = f"{name} {SOURCES[source]} {len(steps) + 1} {kind}.cfg"
            configs[file] = lsp_config(file.removesuffix(".cfg"), effect, ports(fx))
            steps.append([effect, f'Import settings: "{file}"'])
        elif kind in ("deepfilternet", "rnnoise"):
            steps.append(["Voice Focus (built in), set by ear"])
        elif kind == "stereo_tools":
            mode = fx.get("mode", STEREO)
            if mode == STEREO:
                continue
            if mode != MONO_LEFT:
                raise ExportError(f"no equivalent known for the channel mode {mode}")
            steps.append([MONO_PLUGIN, "Pick LeftoMono in its list; it has no settings"])
        else:
            raise ExportError(f"no equivalent known for the effect {kind}")

    lines = [f"== {name} ({SOURCES[source]}) =="]
    for number, (first, *rest) in enumerate(steps, 1):
        lines += [f"{number}. {first}", *(f"   {line}" for line in rest)]
    return configs, [*lines, ""]


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\r\n")


def main() -> None:
    source_dir, output_dir = map(Path, sys.argv[1:])
    sheet = [
        "Wave Link: add these effects to the channel, in this order.",
        "Import settings is in each LSP plugin's window, under its top-left menu.",
        "",
    ]
    for source in SOURCES:
        for path in sorted((source_dir / source).glob("*.json")):
            preset = json.loads(path.read_text(encoding="utf-8"))[source]
            try:
                configs, lines = convert(path.stem, source, preset)
            except ExportError as error:
                sys.exit(f"EasyEffects preset {path.stem} ({source}): {error}")
            for file, text in configs.items():
                write(output_dir / "lsp" / file, text)
            sheet += lines
    write(output_dir / "effects.txt", "\n".join(sheet))


if __name__ == "__main__":
    main()
