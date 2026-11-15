#!/usr/bin/env python3
"""Pack the ink icon export (pipeline/icon-motion/out/export/ink-icons.json, written by the ink engine's
exporter) into the two resources RIcon reads:

  RInkStills.bin  every icon's still outline (the rest frame), raw, read at first draw
  RInkTracks.bin  every motion track, 65 steps of shader primitives each, raw DEFLATE (Apple's .zlib)

usage: python3 tools/ink/pack_ink.py <ink-icons.json> <out dir>

Format (little-endian). Stills: "INKS", u32 version 1, u32 icon count; per icon: u16 name length,
name (UTF-8), u32 subpath count; per subpath: u32 point count, then x, y as f32 on the 24 grid.
Tracks (before deflate): "INKT", u32 version 1, u32 track count; per track: name, from, to (u16 + UTF-8,
empty for none), u8 kind (0 pair, 1 act, 2 arrive, 3 ambient, 4 drive, 5 select), u8 timing (0 driven:
the app supplies the curve, 1 baked: played straight over ms), u8 weighted (1: the stroke weight is in
the track), u8 pad, f32 ms, u32 step count; per step: u32 primitive floats, u32 edge floats, f32 morph,
f32 neck curve, then the primitive floats and the edge floats.
"""
import json, re, struct, sys, zlib, os

KINDS = {"pair": 0, "act": 1, "arrive": 2, "ambient": 3, "drive": 4, "select": 5}


def name(s):
    b = (s or "").encode()
    return struct.pack("<H", len(b)) + b


def subpaths(d):
    out, cur = [], None
    for cmd, nums in re.findall(r"([MLZ])([^MLZ]*)", d):
        v = [float(x) for x in re.split(r"[ ,]+", nums.strip()) if x]
        if cmd == "M":
            cur = list(zip(v[0::2], v[1::2]))
            out.append(cur)
        elif cmd == "L":
            cur.extend(zip(v[0::2], v[1::2]))
    return [s for s in out if len(s) >= 3]


def main(src, dst):
    data = json.load(open(src))
    stills = bytearray(b"INKS" + struct.pack("<II", 1, len(data["icons"])))
    for icon, v in sorted(data["icons"].items()):
        subs = subpaths(v["still"])
        stills += name(icon) + struct.pack("<I", len(subs))
        for s in subs:
            stills += struct.pack("<I", len(s)) + struct.pack("<%df" % (2 * len(s)), *[c for p in s for c in p])
    tracks = bytearray(b"INKT" + struct.pack("<II", 1, len(data["tracks"])))
    for key, t in sorted(data["tracks"].items()):
        icon = key.split("/")[0]
        kind = t["kind"]
        frm = t.get("from") or (icon if kind == "pair" else "")
        to = t.get("to") or (icon if t.get("from") else "")
        tracks += name(key) + name(frm) + name(to)
        tracks += struct.pack("<BBBBfI", KINDS[kind], 0 if t["timing"] == "driven" else 1, 1 if t.get("weight") else 0, 0, float(t["ms"]), len(t["steps"]))
        for s in t["steps"]:
            p, e = s["p"], s["e"]
            tracks += struct.pack("<IIff", len(p), len(e), float(s.get("m", 0)), float(s.get("k", 1)))
            tracks += struct.pack("<%df" % len(p), *p) + struct.pack("<%df" % len(e), *e)
    deflate = zlib.compressobj(9, zlib.DEFLATED, -15)
    packed = deflate.compress(bytes(tracks)) + deflate.flush()
    os.makedirs(dst, exist_ok=True)
    open(os.path.join(dst, "RInkStills.bin"), "wb").write(stills)
    open(os.path.join(dst, "RInkTracks.bin"), "wb").write(packed)
    print("icons %d (%d bytes) · tracks %d (%d bytes raw, %d deflated)" % (len(data["icons"]), len(stills), len(data["tracks"]), len(tracks), len(packed)))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
