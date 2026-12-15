#!/usr/bin/env python3
from __future__ import annotations
import os, pathlib, struct, sys, zlib

BG_RGBA, BORDER_RGBA = bytes((24, 24, 27, 255)), bytes((63, 63, 70, 255))
BEFORE_RGBA, AFTER_RGBA = bytes((251, 191, 36, 255)), bytes((52, 211, 153, 255))
FONT_5X7 = {
    "A": (14, 17, 17, 31, 17, 17, 17), "B": (30, 17, 17, 30, 17, 17, 30),
    "E": (31, 16, 16, 30, 16, 16, 31), "F": (31, 16, 16, 30, 16, 16, 16),
    "O": (14, 17, 17, 17, 17, 17, 14), "R": (30, 17, 17, 30, 20, 18, 17),
    "T": (31, 4, 4, 4, 4, 4, 4), " ": (0,) * 7,
}

def png_chunk(ctype: bytes, payload: bytes) -> bytes:
    return struct.pack(">I", len(payload)) + ctype + payload + struct.pack(">I", zlib.crc32(ctype + payload) & 0xFFFFFFFF)

def unfilter_scanlines(raw: bytes, width: int, height: int, ch: int) -> list[bytearray]:
    if len(raw) != height * (1 + width * ch):
        raise ValueError("Invalid PNG scanline length")
    stride, rows, prev, pos = width * ch, [], bytearray(width * ch), 0
    for _ in range(height):
        ftype, row = raw[pos], bytearray(raw[pos + 1 : pos + 1 + stride])
        pos += 1 + stride
        if ftype == 1:
            for x in range(ch, stride): row[x] = (row[x] + row[x - ch]) & 0xFF
        elif ftype == 2:
            for x in range(stride): row[x] = (row[x] + prev[x]) & 0xFF
        elif ftype == 3:
            for x in range(stride): row[x] = (row[x] + (((row[x - ch] if x >= ch else 0) + prev[x]) >> 1)) & 0xFF
        elif ftype == 4:
            for x in range(stride):
                a, b, c = (row[x - ch] if x >= ch else 0), prev[x], (prev[x - ch] if x >= ch else 0)
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                row[x] = (row[x] + (a if pa <= pb and pa <= pc else (b if pb <= pc else c))) & 0xFF
        elif ftype != 0:
            raise ValueError(f"Unsupported PNG filter type: {ftype}")
        prev = row; rows.append(row)
    return rows

def read_png_rgba(path: pathlib.Path) -> tuple[int, int, list[bytearray]]:
    if not path.is_file() or path.stat().st_size == 0: raise FileNotFoundError(f"Missing or empty PNG: {path}")
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n": raise ValueError(f"Not a PNG file: {path}")
    w = h = bit_depth = color_type = interlace = 0
    palette, trns, idat, pos = b"", b"", bytearray(), 8
    while pos < len(data):
        length, ctype = struct.unpack(">I4s", data[pos : pos + 8])
        chunk, pos = data[pos + 8 : pos + 8 + length], pos + 12 + length
        if ctype == b"IHDR": w, h, bit_depth, color_type, _, _, interlace = struct.unpack(">IIBBBBB", chunk)
        elif ctype == b"PLTE": palette = chunk
        elif ctype == b"tRNS": trns = chunk
        elif ctype == b"IDAT": idat.extend(chunk)
        elif ctype == b"IEND": break
    if w <= 0 or h <= 0 or not idat: raise ValueError(f"Invalid PNG dimensions or missing image data: {path}")
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}.get(color_type)
    if interlace != 0 or bit_depth != 8 or channels is None:
        raise ValueError(f"Expected 8-bit non-interlaced PNG (got color={color_type}, depth={bit_depth}, interlace={interlace}): {path}")
    rows = unfilter_scanlines(zlib.decompress(idat), w, h, channels)
    if color_type == 6:
        return w, h, rows

    opaque = b"\xff" * w
    transparent = None
    if color_type == 3:
        count, remainder = divmod(len(palette), 3)
        if not 1 <= count <= 256 or remainder or len(trns) > count:
            raise ValueError(f"Invalid PNG palette or transparency data: {path}")
        # Missing tRNS entries are opaque. translate needs a full byte lookup table.
        tables = [palette[i::3].ljust(256, b"\0") for i in range(3)] + [trns.ljust(256, b"\xff")]
    elif trns and color_type in (0, 2):
        transparent = struct.unpack(">H" if color_type == 0 else ">HHH", trns)

    for y, row in enumerate(rows):
        rgba = bytearray(w * 4)
        if color_type == 3:
            if max(row) >= count:
                raise ValueError(f"PNG palette index out of range: {path}")
            for i, table in enumerate(tables):
                rgba[i::4] = row.translate(table)
        elif color_type in (0, 4):
            gray = row[::channels]
            rgba[0::4] = rgba[1::4] = rgba[2::4] = gray
            rgba[3::4] = row[1::2] if color_type == 4 else opaque
            if transparent is not None:
                rgba[3::4] = bytes(0 if g == transparent[0] else 255 for g in gray)
        else:
            rgba[0::4], rgba[1::4], rgba[2::4], rgba[3::4] = row[0::3], row[1::3], row[2::3], opaque
            if transparent is not None:
                for x in range(w):
                    if (row[x * 3], row[x * 3 + 1], row[x * 3 + 2]) == transparent:
                        rgba[x * 4 + 3] = 0
        rows[y] = rgba
    return w, h, rows

def draw_text(buf: list[bytearray], x0: int, y0: int, text: str, scale: int, color: bytes, max_x: int) -> None:
    cursor = x0
    for ch in text:
        if cursor + 5 * scale > max_x: break
        for gy, mask in enumerate(FONT_5X7[ch]):
            for gx in range(5):
                if not (mask & (16 >> gx)): continue
                for dy in range(scale):
                    if 0 <= (yy := y0 + gy * scale + dy) < len(buf):
                        for dx in range(scale):
                            if 0 <= (xx := (cursor + gx * scale + dx) * 4) + 3 < len(buf[yy]):
                                buf[yy][xx : xx + 4] = color
        cursor += 6 * scale

def stitch_pair(before_path: pathlib.Path, after_path: pathlib.Path, out_path: pathlib.Path) -> pathlib.Path:
    if out_path.resolve() in (before_path.resolve(), after_path.resolve()) or (
        out_path.exists() and any(os.path.samefile(out_path, src) for src in (before_path, after_path))
    ):
        raise ValueError(f"Output path must differ from input paths: {out_path}")
    w1, h1, rows1 = read_png_rgba(before_path)
    w2, h2, rows2 = read_png_rgba(after_path)
    gap, body_h = max(12, min(w1, w2) // 80), max(h1, h2)
    header_h, out_w = max(36, min(68, body_h // 18)), w1 + gap + w2
    header_rows = [bytearray(BG_RGBA * out_w) for _ in range(header_h)]
    div_x = w1 + gap // 2 - 1
    for y in range(header_h):
        for xx in (div_x, div_x + 1):
            if 0 <= xx < out_w: header_rows[y][xx * 4 : xx * 4 + 4] = BORDER_RGBA
    for y in range(max(0, header_h - 2), header_h): header_rows[y][:] = BORDER_RGBA * out_w
    scale = max(2, min(5, (header_h - 12) // 7))
    text_y, pad_x = max(4, (header_h - 2 - 7 * scale) // 2), max(12, min(w1, w2) // 40)
    draw_text(header_rows, pad_x, text_y, "BEFORE", scale, BEFORE_RGBA, w1 - 4)
    draw_text(header_rows, w1 + gap + pad_x, text_y, "AFTER", scale, AFTER_RGBA, out_w - 4)
    gap_row, mid = bytearray(BG_RGBA * gap), (gap // 2 - 1) * 4
    if 0 <= mid + 7 < len(gap_row): gap_row[mid : mid + 8] = BORDER_RGBA * 2
    pad_l, pad_r, raw_out = BG_RGBA * w1, BG_RGBA * w2, bytearray()
    for hr in header_rows: raw_out.append(0); raw_out.extend(hr)
    for y in range(body_h):
        raw_out.append(0)
        raw_out.extend(rows1[y] if y < h1 else pad_l)
        raw_out.extend(gap_row)
        raw_out.extend(rows2[y] if y < h2 else pad_r)
    ihdr = struct.pack(">IIBBBBB", out_w, header_h + body_h, 8, 6, 0, 0, 0)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_bytes(b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr) + png_chunk(b"IDAT", zlib.compress(bytes(raw_out), level=3)) + png_chunk(b"IEND", b""))
    if not out_path.is_file() or out_path.stat().st_size == 0: raise IOError(f"Failed to write stitched PNG: {out_path}")
    return out_path.resolve()

def main(argv: list[str]) -> int:
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="backslashreplace", newline="\n")
    try:
        if len(argv) == 5 and argv[1] == "--dir":
            bdir, adir, odir = (pathlib.Path(a) for a in argv[2:5])
            if not bdir.is_dir() or not adir.is_dir(): raise FileNotFoundError("Both before_dir and after_dir must exist")
            if odir.resolve() in (bdir.resolve(), adir.resolve()): raise ValueError("out_dir must differ from before_dir and after_dir")
            pngs = lambda d: {p.name: p for p in sorted(d.iterdir()) if p.is_file() and p.suffix.lower() == ".png"}
            bmap, amap = pngs(bdir), pngs(adir)
            if not amap: raise FileNotFoundError(f"No .png files found in after_dir: {adir}")
            odir.mkdir(parents=True, exist_ok=True)
            for name in sorted(bmap | amap):
                if name in bmap and name in amap: print(f"STITCHED {name} -> {stitch_pair(bmap[name], amap[name], odir / name)}")
                elif name in amap: read_png_rgba(amap[name]); print(f"ONLY_AFTER {name} -> {amap[name].resolve()}")
                else: read_png_rgba(bmap[name]); print(f"ONLY_BEFORE {name} -> {bmap[name].resolve()}")
            return 0
        if len(argv) == 4 and argv[1] != "--dir":
            print(stitch_pair(pathlib.Path(argv[1]), pathlib.Path(argv[2]), pathlib.Path(argv[3]))); return 0
    except (FileNotFoundError, ValueError, OSError, zlib.error, struct.error) as exc:
        print(f"ERROR: {exc}", file=sys.stderr); return 1
    print("Usage:\n  stitch-compare.py <before.png> <after.png> <out.png>\n  stitch-compare.py --dir <before_dir> <after_dir> <out_dir>", file=sys.stderr)
    return 2

if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
