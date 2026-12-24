#!/usr/bin/env python3
"""Writes the scores of the 三碼 words from one hanconvertv2.db into scripts/data/tricode_basescores.tsv.

test_tricode_limedb.py compares the published Database/tricode.limedb with this file. The archive keeps the scores that
hanconvertv2.db had when the archive was built, and a newer hanconvertv2.db does not change it. So do not run this because
hanconvertv2.db changed. Run it only together with a new archive, with the hanconvertv2.db that the archive was built from.
Never take the scores from the archive itself, because then the test compares it with itself.

The archive of v.20260816.2 was built with the file of commit 4c238c80:
  git show 4c238c80:LimeStudio/app/src/main/res/raw/hanconvertv2.db > /tmp/hanconvertv2-old.db
  python3 scripts/extract_tricode_basescores.py --hanconvert-db /tmp/hanconvertv2-old.db
"""
import argparse
import hashlib
from pathlib import Path

import build_tricode_db as builder

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--hanconvert-db", type=Path, required=True)
    parser.add_argument("--cin", type=Path, default=ROOT / "Database/tricode-20260816.2.cin")
    parser.add_argument("--out", type=Path, default=ROOT / "scripts/data/tricode_basescores.tsv")
    args = parser.parse_args()
    scores = builder.lookup_basescores(builder.parse_cin(args.cin)["rows"], args.hanconvert_db)
    digest = hashlib.sha256(args.hanconvert_db.read_bytes()).hexdigest()
    lines = ["# The scores in the published Database/tricode.limedb. The hanconvertv2.db of today can have others.",
             "# Made by scripts/extract_tricode_basescores.py, which says when to make it again.",
             f"# SHA-256 of the hanconvertv2.db: {digest}",
             "# A word that is not here has the score 0."]
    lines += [f"{word}\t{score}" for word, score in sorted(scores.items()) if score]
    args.out.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
