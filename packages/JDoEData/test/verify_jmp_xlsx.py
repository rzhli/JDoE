"""Compare Julia-exported JMP column JSON with the companion XLSX (stdlib only).

Usage: python3 verify_jmp_xlsx.py companion.xlsx julia-columns.json
Julia JSON maps exact column names to value arrays, with missing as null.
This uses spreadsheet XML, independently of the JMP byte decoder.
"""
import json
import math
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from zipfile import ZipFile

xlsx, exported = map(Path, sys.argv[1:])
actual = json.loads(exported.read_text())
ns = {"s": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}
with ZipFile(xlsx) as archive:
    shared = ["".join(node.itertext()) for node in
              ET.fromstring(archive.read("xl/sharedStrings.xml"))]
    cells = {}
    for cell in ET.fromstring(archive.read("xl/worksheets/sheet1.xml")).findall(
            ".//s:sheetData/s:row/s:c", ns):
        value = cell.find("s:v", ns)
        if value is not None:
            cells[cell.attrib["r"]] = (shared[int(value.text)] if
                cell.attrib.get("t") == "s" else float(value.text))

headers = {address[:-1]: name for address, name in cells.items()
           if re.fullmatch(r"[A-Z]+1", address)}
compared = 0
for col, name in headers.items():
    assert name in actual, f"Missing JMP column: {name}"
    assert len(actual[name]) == 78, f"Unexpected case row count: {name}"
    for row, value in enumerate(actual[name], 2):
        expected = cells.get(f"{col}{row}")
        same = value == expected
        if isinstance(value, (int, float)) and isinstance(expected, (int, float)):
            same = math.isclose(value, expected, rel_tol=1e-12, abs_tol=1e-12)
        assert same, f"Mismatch {name} row {row - 1}: {value!r} vs {expected!r}"
        compared += 1
print(f"{len(headers)} columns × 78 rows = {compared} cells: all matched")
