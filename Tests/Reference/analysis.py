"""Compare analysis output, residual plots and checksum suppression to FLAC 1.5.0."""
from pathlib import Path
import subprocess
import sys
import tempfile


def outputs(tool, directory, fixture):
    directory.mkdir()
    subprocess.run([tool, "-afs", "--residual-text", "--residual-gnuplot",
                    "-o", "frames.ana", fixture], cwd=directory, check=True)
    return {path.name: path.read_bytes() for path in directory.iterdir()}


def main():
    reference, candidate = [Path(arg).resolve() for arg in sys.argv[1:]]
    fixture = Path(__file__).resolve().parents[1] / "FLACTests/Fixtures/level-5.flac"
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        expected = outputs(reference, root / "reference", fixture)
        actual = outputs(candidate, root / "swift", fixture)
        assert sorted(actual) == sorted(expected)
        assert "all" in expected and "frames.ana" in expected
        for name in expected:
            assert actual[name] == expected[name], name
        flags = ["--no-md5-sum", "--no-padding", "--no-seektable", "--force-raw-format",
                 "--sample-rate=44100", "--channels=1", "--bps=8", "--sign=signed", "--endian=little"]
        (root / "source.raw").write_bytes(bytes(range(128)) * 100)
        for binary, name in [(reference, "c.flac"), (candidate, "swift.flac")]:
            subprocess.run([binary, "-fs", *flags, "-o", name, "source.raw"], cwd=root, check=True)
        data = (root / "swift.flac").read_bytes()
        assert data[26:42] == bytes(16)
        assert data == (root / "c.flac").read_bytes()
        print(f"Matched {len(expected)} analysis files and the stream encoded without MD5.")


if __name__ == "__main__":
    main()
