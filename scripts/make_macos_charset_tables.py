#!/usr/bin/env python3
"""Make LimeIME-macOS/Sources/LimeMacCore/CharsetTables.swift for 字集查詢範圍.

Input: bestfit950.txt, the code page 950 of Windows, from
https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WindowsBestFit/bestfit950.txt
and src/PhoneticNewReadings.h of DIME 2.

Usage: make_macos_charset_tables.py bestfit950.txt PhoneticNewReadings.h CharsetTables.swift
"""
import base64
import re
import sys


def code_page(path):
    single, double, encode = {}, {}, {}
    table, lead = None, 0
    with open(path, encoding="latin-1") as file:
        for line in file:
            parts = line.split(";")[0].split()
            if not parts:
                continue
            if parts[0] in ("MBTABLE", "WCTABLE"):
                table = parts[0]
            elif parts[0] == "DBCSTABLE":
                table = parts[0]
                lead = int(re.search(r"LeadByte\s*=\s*0x([0-9a-fA-F]+)", line).group(1), 16)
            elif parts[0].startswith("0x"):
                first, second = int(parts[0], 16), int(parts[1], 16)
                if table == "MBTABLE":
                    single[first] = second
                elif table == "DBCSTABLE":
                    double[lead << 8 | first] = second
                elif table == "WCTABLE":
                    encode[first] = second
    return single, double, encode


def bitmap(units):
    bits = bytearray(8192)
    for unit in units:
        bits[unit >> 3] |= 1 << (unit & 7)
    text = base64.b64encode(bytes(bits)).decode()
    return "".join(f"        {text[i:i + 100]}\n" for i in range(0, len(text), 100))


def main(mapping, readings, output):
    single, double, encode = code_page(mapping)
    decode = {**single, **double}
    # A character that code page 950 keeps after a round trip (File.cpp, CMemoryFile::KeepsValue).
    round_trip = {unit for unit, code in encode.items() if decode.get(code) == unit}
    # The Big5 characters of 注音 (File.cpp, PhoneticBig5).
    big5 = {
        unit for code, unit in double.items()
        if 0xA440 <= code <= 0xF9DC and not 0xC67E < code < 0xC940
        and (0x40 <= code & 0xFF <= 0x7E or 0xA1 <= code & 0xFF <= 0xFE)
    }
    with open(readings, encoding="utf-8-sig") as file:
        rows = re.findall(r'^\s*L"((?:[^"\\]|\\.)*?)\\t([^"\\]+)\\n"', file.read(), re.M)

    def literal(text):
        return re.sub(r"\\(.)", r"\1", text).replace("\\", "\\\\").replace('"', '\\"')

    with open(output, "w", encoding="utf-8") as file:
        file.write("// scripts/make_macos_charset_tables.py makes this file. Do not edit it.\n\n")
        file.write("/// A bit for each UTF-16 unit, in base64.\n")
        file.write("enum CharsetTables {\n")
        file.write("    /// The characters that code page 950 of Windows keeps after a round trip.\n")
        file.write(f'    static let codePage950 = """\n{bitmap(round_trip)}        """\n\n')
        file.write("    /// The characters of the Big5 codes A440 to F9DC without C67F to C93F.\n")
        file.write(f'    static let big5 = """\n{bitmap(big5)}        """\n\n')
        file.write("    /// The readings that 1.3 of DIME did not have: a code, a tab and its characters.\n")
        file.write('    static let newPhoneticReadings = """\n')
        for code, words in rows:
            file.write(f"        {literal(code)}\\t{literal(words)}\n")
        file.write('        """\n}\n')
    print(len(round_trip), len(big5), len(rows), sum(len(words) for _, words in rows))


if __name__ == "__main__":
    main(*sys.argv[1:4])
