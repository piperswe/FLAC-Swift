"""Index the named cases and parameterized test sites in the pinned FLAC 1.5.0 suite."""
import argparse
from collections import Counter
import csv
import hashlib
from pathlib import Path
import re
import subprocess
import sys


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def read_map():
    """Mappings are reviewed against source line ranges in the hash-checked release."""
    tests = {}
    for directory in [ROOT / "Tests/FLACTests", ROOT / "Native/Tests"]:
        for source in directory.rglob("*.swift"):
            contents = source.read_text()
            for match in re.finditer(r"(?:final class|extension) (\w+Tests)\b", contents):
                start = match.end()
                end = re.search(r"\n(?:final class|extension) \w+Tests\b", contents[start:])
                section = contents[start:start + end.start()] if end else contents[start:]
                for method in re.findall(r"\bfunc (test\w+)\(", section):
                    tests[f"{match[1]}/{method}"] = source
    mapping = {}
    with HERE.joinpath("case-map.tsv").open() as stream:
        for row in csv.DictReader(stream, delimiter="\t"):
            target = row["Swift test"]
            if target not in tests:
                raise ValueError(f"Missing XCTest method {target}")
            first, last = map(int, row["lines"].split("-"))
            mapping.setdefault(row["release source"], []).append((first, last, row["coverage"], target))
    return mapping


def stream_cases(path, level):
    # Execute only the release's loop nest, substituting recorders for its four
    # shell test functions. This preserves conditional combinations at each level.
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != "0bca84f99ffa0d73838d81e9fa811b4dfe3a16fc82bc7e03d3fb70878f568c80":
        raise ValueError("Generated stream inventory requires the FLAC 1.5.0 release driver")
    preamble = [f"FLAC__TEST_LEVEL={level}", "echo() { :; }"]
    for name in ["test_file", "test_file_piped", "test_corrupted_file"]:
        preamble.append(name + """() { printf '%s\\t%s\\n' "${BASH_LINENO[0]}" "${FUNCNAME[0]} $*"; }""")
    lines = data.decode().splitlines()
    lines[:171] = preamble + [""] * (171 - len(preamble))
    result = subprocess.run(["bash", "--noprofile", "--norc", "-e"], input="\n".join(lines),
                            text=True, capture_output=True, check=True)
    for text in result.stdout.splitlines():
        line, case = text.split("\t", 1)
        yield "streams", path, int(line), case


def case_sites(root, level):
    # Both public libraries' drivers group several assertions under each printed case.
    # metadata_manip also identifies operations by the position of the current block.
    for driver in ("libFLAC", "libFLAC++"):
        suffix = ".cpp" if driver.endswith("++") else ".c"
        for path in sorted((root / ("src/test_" + driver)).glob("*" + suffix)):
            for line, text in enumerate(path.read_text().splitlines(), 1):
                label = re.search(r'printf\("((?:\\.|[^"\\])*)"', text)
                if label:
                    name = label[1].strip().replace(r"\n", "").replace(r"\t", " ").strip()
                    if name.startswith(("testing ", "write chain with wrong method ")) or re.match(r"(?:[SVPACTU]*\[[SVPACTU]\]|[SVPACTU]+ (?:sort|merge) padding)", name):
                        yield driver, path, line, name
                if path.name == "format.c" and re.match(r"\s*\{\s*(?:[0-9]|\(const|\(FLAC|\x22)", text):
                    yield driver, path, line, text.strip().rstrip(",")
    for name, pattern in [
        ("cuesheet.ok", r"^(NEGATIVE|POSITIVE) "),
        ("picture.ok", r"^testing "),
    ]:
        path = root / "test" / name
        for line, text in enumerate(path.read_text().splitlines(), 1):
            if re.search(pattern, text):
                yield "grabbag", path, line, text
    for driver in ["flac", "metaflac", "replaygain", "seeking", "streams", "compression"]:
        path = root / "test" / ("test_" + driver + ".sh")
        if driver == "streams":
            yield from stream_cases(path, level)
            continue
        for line, text in enumerate(path.read_text().splitlines(), 1):
            text = text.strip()
            if not text or text.startswith("#") or re.search(r"\(\s*\)$", text):
                continue
            if driver == "replaygain":
                match = re.search(r'REPLAYGAIN_FREQ (\s*\d+)/(.*)"', text)
                if match:
                    gain, *harmonics = match[2].split(":")
                    for harmonic in harmonics or ["1"]:
                        yield driver, path, line, f"{int(match[1]) * int(harmonic)} Hz, {gain} dB"
            elif driver == "compression":
                if text.startswith("for k in "):
                    for level in range(9):
                        yield driver, path, line, f"noisy-sine.wav, compression level {level}"
            elif driver == "metaflac":
                if text.startswith("metaflac_test"):
                    if "case$ncase" in text:
                        for case in {409: range(46, 49), 418: range(49, 51), 434: range(51, 60)}[line]:
                            yield driver, path, line, text.replace("case$ncase", f"case{case}")
                    else:
                        yield driver, path, line, text
                elif line > 150 and (" || die " in text or text.startswith("if run_metaflac_to_metaflac_silent")):
                    yield driver, path, line, text.partition(" || die ")[0]
            elif driver == "seeking":
                if re.match(r'echo "testing ', text):
                    for suffix in ["", "-s"] if "$suffix" in text else [""]:
                        yield driver, path, line, text[6:-1].replace("$suffix", suffix)
            elif driver == "flac":
                if re.match(r"(?:if )?(?:run_flac|rt_test_\w+|test_\w+|flac2flac)\s", text):
                    yield driver, path, line, text.partition(" || die ")[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--level", type=int, choices=[0, 1, 2], default=2)
    parser.add_argument("--require-complete", action="store_true")
    args = parser.parse_args()
    mapping = read_map()
    counts = Counter()
    drivers = set()
    writer = csv.writer(sys.stdout, delimiter="\t", lineterminator="\n")
    writer.writerow(["driver", "release source", "line", "case or parameterized invocation", "coverage", "Swift test"])
    for driver, path, line, case in case_sites(args.source, args.level):
        drivers.add(driver)
        relative = path.relative_to(args.source).as_posix()
        matches = [(status, method) for start, end, status, method in mapping.get(relative, [])
                   if start <= line <= end]
        if len(matches) > 1:
            raise ValueError(f"Overlapping mappings for {relative}:{line}")
        status, method = matches[0] if matches else ("original only", "")
        counts[status] += 1
        writer.writerow([driver, relative, line, case, status, method])
    if len(drivers) != 9:
        raise ValueError(f"Expected all nine test drivers, found {sorted(drivers)}")
    print(dict(counts), file=sys.stderr)
    return int(args.require_complete and any(status != "ported" for status in counts))


if __name__ == "__main__":
    sys.exit(main())
