#!/usr/bin/env python3
"""One database format: a new installation and an update of LIME have the same live lime.db.

    compare_lime_db.py <new.db> <updated.db> [<updated.db> ...]

Compares tables, columns, indexes and the keys of metadata of closed files. It prints only names and types, and no row.
Types are compared by their affinity: LIME 6 wrote "type integer" for "integer". page_size and auto_vacuum are no part
of the format. Exit code 1: a file is different.
"""
import re
import sqlite3
import sys


def affinity(declared):
    """As in https://sqlite.org/datatype3.html, section 3.1"""
    name = declared.upper()
    for part, result in (("INT", "INTEGER"), ("CHAR|CLOB|TEXT", "TEXT"), ("BLOB|^$", "BLOB"), ("REAL|FLOA|DOUB", "REAL")):
        if re.search(part, name):
            return result
    return "NUMERIC"


def gives_whole_numbers(sql, table):
    """A column of another number type can stand for INTEGER if it keeps whole numbers and their order."""
    probe = sqlite3.connect(":memory:")
    probe.execute(sql)
    probe.executemany(f"INSERT INTO [{table}](basescore) VALUES(?)", [("9",), (10,), ("100",), (2,), (None,)])
    rows = probe.execute(f"SELECT basescore,typeof(basescore) FROM [{table}] ORDER BY basescore DESC").fetchall()
    return rows == [(100, "integer"), (10, "integer"), (9, "integer"), (2, "integer"), (None, "null")]


def read(path):
    db = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    result = {"user_version": db.execute("PRAGMA user_version").fetchone()[0]}
    for kind, name, table, sql in db.execute(
            "SELECT type,name,tbl_name,sql FROM sqlite_master WHERE name NOT LIKE 'sqlite!_%' ESCAPE '!'").fetchall():
        result[f"{kind} {name}"] = "there"
        if kind == "table" and "VIRTUAL" not in sql.upper():
            for _, column, declared, not_null, default, key in db.execute(f"PRAGMA table_info([{name}])").fetchall():
                kept = affinity(declared)
                if column == "basescore" and kept == "NUMERIC" and gives_whole_numbers(sql, name):
                    wrong = db.execute(f"SELECT count(*) FROM [{name}] WHERE typeof(basescore) NOT IN ('integer','null')").fetchone()[0]
                    kept = "INTEGER" if wrong == 0 else f"NUMERIC with {wrong} values that are no whole numbers"
                result[f"column {name}.{column}"] = (kept, not_null, default, key)
        elif kind == "index":
            unique = [row[2] for row in db.execute(f"PRAGMA index_list([{table}])") if row[1] == name][0]
            result[f"index {name}"] = (table, unique, [row[2] for row in db.execute(f"PRAGMA index_info([{name}])")])
    for (key,) in db.execute("SELECT key FROM metadata"):
        result[f"metadata {key}"] = "there"
    return result


def main(new, *updated):
    expected, count = read(new), 0
    for path in updated:
        found = read(path)
        different = [name for name in sorted(expected.keys() | found.keys()) if expected.get(name) != found.get(name)]
        for name in different:
            print(f"{path}: {name}: new {expected.get(name, 'missing')}, update {found.get(name, 'missing')}")
        print(f"{path}: {len(different)} differences")
        count += len(different)
    return 1 if count else 0


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    sys.exit(main(*sys.argv[1:]))
