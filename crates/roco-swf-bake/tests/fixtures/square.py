"""Own, graphics-only SWF fixture: a 4x4 red square in a one-frame sprite."""
import struct
import sys
from pathlib import Path


def bits(fields):
    value = "".join(format(number & ((1 << width) - 1), f"0{width}b") for number, width in fields)
    value += "0" * (-len(value) % 8)
    return int(value, 2).to_bytes(len(value) // 8, "big")


def rect(x, y):
    width = max(x, y).bit_length() + 1
    return bits([(width, 5), (0, width), (x, width), (0, width), (y, width)])


def tag(kind, body=b""):
    if len(body) < 63:
        return struct.pack("<H", kind << 6 | len(body)) + body
    return struct.pack("<HI", kind << 6 | 63, len(body)) + body


def movie():
    # StyleChange(fill1=1), clockwise rectangle edges, EndShape.
    records = [(0, 1), (4, 5), (1, 1)]
    for value, vertical in [(80, False), (80, True), (-80, False), (-80, True)]:
        records += [(1, 1), (1, 1), (6, 4), (0, 1), (int(vertical), 1), (value, 8)]
    records += [(0, 6)]
    shape = struct.pack("<H", 1) + rect(80, 80) + bytes([1, 0, 240, 40, 60, 255, 0, 0x10]) + bits(records)
    placement = tag(26, bytes([2]) + struct.pack("<HH", 1, 1))
    sprite = struct.pack("<HH", 2, 1) + placement + tag(1) + tag(0)
    body = rect(19200, 11200) + struct.pack("<HH", 24 * 256, 1)
    body += tag(69, bytes(4)) + tag(32, shape) + tag(39, sprite)
    body += tag(26, bytes([2]) + struct.pack("<HH", 1, 2)) + tag(1) + tag(0)
    return b"FWS\x09" + struct.pack("<I", len(body) + 8) + body


if __name__ == "__main__":
    Path(sys.argv[1]).write_bytes(movie())
