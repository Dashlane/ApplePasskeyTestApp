"""Renders the Passkey Test app icon (1024x1024 RGB PNG, no alpha) with signed-distance shapes.

Usage: python3 scripts/make_icon.py PasskeyTestApp/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png
"""
import math
import struct
import sys
import zlib

OUT = sys.argv[1]
N = int(sys.argv[2]) if len(sys.argv) > 2 else 1024
S = N / 1024.0  # design units are for a 1024 canvas
C = 512.0
R2 = math.sqrt(0.5)


def hexrgb(h):
    return tuple(int(h[i:i + 2], 16) / 255.0 for i in (1, 3, 5))


BG_A = hexrgb("#3B2BD9")   # top-left
BG_B = hexrgb("#A23BE8")   # bottom-right
WHITE = (1.0, 1.0, 1.0)
TEETH = [hexrgb("#2EE6D6"), hexrgb("#FFC93C"), hexrgb("#FF6FB5")]
SHADOW = hexrgb("#1A0B5C")


def clamp(x, a=0.0, b=1.0):
    return a if x < a else b if x > b else x


def mix(c1, c2, t):
    return tuple(a + (b - a) * t for a, b in zip(c1, c2))


def sd_circle(px, py, cx, cy, r):
    return math.hypot(px - cx, py - cy) - r


def sd_box(px, py, cx, cy, hw, hh, r):
    qx = abs(px - cx) - hw + r
    qy = abs(py - cy) - hh + r
    return math.hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - r


def to_local(x, y):
    """Canvas -> key space: key runs from upper-left (bow) to lower-right (tip)."""
    qx, qy = x - C, y - C
    return (qx + qy) * R2, (-qx + qy) * R2


BOW_X = -175.0           # bow centre along the key axis
BOW_R, RING = 190.0, 64.0
SHAFT_Y, SHAFT_H = 0.0, 58.0
SHAFT_END = 420.0
COLLAR_X, COLLAR_HW, COLLAR_HH = BOW_X + BOW_R + 40, 18.0, 80.0
TEETH_GEOM = [(262.0, 118.0), (322.0, 178.0), (382.0, 140.0)]  # (x, length below shaft): irregular like a real key
TOOTH_HW = 30.0

# Bow centre in canvas space (person glyph is drawn upright, not rotated).
BCX = C + BOW_X * R2
BCY = C + BOW_X * R2


def key_white_sd(x, y):
    lx, ly = to_local(x, y)
    ring = abs(sd_circle(lx, ly, BOW_X, 0, BOW_R - RING / 2)) - RING / 2
    start = BOW_X + BOW_R - 10
    shaft = sd_box(lx, ly, (start + SHAFT_END) / 2, SHAFT_Y, (SHAFT_END - start) / 2, SHAFT_H, 18)
    collar = sd_box(lx, ly, COLLAR_X, 0, COLLAR_HW, COLLAR_HH, 16)
    shaft = min(shaft, collar)
    # person, upright inside the ring
    inner = sd_circle(x, y, BCX, BCY, BOW_R - RING - 18)
    head = sd_circle(x, y, BCX, BCY - 36, 44)
    body = max(sd_circle(x, y, BCX, BCY + 104, 84), inner)
    return min(ring, shaft, head, body)


def teeth_sd(x, y):
    lx, ly = to_local(x, y)
    out = []
    for tx, length in TEETH_GEOM:
        top = SHAFT_Y
        out.append(sd_box(lx, ly, tx, top + length / 2, TOOTH_HW, length / 2, 10))
    return out


def cover(d, aa):
    return clamp(0.5 - d / aa)


def smoothstep(e0, e1, x):
    t = clamp((x - e0) / (e1 - e0))
    return t * t * (3 - 2 * t)


rows = []
for j in range(N):
    y = (j + 0.5) / S
    row = bytearray([0])
    for i in range(N):
        x = (i + 0.5) / S
        aa = 1.0 / S
        # background: diagonal gradient + soft top-left highlight
        t = clamp((x + y) / 2048.0)
        col = mix(BG_A, BG_B, t)
        glow = clamp(1 - math.hypot(x - 300, y - 230) / 700.0) ** 2 * 0.22
        col = mix(col, WHITE, glow)

        # quick reject: key + shadow live within this band around the diagonal
        lx, ly = to_local(x, y)
        if -440 < lx < 480 and -300 < ly < 330:
            # soft drop shadow
            ds = min([key_white_sd(x - 10, y - 22)] + teeth_sd(x - 10, y - 22))
            shadow = (1 - smoothstep(-10, 46, ds)) * 0.35
            col = mix(col, SHADOW, shadow)
            for k, d in enumerate(teeth_sd(x, y)):
                c = cover(d, aa)
                if c > 0:
                    col = mix(col, TEETH[k], c)
            c = cover(key_white_sd(x, y), aa)
            if c > 0:
                col = mix(col, WHITE, c)

        row += bytes(int(round(clamp(v) * 255)) for v in col)
    rows.append(bytes(row))


def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)


png = b"\x89PNG\r\n\x1a\n"
png += chunk(b"IHDR", struct.pack(">IIBBBBB", N, N, 8, 2, 0, 0, 0))  # 8-bit RGB, no alpha
png += chunk(b"IDAT", zlib.compress(b"".join(rows), 9))
png += chunk(b"IEND", b"")
open(OUT, "wb").write(png)
print("wrote", OUT, N, "px")
