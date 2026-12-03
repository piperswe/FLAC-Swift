"""Compare every public C declaration and exported data symbol to the built library."""
import re
import subprocess
import sys
from pathlib import Path

headers, library = map(Path, sys.argv[1:])
declarations = set()
for path in headers.glob("*.h"):
    source = re.sub(r"/\*.*?\*/", "", path.read_text(), flags=re.S)
    for decl in re.findall(r"^\s*(?:extern\s+)?FLAC_API\s+([^;#]+);", source, flags=re.M):
        func = re.search(r"\b(FLAC__\w+)\s*\(", decl)
        var = re.search(r"\b(FLAC__\w+)\s*(?:\[.*?\])?\s*$", decl)
        if func or var:
            declarations.add((func or var).group(1))
options = ["-gU"] if sys.platform == "darwin" else ["-D", "--defined-only"]
exports = subprocess.check_output(["nm", *options, library], text=True)
symbols = set(re.findall(r"\b_?(FLAC__\w+)$", exports, flags=re.M))
missing = sorted(declarations - symbols)
print(f"{len(declarations)-len(missing)}/{len(declarations)} public C symbols exported")
if missing:
    raise SystemExit("\n".join(missing))
