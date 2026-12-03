"""Relink the original CMake-built test drivers with the SwiftPM libraries."""
import argparse
from pathlib import Path
import shlex
import subprocess
import tempfile


def run(build, native, name, directory, link_only):
    source = build / "src" / ("test_" + name)
    if name in ("cuesheet", "picture"):
        source = build / "src/test_grabbag" / name
    # CMake emits a link line with the full set of private test objects and helpers.
    # Keep those objects, including upstream tests of private C bitreader internals.
    # Substitute both public libraries. Never fall back to the original public codec.
    command = shlex.split((source / "CMakeFiles" / ("test_" + name + ".dir") / "link.txt").read_text())
    binary = directory / ("test_" + name)
    command[command.index("-o") + 1] = str(binary)
    for index, item in enumerate(command):
        if Path(item).name.startswith("libFLAC++."):
            command[index] = "-lFLACXX"
        elif Path(item).name.startswith("libFLAC."):
            command[index] = "-lFLACC"
    command += ["-L" + str(native), "-Wl,-rpath," + str(native)]
    subprocess.run(command, cwd=source, check=True)
    if not link_only:
        subprocess.run([binary], cwd=directory, check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path)
    parser.add_argument("native", type=Path)
    parser.add_argument("names", nargs="*", default=["libFLAC", "libFLAC++"])
    parser.add_argument("--bin-dir", type=Path, help="only link the drivers, for use by the original shell scripts")
    args = parser.parse_intermixed_args()
    failures = []
    for name in args.names:
        with tempfile.TemporaryDirectory() as work:
            try:
                run(args.build.resolve(), args.native.resolve(), name, (args.bin_dir or Path(work)).resolve(), bool(args.bin_dir))
            except subprocess.CalledProcessError as error:
                failures.append(f"{name} (exit {error.returncode})")
    if failures:
        raise SystemExit("Upstream driver failures: " + ", ".join(failures))
