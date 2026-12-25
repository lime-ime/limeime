#!/usr/bin/env python3
"""Every PNG under docs/ is complete: its chunks reach IEND."""
import pathlib
import struct
import unittest

DOCS = pathlib.Path(__file__).resolve().parent.parent / "docs"


def is_complete_png(data):
    position = 8
    while data[:8] == b"\x89PNG\r\n\x1a\n" and position + 12 <= len(data):
        length, kind = struct.unpack(">I4s", data[position:position + 8])
        position += 12 + length
        if kind == b"IEND":
            return position <= len(data)
    return False


class DocsPicturesTest(unittest.TestCase):
    def test_every_png_is_complete(self):
        pictures = sorted(DOCS.rglob("*.png"))
        self.assertTrue(pictures, "no pictures found")
        cut = [str(p.relative_to(DOCS)) for p in pictures if not is_complete_png(p.read_bytes())]
        self.assertEqual(cut, [], "these PNG files are cut")


if __name__ == "__main__":
    unittest.main()
