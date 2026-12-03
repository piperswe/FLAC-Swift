"""Compare sequential and seekable CLI output with the FLAC 1.5.0 encoder."""
from pathlib import Path
import random
import re
import subprocess
import sys
import tempfile
import wave


def main(reference, swift):
    programs = [Path(p).resolve() for p in [reference, swift]]
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        count = 0
        for pcm in [bytes(250), bytes(16384), random.Random(1453).randbytes(18944)]:
            (root / "input.raw").write_bytes(pcm)
            with wave.open(str(root / "input.wav"), "wb") as wav:
                wav.setparams((1, 1, 44100, 0, "NONE", "not compressed"))
                wav.writeframes(bytes(x ^ 128 for x in pcm))
            raw = ["--force-raw-format", "--channels=1", "--bps=8", "--sample-rate=44100",
                   "--endian=little", "--sign=signed"]
            for container in [[], ["--ogg", "--serial-number=731"]]:
                for path, flags, stdin in [
                    ("input.raw", raw, None), ("-", raw, pcm),
                    ("-", raw + [f"--input-size={len(pcm)}"], pcm), ("input.wav", [], None),
                    ("-", [], (root / "input.wav").read_bytes()),
                ]:
                    for dest in [[], ["-c"]]:
                        for options in [[], ["--no-padding", "-S", "X"]]:
                            results = []
                            for index, program in enumerate(programs):
                                output = root / f"encoded-{index}.flac"
                                output.unlink(missing_ok=True)
                                args = [program, "-f", "-s", "--error-on-compression-fail", *flags,
                                        *options, *container, *(dest or ["-o", output]), path]
                                run = subprocess.run(args, cwd=root, input=stdin, capture_output=True)
                                data = run.stdout if dest else output.read_bytes()
                                ratio = re.search(rb"Compression failed \(ratio ([\d.]+)", run.stderr)
                                results.append((run.returncode, ratio[1] if ratio else None, data))
                            if results[0] != results[1]:
                                details = [(status, ratio, len(data)) for status, ratio, data in results]
                                raise ValueError(f"PCM {len(pcm)}, {args[1:]}: {details}, "
                                                 f"bytes match: {results[0][2] == results[1][2]}")
                            count += 1
        print(f"Matched {count} native/Ogg streams, exit statuses and compression-failure ratios.")


if __name__ == "__main__":
    main(*sys.argv[1:])
