#!/usr/bin/env python3
"""Writes the blocks of the JPEG-compressed TIFF fixtures of tests/ttiffjpeg.nim.

Run it from anywhere: `python3 tests/data/jpegtiff/make.py` (Pillow needed). The pictures
are made from formulas and a fixed seed by nimJPEGio's tests/data/jpeg/make.py: no photographs.

Per case NAME it writes
  NAME.tables  a tables-only stream (SOI, DQT, DHT, EOI): the TIFF's JPEGTables value
  NAME.blocks  the blocks as the TIFF stores them, each a 4-byte big-endian length and the
               abbreviated stream (no DQT or DHT; the tables are in NAME.tables); a block
               that carries its own tables is written whole
  NAME.rgb     the picture the blocks must give, 3 bytes a pixel: every block decoded
               by libjpeg (through Pillow) and laid out, cut to the picture's size
and one line per case in index.txt:
  name width height tiled blockW blockH photometric samples blocks note
(photometric: the TIFF value, 6 YCbCr, 2 RGB, 1 grey). blockH is the rows of a strip.
"""
import io
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "..", "deps", "nimjpegio", "tests", "data", "jpeg"))
import make as jm  # noqa: E402
from PIL import Image  # noqa: E402

index = []


def segments(data):
    """(marker, start, end) of each header segment up to the SOS (whose end is the end of its header)."""
    p = 2
    out = []
    while p + 4 <= len(data):
        m = data[p + 1]
        e = p + 2 + struct.unpack(">H", data[p + 2:p + 4])[0]
        out.append((m, p, e))
        p = e
        if m == 0xDA:
            break
    return out


def split(data):
    """A full JPEG stream into (tables stream, abbreviated stream)."""
    tabs = bytearray(b"\xff\xd8")
    abbr = bytearray(b"\xff\xd8")
    segs = segments(data)
    for (m, a, b) in segs:
        if m in (0xDB, 0xC4):
            tabs += data[a:b]
        else:
            abbr += data[a:b]
    abbr += data[segs[-1][2]:]
    tabs += b"\xff\xd9"
    return bytes(tabs), bytes(abbr)


def strip_adobe_and_ids(data):
    """Drops the Adobe segment and renames the components 1, 2, 3 (frame and scan headers)."""
    out = bytearray(b"\xff\xd8")
    segs = segments(data)
    for (m, a, b) in segs:
        if m == 0xEE:
            continue
        seg = bytearray(data[a:b])
        if m == 0xC0:
            for i in range(3):
                seg[10 + 3 * i] = i + 1
        elif m == 0xDA:
            for i in range(3):
                seg[5 + 2 * i] = i + 1
        out += seg
    out += data[segs[-1][2]:]
    return bytes(out)


def padded(im, x, y, w, h):
    """The w x h block at (x, y), the picture's edge replicated where it hangs over."""
    cx = im.crop((x, y, min(x + w, im.width), min(y + h, im.height)))
    if cx.size == (w, h):
        return cx
    out = Image.new(im.mode, (w, h))
    out.paste(cx, (0, 0))
    r = cx.crop((cx.width - 1, 0, cx.width, cx.height)).resize((w - cx.width, cx.height)) if w > cx.width else None
    if r is not None:
        out.paste(r, (cx.width, 0))
    wide = out.crop((0, cx.height - 1, w, cx.height))
    if h > cx.height:
        out.paste(wide.resize((w, h - cx.height)), (0, cx.height))
    return out


def encode(blk, mode, quality, sub, progressive=False):
    b = io.BytesIO()
    if mode == "grey":
        blk.convert("L").save(b, "JPEG", quality=quality, progressive=progressive)
    elif mode == "rgb":
        blk.save(b, "JPEG", quality=quality, keep_rgb=True, progressive=progressive)
    else:
        blk.save(b, "JPEG", quality=quality, subsampling=sub, progressive=progressive)
    return b.getvalue()


def case(name, w, h, tiled, bw, bh, mode, sub=2, quality=75, seed=1, kind="mixed", note="",
         noadobe=False, own=(), no_tables=False, progressive=False, full_last=False):
    """own: block numbers written whole (with tables); no_tables: all of them (a progressive
    stream defines its Huffman tables between the scans, so its blocks are always whole);
    full_last: the last strip's frame is a whole strip tall (the rows past the picture are
    the edge replicated), as some writers make it."""
    if progressive:
        no_tables = True
    src = jm.make_image(w, h, "RGB", seed=seed, kind=kind)
    photo = {"grey": 1, "rgb": 2}.get(mode, 6)
    across = -(-w // bw) if tiled else 1
    down = -(-h // bh)
    blocks, tables = [], None
    canvas = Image.new("RGB", (w, h))
    for by in range(down):
        for bx in range(across):
            x, y = (bx * bw, by * bh) if tiled else (0, by * bh)
            bhh = bh if (tiled or full_last) else min(bh, h - y)
            bww = bw if tiled else w
            blk = padded(src, x, y, bww, bhh)
            full = encode(blk, mode, quality, sub, progressive)
            t, a = split(full)
            if tables is None:
                tables = t
            assert progressive or t == tables, "tables differ between blocks"
            n = by * across + bx
            exp = Image.open(io.BytesIO(full)).convert("RGB")
            exp.load()
            canvas.paste(exp.crop((0, 0, min(bww, w - x), min(bhh, h - y))), (x, y))
            if noadobe:
                a = strip_adobe_and_ids(a)
            blocks.append(full if (no_tables or n in own) else a)
    with open(os.path.join(HERE, name + ".blocks"), "wb") as f:
        for b in blocks:
            f.write(struct.pack(">I", len(b)) + b)
    with open(os.path.join(HERE, name + ".tables"), "wb") as f:
        f.write(tables)
    with open(os.path.join(HERE, name + ".rgb"), "wb") as f:
        f.write(canvas.tobytes())
    index.append("%s %d %d %d %d %d %d %d %d %s" % (name, w, h, 1 if tiled else 0, bw, bh, photo,
                                                    1 if mode == "grey" else 3, len(blocks), note))


if __name__ == "__main__":
    # tiles hanging over the right and bottom edges
    for (nm, sub) in [("t_ycc444", 0), ("t_ycc422", 1), ("t_ycc420", 2)]:
        case(nm, 40, 34, True, 16, 16, "ycc", sub=sub, seed=3, note="YCbCr tiles")
    case("t_grey", 40, 34, True, 16, 16, "grey", seed=4, note="grey tiles")
    case("t_rgb", 40, 34, True, 16, 16, "rgb", seed=5, quality=90, note="RGB tiles, Adobe transform 0")
    case("t_rgb_noadobe", 40, 34, True, 16, 16, "rgb", seed=5, quality=90, noadobe=True,
         note="RGB tiles, no Adobe segment, ids 1 2 3")
    case("t_ycc420_own", 40, 34, True, 16, 16, "ycc", sub=2, seed=3, own=(1, 4),
         note="two blocks carry their own tables")
    case("t_ycc420_notab", 40, 34, True, 16, 16, "ycc", sub=2, seed=3, no_tables=True,
         note="no tables tag: every block whole")
    case("t_ov", 20, 17, True, 16, 16, "ycc", sub=2, seed=6, note="an overview of the 420 picture")
    # strips, the last shorter
    case("s_ycc420", 40, 35, False, 40, 8, "ycc", sub=2, seed=7, note="strips of 8 rows, last of 3")
    case("s_ycc444", 40, 35, False, 40, 16, "ycc", sub=0, seed=8, note="strips of 16 rows, last of 3")
    case("s_grey", 37, 35, False, 37, 8, "grey", seed=9, note="grey strips")
    case("s_rgb", 40, 35, False, 40, 8, "rgb", seed=10, quality=90, note="RGB strips")
    # progressive streams: whole blocks, every scan kind libjpeg writes
    case("t_prog", 40, 34, True, 16, 16, "ycc", sub=2, seed=12, progressive=True,
         note="progressive 4:2:0 tiles")
    case("s_prog", 40, 35, False, 40, 8, "ycc", sub=0, seed=13, progressive=True,
         note="progressive 4:4:4 strips")
    # the last strip as a whole strip tall
    case("s_fulllast", 40, 35, False, 40, 8, "ycc", sub=2, seed=14, full_last=True,
         note="last strip of 3 rows holds a frame of 8")
    case("s_fulllast_252", 252, 125, False, 252, 8, "ycc", sub=2, seed=15, full_last=True,
         note="252 x 125, strips of 8, last of 5 rows holds a frame of 8")
    # one 256 x 256 tile, for the benchmark and the allocation test
    case("b_ycc420", 256, 256, True, 256, 256, "ycc", sub=2, seed=11, quality=80, note="benchmark tile")
    with open(os.path.join(HERE, "index.txt"), "w") as f:
        f.write("\n".join(index) + "\n")
    print(len(index), "cases,", sum(os.path.getsize(os.path.join(HERE, x)) for x in os.listdir(HERE)), "bytes")
