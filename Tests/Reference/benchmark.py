"""Measure release CLI throughput and per-process peak RSS for the same WAV input."""
import argparse
import os
from pathlib import Path
import platform
import statistics
import subprocess
import sys
import tempfile
import time


def measure(command, stdin=None):
    start = time.monotonic()
    child = subprocess.Popen(command, stdin=stdin, stdout=subprocess.DEVNULL)
    _, status, usage = os.wait4(child.pid, 0)
    child.returncode = os.waitstatus_to_exitcode(status)
    if child.returncode:
        raise subprocess.CalledProcessError(child.returncode, command)
    return time.monotonic() - start, usage.ru_maxrss / (1024**2 if sys.platform == "darwin" else 1024)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("reference", "swift", "wav"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--runs", type=int, default=3)
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("runs must be positive")
    print(platform.platform(), platform.machine())
    print("implementation,mode,threads,median_seconds,pcm_MiB_per_second,peak_RSS_MiB")
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        source = root / "source.flac"
        subprocess.run([args.reference.resolve(), "-5", "-s", "-o", source, args.wav], check=True)
        for label, tool in [("libFLAC", args.reference.resolve()), ("Swift", args.swift.resolve())]:
            for mode, workers in [("encode", 1), ("encode", 4), ("decode", 1)]:
                out = root / "result"
                command = ([tool, "-5", "-s", "-f", f"--threads={workers}", "-o", out, args.wav]
                           if mode == "encode" else [tool, "-d", "-s", "-f", "-o", out, source])
                records = [measure(command) for _ in range(args.runs)]
                elapsed = statistics.median(s for s, _ in records)
                print(f"{label},{mode},{workers},{elapsed:.4f},{args.wav.stat().st_size/(1024**2*elapsed):.2f},{max(r for _,r in records):.2f}", flush=True)


if __name__ == "__main__":
    main()
