# Colour math for a palette that stays readable: WCAG 2 relative luminance and
# contrast, on `{ r, g, b }` attrsets of 0-255 integers
lib: rec {
  channels = [
    "r"
    "g"
    "b"
  ];

  toHex =
    c:
    "#"
    + lib.concatMapStrings (
      ch: lib.toLower (lib.fixedWidthString 2 "0" (lib.toHexString c.${ch}))
    ) channels;

  # `a` moved `t` of the way towards `b`
  mix =
    a: b: t:
    lib.genAttrs channels (ch: builtins.floor (a.${ch} * (1 - t) + b.${ch} * t + 0.5));

  # x^(1/5) for x in (0, 1], by Newton's method: Nix has no pow
  root5 = x: lib.foldl' (y: _: (4 * y + x / (y * y * y * y)) / 5) 1.0 (lib.range 1 30);

  # sRGB channel to linear light: ((s + 0.055) / 1.055)^2.4, as t^2 * (t^2)^(1/5)
  linear =
    c:
    let
      s = c / 255.0;
      t = (s + 0.055) / 1.055;
    in
    if s <= 0.04045 then s / 12.92 else t * t * root5 (t * t);

  luminance = c: 0.2126 * linear c.r + 0.7152 * linear c.g + 0.0722 * linear c.b;

  contrast =
    a: b:
    let
      la = luminance a;
      lb = luminance b;
    in
    (lib.max la lb + 0.05) / (lib.min la lb + 0.05);

  # 0, 0.05, ..., 1
  steps = map (i: i / 20.0) (lib.range 0 20);

  # `c` moved the least towards `to` that has `min` contrast against each of
  # `against`: `to` itself if nothing short of it does
  towards =
    to: min: against: c:
    lib.findFirst (x: lib.all (b: contrast x b >= min) against) to (map (mix c to) steps);

  # `bg` tinted towards `c` by at most `max`, as much as keeps `min` contrast with `fg`
  tint =
    fg: min: max: c: bg:
    lib.findFirst (x: contrast fg x >= min) bg (map (t: mix bg c (max - t * max)) steps);
}
