#!/usr/bin/env python3
"""Writes the scores of the words of 三碼 or 行列30 from one hanconvertv2.db into scripts/data/<table>_basescores.tsv.

test_tricode_limedb.py and test_array_limedb.py compare the published archives with these files. An archive keeps the
scores that hanconvertv2.db had when the archive was built, and a newer hanconvertv2.db does not change it. So do not run
this because hanconvertv2.db changed. Run it only together with a new archive, with the hanconvertv2.db that the archive was
built from. Never take the scores from the archive itself, because then the test compares it with itself.

  python3 scripts/extract_basescores.py tricode
  python3 scripts/extract_basescores.py array
"""
import argparse
import hashlib
from pathlib import Path

import build_array_db as array
import build_tricode_db as tricode

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("table", choices=("tricode", "array"))
    parser.add_argument("--hanconvert-db", type=Path, default=array.HANCONVERT)
    args = parser.parse_args()
    if args.table == "array":
        rows = array.parse_source(array.DEFAULT_SOURCE)[1]
    else:
        rows = tricode.parse_cin(ROOT / "Database/tricode-20261222.1.cin")["rows"]
    scores = tricode.lookup_basescores(rows, args.hanconvert_db)
    digest = hashlib.sha256(args.hanconvert_db.read_bytes()).hexdigest()
    lines = [f"# The scores for the published Database/{args.table}.limedb, before the limit for each code.",
             "# The hanconvertv2.db of today can have others.",
             "# Made by scripts/extract_basescores.py, which says when to make it again.",
             f"# SHA-256 of the hanconvertv2.db: {digest}",
             "# A word that is not here has the score 0."]
    lines += [f"{word}\t{score}" for word, score in sorted(scores.items()) if score]
    out = ROOT / f"scripts/data/{args.table}_basescores.tsv"
    out.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
