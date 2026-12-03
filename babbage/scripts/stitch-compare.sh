#!/usr/bin/env bash
set -euo pipefail

python3 - "$@" <<'PY'
from __future__ import annotations

import pathlib
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

BG_RGBA = bytes((24, 24, 27, 255))        # #18181b
BORDER_RGBA = bytes((63, 63, 70, 255))    # #3f3f46
BEFORE_RGBA = bytes((251, 191, 36, 255))  # #fbbf24
AFTER_RGBA = bytes((52, 211, 153, 255))   # #34d399

FONT_5X7 = {
    " ": ("00000", "00000", "00000", "00000", "00000", "00000", "00000"),
    "A": ("01110", "10001", "10001", "11111", "10001", "10001", "10001"),
    "B": ("11110", "10001", "10001", "11110", "10001", "10001", "11110"),
    "E": ("11111", "10000", "10000", "11110", "10000", "10000", "11111"),
    "F": ("11111", "10000", "10000", "11110", "10000", "10000", "10000"),
    "O": ("01110", "10001", "10001", "10001", "10001", "10001", "01110"),
    "R": ("11110", "10001", "10001", "11110", "10100", "10010", "10001"),
    "T": ("11111", "00100", "00100", "00100", "00100", "00100", "00100"),
}


def png_chunk(ctype: bytes, payload: bytes) -> bytes:
    crc = zlib.crc32(ctype + payload) & 0xFFFFFFFF
    return struct.pack(">I", len(payload)) + ctype + payload + struct.pack(">I", crc)


def unfilter_scanlines(raw: bytes, width: int, height: int, channels: int) -> list[bytearray]:
    stride = width * channels
    rows: list[bytearray] = []
    prev = bytearray(stride)
    pos = 0
    for _ in range(height):
        ftype = raw[pos]
        pos += 1
        row = bytearray(raw[pos : pos + stride])
        pos += stride
        if ftype == 1:
            for x in range(channels, stride):
                row[x] = (row[x] + row[x - channels]) & 0xFF
        elif ftype == 2:
            for x in range(stride):
                row[x] = (row[x] + prev[x]) & 0xFF
        elif ftype == 3:
            for x in range(stride):
                a = row[x - channels] if x >= channels else 0
                row[x] = (row[x] + ((a + prev[x]) >> 1)) & 0xFF
        elif ftype == 4:
            for x in range(stride):
                a = row[x - channels] if x >= channels else 0
                b = prev[x]
                c = prev[x - channels] if x >= channels else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[x] = (row[x] + pr) & 0xFF
        elif ftype != 0:
            raise ValueError(f"Unsupported PNG filter type: {ftype}")
        prev = row
        rows.append(row)
    return rows


def read_png_rgba(path: pathlib.Path, _allow_sips: bool = True) -> tuple[int, int, list[bytearray]]:
    if not path.is_file() or path.stat().st_size == 0:
        raise FileNotFoundError(f"Missing or empty PNG: {path}")
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Not a PNG file: {path}")
    pos = 8
    w = h = bit_depth = color_type = interlace = 0
    trns = None
    idat = bytearray()
    while pos < len(data):
        length, ctype = struct.unpack(">I4s", data[pos : pos + 8])
        chunk = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            w, h, bit_depth, color_type, _, _, interlace = struct.unpack(">IIBBBBB", chunk)
        elif ctype == b"tRNS":
            trns = chunk
        elif ctype == b"IDAT":
            idat.extend(chunk)
        elif ctype == b"IEND":
            break
    if w <= 0 or h <= 0 or not idat:
        raise ValueError(f"Invalid PNG dimensions or missing image data: {path}")

    if interlace != 0 or bit_depth != 8 or color_type not in (2, 6):
        sips = shutil.which("sips") if _allow_sips else None
        if sips:
            with tempfile.TemporaryDirectory() as td:
                conv = pathlib.Path(td) / "conv.png"
                subprocess.run([sips, "-s", "format", "png", str(path), "--out", str(conv)], check=True, capture_output=True)
                return read_png_rgba(conv, _allow_sips=False)
        raise ValueError(f"Only 8-bit non-interlaced RGB/RGBA PNG is supported without sips (got color={color_type}, depth={bit_depth}, interlace={interlace}): {path}")

    channels = 4 if color_type == 6 else 3
    rows = unfilter_scanlines(zlib.decompress(bytes(idat)), w, h, channels)
    if color_type == 6:
        return w, h, rows

    opaque = b"\xff" * w
    trns_rgb = struct.unpack(">HHH", trns[:6]) if trns and len(trns) >= 6 else None
    rgba_rows: list[bytearray] = []
    for row in rows:
        rgba = bytearray(w * 4)
        rgba[0::4] = row[0::3]
        rgba[1::4] = row[1::3]
        rgba[2::4] = row[2::3]
        rgba[3::4] = opaque
        if trns_rgb is not None:
            tr, tg, tb = trns_rgb
            for x in range(w):
                if rgba[x * 4] == tr and rgba[x * 4 + 1] == tg and rgba[x * 4 + 2] == tb:
                    rgba[x * 4 + 3] = 0
        rgba_rows.append(rgba)
    return w, h, rgba_rows


def draw_text(buf: list[bytearray], x0: int, y0: int, text: str, scale: int, color: bytes, max_x: int) -> None:
    cursor = x0
    step = 6 * scale
    for ch in text:
        glyph = FONT_5X7[ch]
        if cursor + 5 * scale > max_x:
            break
        for gy, bits in enumerate(glyph):
            for gx, bit in enumerate(bits):
                if bit != "1":
                    continue
                for dy in range(scale):
                    yy = y0 + gy * scale + dy
                    if 0 <= yy < len(buf):
                        row = buf[yy]
                        for dx in range(scale):
                            xx = cursor + gx * scale + dx
                            if 0 <= xx * 4 + 3 < len(row):
                                row[xx * 4 : xx * 4 + 4] = color
        cursor += step


def stitch_pair(before_path: pathlib.Path, after_path: pathlib.Path, out_path: pathlib.Path) -> pathlib.Path:
    if out_path.resolve() in (before_path.resolve(), after_path.resolve()):
        raise ValueError(f"Output path must differ from input paths: {out_path}")
    w1, h1, rows1 = read_png_rgba(before_path)
    w2, h2, rows2 = read_png_rgba(after_path)

    gap = max(12, min(w1, w2) // 80)
    body_h = max(h1, h2)
    header_h = max(36, min(68, body_h // 18))
    out_w = w1 + gap + w2
    out_h = header_h + body_h

    header_rows = [bytearray(BG_RGBA * out_w) for _ in range(header_h)]
    div_x = w1 + (gap // 2) - 1
    for y in range(header_h):
        for dx in range(2):
            xx = div_x + dx
            if 0 <= xx < out_w:
                header_rows[y][xx * 4 : xx * 4 + 4] = BORDER_RGBA
    for y in range(max(0, header_h - 2), header_h):
        header_rows[y][:] = BORDER_RGBA * out_w

    scale = max(2, min(5, (header_h - 12) // 7))
    text_y = max(4, (header_h - 2 - 7 * scale) // 2)
    pad_x = max(12, min(w1, w2) // 40)
    draw_text(header_rows, pad_x, text_y, "BEFORE", scale, BEFORE_RGBA, w1 - 4)
    draw_text(header_rows, w1 + gap + pad_x, text_y, "AFTER", scale, AFTER_RGBA, out_w - 4)

    gap_row = bytearray(BG_RGBA * gap)
    mid_gap = gap // 2 - 1
    if 0 <= mid_gap * 4 + 7 < len(gap_row):
        gap_row[mid_gap * 4 : mid_gap * 4 + 8] = BORDER_RGBA * 2
    pad_left = BG_RGBA * w1
    pad_right = BG_RGBA * w2

    raw_out = bytearray()
    for hr in header_rows:
        raw_out.append(0)
        raw_out.extend(hr)
    for y in range(body_h):
        raw_out.append(0)
        raw_out.extend(rows1[y] if y < h1 else pad_left)
        raw_out.extend(gap_row)
        raw_out.extend(rows2[y] if y < h2 else pad_right)

    ihdr = struct.pack(">IIBBBBB", out_w, out_h, 8, 6, 0, 0, 0)
    png_bytes = b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr) + png_chunk(b"IDAT", zlib.compress(bytes(raw_out), level=3)) + png_chunk(b"IEND", b"")
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_bytes(png_bytes)
    if not out_path.is_file() or out_path.stat().st_size == 0:
        raise IOError(f"Failed to write stitched PNG: {out_path}")
    return out_path.resolve()


def main(argv: list[str]) -> int:
    try:
        if len(argv) == 5 and argv[1] == "--dir":
            before_dir, after_dir, out_dir = (pathlib.Path(a) for a in argv[2:5])
            if not before_dir.is_dir() or not after_dir.is_dir():
                raise FileNotFoundError("Both before_dir and after_dir must exist")
            if out_dir.resolve() in (before_dir.resolve(), after_dir.resolve()):
                raise ValueError("out_dir must differ from before_dir and after_dir")
            before_map = {p.name: p for p in sorted(before_dir.iterdir()) if p.is_file() and p.suffix.lower() == ".png"}
            after_map = {p.name: p for p in sorted(after_dir.iterdir()) if p.is_file() and p.suffix.lower() == ".png"}
            if not after_map:
                raise FileNotFoundError(f"No .png files found in after_dir: {after_dir}")
            out_dir.mkdir(parents=True, exist_ok=True)
            for name in sorted(before_map.keys() | after_map.keys()):
                if name in before_map and name in after_map:
                    out_p = stitch_pair(before_map[name], after_map[name], out_dir / name)
                    print(f"STITCHED {name} -> {out_p}")
                elif name in after_map:
                    read_png_rgba(after_map[name])
                    print(f"ONLY_AFTER {name} -> {after_map[name].resolve()}")
                else:
                    read_png_rgba(before_map[name])
                    print(f"ONLY_BEFORE {name} -> {before_map[name].resolve()}")
            return 0

        if len(argv) == 4 and argv[1] != "--dir":
            print(str(stitch_pair(pathlib.Path(argv[1]), pathlib.Path(argv[2]), pathlib.Path(argv[3]))))
            return 0
    except (FileNotFoundError, ValueError, OSError, zlib.error, struct.error) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    print(
        "Usage:\n"
        "  stitch-compare.sh <before.png> <after.png> <out.png>\n"
        "  stitch-compare.sh --dir <before_dir> <after_dir> <out_dir>",
        file=sys.stderr,
    )
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
PY
