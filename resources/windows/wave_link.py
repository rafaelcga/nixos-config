"""Convert EasyEffects presets to Elgato Wave Link 3, for the Windows bundle.

Usage: wave_link.py <presets dir> <output dir>, with presets in input/ and output/.

EasyEffects' equalizer, compressor and limiter are LSP plugins, so their settings go
to LSP settings files (lsp/*.cfg), to import in the VST3 builds of the same plugins.
DeepFilterNet's are the defaults of the VST3 built by the windows-bundle workflow.
effects.txt lists the effects to add to each Wave Link channel.
"""

import json
import sys
from collections.abc import Callable, Iterator
from pathlib import Path
from typing import Any

type Ports = dict[str, str]  # LSP port -> value, as written in a settings file

# Ports, options and the defaults of unset keys are those of EasyEffects 8.3.3
# (src/*.cpp, src/*_preset.cpp, src/contents/kcfg) and LSP 1.2.38 (src/main/meta):
# https://github.com/wwmm/easyeffects, https://github.com/lsp-plugins
MAX_BANDS = 16
EQ_MODES = ["IIR", "FIR", "FFT", "SPM", "MP FIR", "MP FFT", "MP SPM"]
EQ_DECRAMP = ["Off", "x2", "x3", "x4", "x6", "x8"]
# fmt: off
BAND_TYPES = [
    "Off", "Bell", "Hi-pass", "Hi-shelf", "Lo-pass", "Lo-shelf", "Notch",
    "Resonance", "Allpass", "Bandpass", "Ladder-pass", "Ladder-rej",
]
BAND_MODES = [
    "RLC (BT)", "RLC (MT)", "BWC (BT)", "BWC (MT)", "LRX (BT)", "LRX (MT)", "APO (DR)",
]
# fmt: on
BAND_SLOPES = ["x1", "x2", "x3", "x4"]

COMPRESSOR_MODES = ["Downward", "Upward", "Boosting"]
COMPRESSOR_SIDECHAINS = ["Feed-forward", "Feed-back", "External", "Link"]
SIDECHAIN_MODES = ["Peak", "RMS", "Low-Pass", "SMA"]
SIDECHAIN_SOURCES = ["Middle", "Side", "Left", "Right", "Min", "Max"]
SPLIT_SOURCES = ["Left/Right", "Right/Left", "Mid/Side", "Side/Mid", "Min", "Max"]
FILTER_SLOPES = ["Off", "12 dB/oct", "24 dB/oct", "36 dB/oct"]

LIMITER_MODES = [
    f"{curve} {shape}"
    for curve in ("Herm", "Exp", "Line")
    for shape in ("Thin", "Wide", "Tail", "Duck")
]
OVERSAMPLING = [
    "None",
    *(
        f"{kind} x{factor}/{bits} bit"
        for kind in ("Half", "Full")
        for factor in (2, 3, 4, 6, 8)
        for bits in (16, 24)
    ),
    "True Peak/16 bit",
    "True Peak/24 bit",
]
DITHERING = ["None", *(f"{bits}bit" for bits in (7, 8, 11, 12, 15, 16, 23, 24))]
LIMITER_SIDECHAINS = ["Internal", "External", "Link"]

UNSET_GAIN = -80.01  # Default of the gains that are off, in dB
SILENCE = -100  # EasyEffects mutes these gains from here down

# EasyEffects' defaults, which the workflow builds into the VST3
DEEPFILTERNET_FIXED = {
    "input-gain": 0,
    "output-gain": 0,
    "model": "DeepFilterNet",
    "mono-processing": False,
    "min-processing-threshold": -10,
    "max-erb-processing-threshold": 30,
    "max-df-processing-threshold": 20,
    "min-processing-buffer": 0,
}
DEEPFILTERNET_KNOBS = {
    "attenuation-limit": ("Denoise Amount", 100),
    "post-filter-beta": ("Post Filter", 0.02),
}

SOURCES = {"input": "mic", "output": "speakers"}


class ExportError(Exception):
    """The preset can't be reproduced in Wave Link."""


class Settings(dict[str, Any]):
    """An effect's settings, which knows those that weren't read."""

    def __init__(self, data: dict[str, Any]) -> None:
        super().__init__(
            (key, Settings(value) if isinstance(value, dict) else value)
            for key, value in data.items()
        )
        self.read: set[str] = set()

    def __getitem__(self, key: str) -> Any:
        self.read.add(key)
        return super().__getitem__(key)

    def get(self, key: str, default: Any = None) -> Any:
        self.read.add(key)
        return super().get(key, default)

    def unread(self) -> Iterator[str]:
        for key, value in self.items():
            if key not in self.read:
                yield key
            elif isinstance(value, Settings):
                yield from (f"{key}.{name}" for name in value.unread())


def number(value: float) -> str:
    return repr(float(value))


def switch(value: bool) -> str:
    return "true" if value else "false"


def option(options: list[str], value: str) -> str:
    if value not in options:
        raise ExportError(f"{value!r} is none of {', '.join(options)}")
    return str(options.index(value))


def gain(value: float) -> str:
    return f"{number(value)} db"


def mutable_gain(value: float) -> str:
    return "-inf db" if value <= SILENCE else gain(value)


def common_gains(fx: Settings) -> Ports:
    return {
        "g_in": gain(fx.get("input-gain", 0)),
        "g_out": gain(fx.get("output-gain", 0)),
    }


def sidechain_mix(fx: Settings) -> Ports:
    keys = {
        "in2sc": "input-to-sidechain",
        "in2lk": "input-to-link",
        "sc2in": "sidechain-to-input",
        "sc2lk": "sidechain-to-link",
        "lk2in": "link-to-input",
        "lk2sc": "link-to-sidechain",
    }
    return {port: mutable_gain(fx.get(key, UNSET_GAIN)) for port, key in keys.items()}


def equalizer(fx: Settings) -> Ports:
    # EasyEffects uses the left channel's bands for both unless they're split
    if fx.get("split-channels") and fx["left"] != fx["right"]:
        raise ExportError("left and right are equalized separately")
    fx.pop("right", None)
    left = [fx["left"][f"band{i}"] for i in range(fx["num-bands"])]
    pitch = fx.get("pitch-left", 0)
    if pitch != fx.get("pitch-right", 0):
        raise ExportError("left and right are pitched separately")
    if len(left) > MAX_BANDS:
        raise ExportError(f"{len(left)} bands, over the plugin's {MAX_BANDS}")

    ports = {
        **common_gains(fx),
        "mode": option(EQ_MODES, fx.get("mode", "IIR")),
        "decramp": option(EQ_DECRAMP, fx.get("decramp", "Off")),
        "bal": number(fx.get("balance", 0)),
        "frqs": number(pitch),
    }
    for i, band in enumerate(left):
        ports |= {
            f"ft_{i}": option(BAND_TYPES, band.get("type", "Bell")),
            f"fm_{i}": option(BAND_MODES, band.get("mode", "RLC (BT)")),
            f"s_{i}": option(BAND_SLOPES, band.get("slope", "x1")),
            f"xs_{i}": switch(band.get("solo", False)),
            f"xm_{i}": switch(band.get("mute", False)),
            f"f_{i}": number(band["frequency"]),
            f"w_{i}": number(band.get("width", 4)),
            f"g_{i}": gain(band.get("gain", 0)),
            f"q_{i}": number(band["q"]),
        }
    unused = range(len(left), MAX_BANDS)
    return ports | {f"ft_{i}": option(BAND_TYPES, "Off") for i in unused}


def compressor(fx: Settings) -> Ports:
    sidechain = fx.get("sidechain", Settings({}))
    split_source = sidechain.get("stereo-split-source", "Left/Right")
    return {
        **common_gains(fx),
        "cm": option(COMPRESSOR_MODES, fx.get("mode", "Downward")),
        "al": gain(fx.get("threshold", -12)),
        "at": number(fx.get("attack", 20)),
        "rrl": mutable_gain(fx.get("release-threshold", UNSET_GAIN)),
        "rt": number(fx.get("release", 100)),
        "hold": number(fx.get("hold", 0)),
        "cr": number(fx.get("ratio", 4)),
        "kn": gain(fx.get("knee", -6)),
        "bth": gain(fx.get("boost-threshold", -72)),
        "bsa": gain(fx.get("boost-amount", 6)),
        "mk": gain(fx.get("makeup", 0)),
        "cdr": mutable_gain(fx.get("dry", UNSET_GAIN)),
        "cwt": mutable_gain(fx.get("wet", 0)),
        "cdw": number(fx.get("dry-wet-balance", 100)),
        "sct": option(COMPRESSOR_SIDECHAINS, sidechain.get("type", "Feed-forward")),
        "scm": option(SIDECHAIN_MODES, sidechain.get("mode", "Peak")),
        "scs": option(SIDECHAIN_SOURCES, sidechain.get("source", "Middle")),
        "sscs": option(SPLIT_SOURCES, split_source),
        "ssplit": switch(fx.get("stereo-split", False)),
        "scl": switch(False),
        "scp": mutable_gain(sidechain.get("preamp", 0)),
        "scr": number(sidechain.get("reactivity", 10)),
        "sla": number(sidechain.get("lookahead", 0)),
        "shpm": option(FILTER_SLOPES, fx.get("hpf-mode", "Off")),
        "shpf": number(fx.get("hpf-frequency", 10)),
        "slpm": option(FILTER_SLOPES, fx.get("lpf-mode", "Off")),
        "slpf": number(fx.get("lpf-frequency", 20000)),
        **sidechain_mix(fx),
    }


def limiter(fx: Settings) -> Ports:
    return {
        **common_gains(fx),
        "mode": option(LIMITER_MODES, fx.get("mode", "Herm Thin")),
        "th": gain(fx.get("threshold", 0)),
        "boost": switch(fx.get("gain-boost", True)),
        "lk": number(fx.get("lookahead", 5)),
        "at": number(fx.get("attack", 5)),
        "rt": number(fx.get("release", 5)),
        "ovs": option(OVERSAMPLING, fx.get("oversampling", "None")),
        "dith": option(DITHERING, fx.get("dithering", "None")),
        "slink": number(fx.get("stereo-link", 100)),
        "alr": switch(fx.get("alr", False)),
        "alr_at": number(fx.get("alr-attack", 5)),
        "alr_rt": number(fx.get("alr-release", 50)),
        "knee": gain(fx.get("alr-knee", 0)),
        "smooth": number(fx.get("alr-knee-smooth", -5)),
        "extsc": option(LIMITER_SIDECHAINS, fx.get("sidechain-type", "Internal")),
        "scp": mutable_gain(fx.get("sidechain-preamp", 0)),
        **sidechain_mix(fx),
    }


# Names as Wave Link lists them. EasyEffects uses the sidechain versions too
LSP_EFFECTS: dict[str, tuple[str, Callable[[Settings], Ports]]] = {
    "equalizer": ("Parametric Equalizer x16 Stereo", equalizer),
    "compressor": ("Sidechain Compressor Stereo", compressor),
    "limiter": ("Sidechain Limiter Stereo", limiter),
}


def deepfilternet(fx: Settings) -> list[str]:
    for key, built in DEEPFILTERNET_FIXED.items():
        if (value := fx.get(key, built)) != built:
            raise ExportError(f"{key} is {value}, but the VST3 is built with {built}")
    knobs = [
        f"Set {knob} to {value}"
        for key, (knob, built) in DEEPFILTERNET_KNOBS.items()
        if (value := fx.get(key, built)) != built
    ]
    if unknown := list(fx.unread()):
        raise ExportError(f"unknown settings: {', '.join(unknown)}")
    return ["DeepFilterNet", *(knobs or ["Leave its settings as they are"])]


def other_effect(kind: str, fx: Settings) -> list[str]:
    """Return what to add in Wave Link for an effect that isn't an LSP plugin."""
    match kind, fx.get("mode"):
        case "deepfilternet", None:
            return deepfilternet(fx)
        case "stereo_tools", None | "LR > LR (Stereo Default)":
            return []
        case "stereo_tools", "LR > LL (Mono Left Channel)":
            return ["Airwindows Consolidated", "Pick LeftoMono; it has no settings"]
        case "stereo_tools", mode:
            raise ExportError(f"no equivalent known for the channel mode {mode}")
    raise ExportError("no equivalent known")


def convert(
    name: str, source: str, preset: dict[str, Any]
) -> tuple[dict[str, str], list[str]]:
    """Return the LSP settings files, by name, and the lines for effects.txt."""
    files: dict[str, str] = {}
    steps: list[list[str]] = []
    for plugin in preset["plugins_order"]:
        fx = Settings(preset[plugin])
        if fx.get("bypass"):
            continue
        kind = plugin.partition("#")[0]
        try:
            if kind in LSP_EFFECTS:
                title, get_ports = LSP_EFFECTS[kind]
                ports = get_ports(fx)
                if unknown := list(fx.unread()):
                    raise ExportError(f"unknown settings: {', '.join(unknown)}")
                file = f"{name} {SOURCES[source]} {len(steps) + 1} {kind}.cfg"
                lines = [f"{port} = {value}" for port, value in ports.items()]
                files[file] = "\n".join([f"# LSP {title}", *lines, ""])
                step = [f"{title} (LSP)", f'Import "{file}"']
            else:
                step = other_effect(kind, fx)
        except ExportError as error:
            raise ExportError(f"{plugin}: {error}") from error
        if step:
            steps.append(step)

    lines = [f"== {name} ({SOURCES[source]}) =="]
    for index, (first, *rest) in enumerate(steps, 1):
        lines += [f"{index}. {first}", *(f"   {line}" for line in rest)]
    return files, [*lines, ""]


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\r\n")


def main() -> None:
    source_dir, output_dir = map(Path, sys.argv[1:])
    sheet = [
        "Wave Link: add these effects to the channel, in this order.",
        "To import a file, open the plugin's window and its menu, then choose",
        "Import > Import settings from file. The files are next to this one.",
        "",
    ]
    for source in SOURCES:
        for path in sorted((source_dir / source).glob("*.json")):
            preset = json.loads(path.read_text(encoding="utf-8"))[source]
            try:
                files, lines = convert(path.stem, source, preset)
            except ExportError as error:
                sys.exit(f"EasyEffects preset {path.stem} ({source}): {error}")
            for file, text in files.items():
                write(output_dir / "lsp" / file, text)
            sheet += lines
    write(output_dir / "effects.txt", "\n".join(sheet))


if __name__ == "__main__":
    main()
